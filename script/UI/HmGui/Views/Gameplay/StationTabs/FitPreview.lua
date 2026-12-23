local WeaponClassData = require("Shared.Data.WeaponClassData")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

--- What a fit comes to, figure by figure, and what a swap would change: the
--- numbers behind the Refit tab. Draws nothing.
---@class (exact) FitPreview
---@field FIGURES FitFigure[]
---@field figures fun(stats: table<string, number>, parts: FittingDefinition[], cargo: number): table<string, number>
---@field row fun(f: FitFigure, before: number, after: number): FitRow
---@field rows fun(section: FitSection, before: table<string, number>, after: table<string, number>): FitRow[]
---@field changes fun(before: table<string, number>, after: table<string, number>, most: integer): FitRow[], FitRow[]
---@field stacksWith fun(def: FittingDefinition, others: FittingDefinition[]): FittingDefinition|nil
local FitPreview = {}

---@alias FitSection "defense"|"avionics"|"offense"

---@class (exact) FitFigure
---@field key string
---@field section FitSection
---@field label string
---@field show fun(v: number): string
---@field points? boolean a share: its change reads in points, not percent of itself
---@field rare? number left out while it is this (what a hull without the part has)

---@class (exact) FitRow
---@field label string
---@field before string
---@field after string
---@field change string how much, signed; "" when it is the same
---@field sign integer 1 better, -1 worse, 0 the same
---@field weight number how big a change it is, to put the biggest first

---@param v number
---@return string
local function whole(v)
    local s = string.format("%d", math.floor(v + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (s:gsub("^,", ""):gsub("^%-,", "-"))
end
---@param v number
---@return string
local function times(v) return string.format("×%.2f", v) end
---@param v number
---@return string
local function percent(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end
---@param v number
---@return string
local function volume(v) return whole(v) .. " m³" end
---@param v number
---@return string
local function decimal(v) return (string.format("%.1f", v):gsub("%.0$", "")) end
---@param v number
---@return string
local function perSecond(v) return string.format("%.1f /s", v) end
---@param v number
---@return string
local function jumps(v)
    local n = decimal(v)
    return n .. (n == "1" and " jump" or " jumps")
end
---@param v number
---@return string
local function km(v) return string.format("%.0f km", v) end

--- Every figure, in the order the page lists them. For all of them more is
--- better.
---@type FitFigure[]
FitPreview.FIGURES = {
    { key = "maxShield",    section = "defense", label = "Max Shield",     show = whole },
    { key = "shieldRegen",  section = "defense", label = "Shield Regen",   show = perSecond },
    { key = "shieldResist", section = "defense", label = "Shield Resist",  show = percent, points = true },
    { key = "maxHealth",    section = "defense", label = "Hull Integrity", show = whole },
    { key = "armor",        section = "defense", label = "Armor",          show = decimal },

    { key = "thrust",            section = "avionics", label = "Thrust",          show = times },
    { key = "turn",              section = "avionics", label = "Turn Rate",       show = times },
    { key = "scanRange",         section = "avionics", label = "Scan Range",      show = times },
    { key = "cargo",             section = "avionics", label = "Cargo Hold",      show = volume },
    { key = "warpSpool",         section = "avionics", label = "Warp Spool",      show = times, rare = 1 },
    { key = "hiddenCargo",       section = "avionics", label = "Hidden Hold",     show = volume, rare = 0 },
    { key = "miningRate",        section = "avionics", label = "Mining Speed",    show = times, rare = 1 },
    { key = "signatureRange",    section = "avionics", label = "Signature Range", show = times, rare = 1 },
    { key = "signatureAccuracy", section = "avionics", label = "Track Accuracy",  show = times, rare = 1 },
    { key = "marketReach",       section = "avionics", label = "Market Reach",    show = jumps, rare = 0 },
    { key = "jumpRange",         section = "avionics", label = "Jump Range",      show = percent, points = true, rare = 0 },
    { key = "fleetAura",         section = "avionics", label = "Fleet Aura",      show = percent, points = true, rare = 0 },
    { key = "hullThrust",    section = "avionics", label = "Thrust as Hull Fails",    show = percent, points = true, rare = 0 },
    { key = "wellThrust",    section = "avionics", label = "Thrust Near Planets",     show = percent, points = true, rare = 0 },
    { key = "salvageHull",   section = "defense",  label = "Hull per Salvage",        show = percent, points = true, rare = 0 },
    { key = "covenant",      section = "defense",  label = "Cargo Saved on Loss",     show = percent, points = true, rare = 0 },
    { key = "exposedArmor",  section = "defense",  label = "Armor, Shield Down",      show = decimal, rare = 0 },
    { key = "learnedResist", section = "defense",  label = "Learned Resistance",      show = percent, points = true, rare = 0 },
    { key = "thorns",        section = "defense",  label = "Damage Returned",         show = percent, points = true, rare = 0 },
    { key = "killShield",    section = "defense",  label = "Shield per Kill",         show = percent, points = true, rare = 0 },
    { key = "warhorn",       section = "offense",  label = "Allied Tracking on Kill", show = percent, points = true, rare = 0 },

    { key = "dps",       section = "offense", label = "DPS",            show = decimal },
    { key = "dpsShield", section = "offense", label = "DPS vs Shield",  show = decimal },
    { key = "dpsArmor",  section = "offense", label = "DPS vs Armor",   show = decimal },
    { key = "range",     section = "offense", label = "Longest Range",  show = km },
    { key = "tracking",  section = "offense", label = "Slowest Turret", show = times },
}

--- The one gun a Vow Engine leaves firing: the largest (ModuleTraits.swornMount).
---@param parts FittingDefinition[]
---@return FittingDefinition|nil
local function largestGun(parts)
    local SIZE = { s = 1, m = 2, l = 3, c = 4 }
    ---@type FittingDefinition|nil
    local best
    local bestSize = 0
    for _, def in ipairs(parts) do
        local size = def.weaponId and (SIZE[tostring(def.sizeClass or "s"):lower()] or 1) or 0
        if size > bestSize then best, bestSize = def, size end
    end
    return best
end

--- A fit's figures: what its stats came to, and its guns together (0 with
--- no guns).
---@param stats table<string, number> as `ShipFittingSystem:computeStats` gives them
---@param parts FittingDefinition[] everything fitted
---@param cargo number what the hold takes
---@return table<string, number>
function FitPreview.figures(stats, parts, cargo)
    ---@type table<string, number>
    local out = {}
    for _, f in ipairs(FitPreview.FIGURES) do out[f.key] = stats[f.key] or f.rare or 0 end
    out.cargo = cargo
    ---@type number|nil
    local slowest = nil
    -- (under a Vow Engine only the largest gun fires)
    local sworn = (stats.vow or 0) > 0 and largestGun(parts) or nil
    local counted = false
    for _, def in ipairs(parts) do
        local weaponId = def:isWeapon() and not def:isTool() and def.weaponId or nil
        if sworn and (def ~= sworn or counted) then weaponId = nil end
        counted = counted or def == sworn
        local weapon = weaponId and WeaponRegistry:get(weaponId)
        if weaponId and weapon then
            local dps = LoadoutRangePolicy.weaponRawDps(weapon) * (stats.weaponDamage or 1)
            local reach = require("Shared.Units").toKm(weapon.range or 0)
            local class = WeaponClassData.forWeaponId(weaponId)
            out.dps = out.dps + dps
            out.dpsShield = out.dpsShield + dps * (class and class.shieldMult or 1)
            out.dpsArmor = out.dpsArmor + dps * (class and class.armorMult or 1)
            out.range = math.max(out.range, reach * (stats.weaponRange or 1))
            -- (a homing missile steers itself: how fast its launcher turns doesn't matter)
            if class and not class.guided then slowest = math.min(slowest or math.huge, class.tracking) end
        end
    end
    out.tracking = (slowest or 0) * (stats.weaponTracking or 1)
    return out
end

--- One figure before and after a swap.
---@param f FitFigure
---@param before number
---@param after number
---@return FitRow
function FitPreview.row(f, before, after)
    local was, now = f.show(before), f.show(after)
    ---@type FitRow
    local row = { label = f.label, before = was, after = now, change = "", sign = 0, weight = 0 }
    if was == now then return row end
    local diff = after - before
    row.sign = diff > 0 and 1 or -1
    local mark = diff > 0 and "+" or "-"
    local share = math.abs(before) > 1e-9 and math.abs(diff / before) or nil
    row.weight = f.points and math.abs(diff) or share or 1
    if f.points then
        row.change = string.format("%s%d pts", mark, math.max(1, math.floor(math.abs(diff) * 100 + 0.5)))
    elseif not share then
        row.change = "new"
    elseif share < 0.01 then
        row.change = mark .. "<1%"
    else
        row.change = string.format("%s%d%%", mark, math.floor(share * 100 + 0.5))
    end
    return row
end

--- A section's rows. The rare ones show only when the ship has them, or
--- would.
---@param section FitSection
---@param before table<string, number>
---@param after table<string, number>
---@return FitRow[]
function FitPreview.rows(section, before, after)
    ---@type FitRow[]
    local out = {}
    for _, f in ipairs(FitPreview.FIGURES) do
        if f.section == section then
            local b, a = before[f.key], after[f.key]
            if not f.rare or b ~= f.rare or a ~= f.rare then out[#out + 1] = FitPreview.row(f, b, a) end
        end
    end
    return out
end

--- The biggest gains and the biggest costs of a swap, each biggest first.
---@param before table<string, number>
---@param after table<string, number>
---@param most integer how many of each at the most
---@return FitRow[] gains, FitRow[] costs
function FitPreview.changes(before, after, most)
    ---@type FitRow[], FitRow[]
    local gains, costs = {}, {}
    ---@type table<FitRow, integer>
    local order = {}
    for i, f in ipairs(FitPreview.FIGURES) do
        local row = FitPreview.row(f, before[f.key], after[f.key])
        order[row] = i
        if row.sign > 0 then gains[#gains + 1] = row elseif row.sign < 0 then costs[#costs + 1] = row end
    end
    for _, list in ipairs({ gains, costs }) do
        table.sort(list, function(a, b)
            if a.weight ~= b.weight then return a.weight > b.weight end
            return order[a] < order[b]
        end)
        while #list > most do list[#list] = nil end
    end
    return gains, costs
end

---@param def FittingDefinition
---@param how "add"|"scale"
---@param stat string
---@return boolean
local function boosts(def, how, stat)
    local list = def.effects and def.effects[how]
    return list ~= nil and (list[stat] or 0) > (how == "scale" and 1 or 0)
end

--- The fitted part a new one would share a bonus with: of two bonuses to
--- the same stat, the smaller counts for less.
---@param def FittingDefinition
---@param others FittingDefinition[] what else is fitted
---@return FittingDefinition|nil
function FitPreview.stacksWith(def, others)
    for _, other in ipairs(others) do
        for _, how in ipairs({ "add", "scale" }) do
            for stat in pairs(def.effects and def.effects[how] or {}) do
                if boosts(def, how, stat) and boosts(other, how, stat) then return other end
            end
        end
    end
    return nil
end

return FitPreview

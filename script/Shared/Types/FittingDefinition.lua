---One thing that can be bolted to a ship: a weapon for a mount, or a module
---for a slot.
---
---A fitting is an **item** first (`res/data/items.toml`): you buy
---it on a station's market or make it in a rented factory, it sits in your
---hangar, and fitting it takes it out of the hangar and puts it on the ship.
---Unfitting puts it back. So a loadout is a pile of goods you own, and the
---economy and the ship are the same game.
---
---What a fitting does is one of:
--- * `weaponId` -- it is a weapon, and goes in a mount of its size class or
---   larger. The mount's turret resolves that weapon every frame
---   (`WeaponSystem:resolveWeapon`), so swapping one changes what the gun is.
--- * `effects` -- it is a passive module: a table of stat changes the fitting
---   system adds up and applies to the ship (`ShipFittingSystem:apply`).
---   `add` fields are summed, `scale` fields multiplied.
--- * `ability` -- it is an active module: it does something when triggered, on
---   a cooldown, driven by `AbilitySystem`.
---
---A module may be both passive and active (an afterburner's thrust is a
---scale, its burn is an ability).
---@class (exact) FittingAbility
---@field key string
---@field cooldown number
---@field duration? number
---@field magnitude? number

---@class (exact) FittingStatDescriptor
---@field key string
---@field label string
---@field unit? string
---@field percent? boolean
---@field thousands? boolean

---@class (exact) FittingAbilityDescriptor
---@field name string
---@field effect fun(a: { magnitude?: number, duration?: number }): string

local fittingClass = Class("FittingDefinition")
---@class (exact) FittingDefinition
---@field id integer permanent, written by hand in res/data/modules.toml
---@field name string the lookup key, the plain letters of the name
---@field displayName string the name as written
---@field description string one line, for the refit screen
---@field slot string "weapon" or "module"
---@field sizeClass string|nil for a weapon: the smallest mount it fits (Enums.Weapon.MountSizeClass)
---@field moduleClass string|nil for a module: "S", "M", "L" or "C", the smallest hull class it fits
---@field itemName string the item that *is* this fitting, by registry key
---@field itemId integer|nil the registry item id (populated by Fittings:add)
---@field weaponId integer|nil the weapon it mounts (Enums.Weapon.Type)
---@field effects { add?: table<string, number>, scale?: table<string, number> }|nil
---@field ability FittingAbility|nil
---@field tool ToolSpec|nil a mounted tool (not a gun)
---@field prize boolean|nil
---@field blackMarket boolean|nil
---@field line string|nil faction gear: its line (Config.game.factionGear.lines)
---@field rank integer|nil faction gear: the rank that awards it, 1..4
---@field pattern string|nil a Mk II pattern: the fitting it is reverse-engineered from
---@field keystone boolean|nil true for Large/Capital Keystone (K) capstone modules
---@field Slot { Weapon: string, Module: string, Auxiliary: string, Keystone: string, Hull: string }
---@field Stat table<string, string>
---@field STATS FittingStatDescriptor[]
---@field ABILITIES table<string, FittingAbilityDescriptor>
---@field percentChange fun(scale: number): integer
---@field new? fun(args: FittingDefinitionArgs): FittingDefinition
---@overload fun(args: FittingDefinitionArgs): FittingDefinition
local FittingDefinition = fittingClass

--- Where a fitting goes.
FittingDefinition.Slot = {
    Weapon    = "weapon",    -- a hull's weapon mount
    Module    = "module",    -- a hull's standard module slot
    Auxiliary = "auxiliary", -- a hull's dedicated Auxiliary (A) slot
    Keystone  = "keystone",  -- a Capital hull's dedicated Keystone (K) core slot
    Hull      = "hull",      -- in no slot: what a hull does by itself (hulls.toml `traits`)
}

--- The stats a module can change. `add` is summed over the fit, `scale`
--- multiplied; the fitting system knows how each reaches the ship.
FittingDefinition.Stat = {
    MaxShield   = "maxShield",   -- add, and scale
    ShieldRegen = "shieldRegen", -- add, and scale
    Armor       = "armor",       -- add
    MaxHealth   = "maxHealth",   -- add, and scale
    CargoMass   = "cargoMass",   -- add, and scale: what the hold takes
    Thrust      = "thrust",      -- scale
    Turn        = "turn",        -- scale
    ScanRange   = "scanRange",   -- scale: how far the scanner and the labels reach
    MiningRate  = "miningRate",  -- scale: seconds a unit takes, divided by this
    MarketReach = "marketReach", -- add: jumps away whose order books can be read
    SignatureRange = "signatureRange",       -- scale: how far off a ship's signature shows (sensors)
    SignatureAccuracy = "signatureAccuracy", -- scale: how closely a signature is placed (sensors)
    JumpRange = "jumpRange", -- add: how far the jump drive reaches, in shares of the galaxy's radius
    HiddenCargo = "hiddenCargo", -- add: m3 of illegal cargo a security scan cannot see (smuggler's hold)
    WeaponDamage = "weaponDamage",     -- scale: weapon damage multiplier (beams & projectiles)
    WeaponTracking = "weaponTracking", -- scale: turret tracking speed multiplier
    WeaponRange = "weaponRange",       -- scale: weapon optimal & falloff range multiplier
    ShieldResist = "shieldResist",     -- add: flat shield damage resistance (0..0.65)
    WarpSpool = "warpSpool",           -- scale: jump gate / jump drive spool speed multiplier
    Cradle = "cradle",                 -- add: how much faster jumps spool with a navigator aboard
    -- What a module does beyond a plain stat (Modules/Constructs/Systems/ModuleTraits.lua)
    HullThrust = "hullThrust",         -- add: thrust gained as the hull fails, all of it at no hull
    WellThrust = "wellThrust",         -- add: thrust gained in a gravity well, all of it at the bottom
    ExposedArmor = "exposedArmor",     -- add: armor on top while the shield is down
    LearnedResist = "learnedResist",   -- add: most resistance to whatever weapon keeps hitting
    Thorns = "thorns",                 -- add: share of a hit returned to an attacker within 25 km
    Mournveil = "mournveil",           -- add: above 0, swallows one huge hit and then goes dark
    SalvageHull = "salvageHull",       -- add: share of the hull repaired by each unit salvaged
    KillShield = "killShield",         -- add: share of the shield a kill restores
    Warhorn = "warhorn",               -- add: tracking allies nearby gain for a while after a kill
    ShieldLoan = "shieldLoan",         -- add: above 0, escorts nearby draw on this ship's shield
    Vow = "vow",                       -- add: above 0, only the largest gun fires
    -- What it does to who sees whom, and to a ship's last moments (Modules/Constructs/Systems/Deception.lua)
    LastStand = "lastStand",           -- add: above 0, survives one killing blow between stations
    Crowsight = "crowsight",           -- add: above 0, wrecks and ships that are fighting show system-wide
    Warpscent = "warpscent",           -- add: above 0, follows a locked ship through warp
    Dread = "dread",                   -- add: above 0, weaker enemies may run once hurt
    Ledger = "ledger",                 -- add: above 0, reads the locked ship's cargo worth and bounty
    Hush = "hush",                     -- add: above 0, no distress call nearby gets out
    Covenant = "covenant",             -- add: share of the cargo sent home when the ship is lost
    RiftSight = "riftSight",           -- add: above 0, reads rifts closely and charts them from further off
    ShroudedHold = "shroudedHold",     -- add: above 0, Raw Remnant aboard doesn't crumble in gravity
    Screen = "screen",                 -- add: above 0, a ship nearly at rest shoots down missiles for those around it
    Gaze = "gaze",                     -- add: share of its speed and turning a ship held in the beams can lose
    BlindAft = "blindAft",             -- add: above 0, ships behind this one are hard to detect
    FleetAura = "fleetAura",           -- add: passive combat bonus aura for nearby player fleet (0..0.5)
}

--- What a mounted tool does (modules.toml `tool`).
---@class (exact) ToolSpec
---@field kind string
---@field cycle number seconds a pass takes
---@field units integer taken each pass
---@field wake number|nil a harrow: how much it stirs a rift, next to the Rift Harrow

---@class (exact) FittingDefinitionArgs
---@field id integer
---@field name string
---@field displayName? string
---@field description? string
---@field slot string
---@field sizeClass? string
---@field moduleClass? string
---@field itemName string
---@field weaponId? integer
---@field effects? { add?: table<string, number>, scale?: table<string, number> }
---@field ability? FittingAbility
---@field tool? ToolSpec
---@field prize? boolean
---@field blackMarket? boolean
---@field line? string
---@field rank? integer
---@field pattern? string
---@field keystone? boolean

---@param args FittingDefinitionArgs
---@return FittingDefinition
function FittingDefinition.new(args)
    assert(args.name, "FittingDefinition needs a name")
    assert(args.itemName, "fitting '" .. args.name .. "' needs the item it is")
    local s = args.slot
    assert(s == FittingDefinition.Slot.Weapon or s == FittingDefinition.Slot.Module
        or s == FittingDefinition.Slot.Auxiliary or s == FittingDefinition.Slot.Keystone
        or s == FittingDefinition.Slot.Hull,
        "fitting '" .. args.name .. "' needs a slot of 'weapon', 'module', 'auxiliary', 'keystone', or 'hull'")
    ---@class (exact) FittingDefinition
    local self = setmetatable({}, fittingClass)
    self.id = args.id
    self.displayName = args.displayName or args.name
    self.name = (args.name:gsub("[^%w]", ""))
    self.description = args.description or ""
    self.slot = args.slot
    self.sizeClass = args.sizeClass
    self.moduleClass = args.moduleClass
    self.itemName = args.itemName
    self.weaponId = args.weaponId
    self.effects = args.effects
    self.ability = args.ability
    self.tool = args.tool
    -- A bounty prize: won from bounty targets or bought with commendations,
    -- made by no recipe
    self.prize = args.prize == true
    -- Sold only by pirate fences, made by no recipe (the smuggler's holds)
    self.blackMarket = args.blackMarket == true
    -- Faction gear: awarded for rank with a realm or clan, made by no recipe
    self.line = args.line
    self.rank = args.rank
    -- A Mk II pattern: reverse-engineered at the player's hub (SovereignResearch)
    self.pattern = args.pattern
    -- Capital Keystone (K) doctrine core
    self.keystone = args.keystone == true or args.slot == FittingDefinition.Slot.Keystone
    return self
end

--- A tool on a mount (the mining laser): aimed, but never a gun.
---@return boolean
function FittingDefinition:isTool()
    return self.tool ~= nil
end

---@return boolean
function FittingDefinition:isWeapon()
    return self.slot == FittingDefinition.Slot.Weapon
end

---@return boolean
function FittingDefinition:isAuxiliary()
    return self.slot == FittingDefinition.Slot.Auxiliary
end

---@return boolean
function FittingDefinition:isKeystone()
    return self.slot == FittingDefinition.Slot.Keystone
end

---@return boolean
function FittingDefinition:isActive()
    return self.ability ~= nil
end

--- Each stat's name on screen, and how an added amount of it reads (the
--- unit after the number). In the order the attributes are listed.
FittingDefinition.STATS = {
    { key = "maxShield",         label = "Max Shield" },
    { key = "shieldRegen",       label = "Shield Regen",   unit = "/s" },
    { key = "shieldResist",      label = "Shield Resist",  percent = true },
    { key = "maxHealth",         label = "Hull Integrity" },
    { key = "armor",             label = "Armor" },
    { key = "weaponDamage",      label = "Weapon Damage" },
    { key = "weaponTracking",    label = "Turret Tracking" },
    { key = "weaponRange",       label = "Weapon Range" },
    { key = "thrust",            label = "Thrust" },
    { key = "turn",              label = "Turn Rate" },
    { key = "warpSpool",         label = "Warp Spool" },
    { key = "cradle",            label = "Jump Spool, Navigator Aboard", percent = true },
    { key = "cargoMass",         label = "Cargo Hold",     unit = " m³", thousands = true },
    { key = "hiddenCargo",       label = "Hidden Hold",    unit = " m³", thousands = true },
    { key = "miningRate",        label = "Mining Speed" },
    { key = "scanRange",         label = "Scan Range" },
    { key = "signatureRange",    label = "Signature Range" },
    { key = "signatureAccuracy", label = "Track Accuracy" },
    { key = "marketReach",       label = "Market Reach",   unit = " jumps" },
    { key = "jumpRange",         label = "Jump Range",     percent = true, unit = " of galaxy radius" },
    { key = "fleetAura",         label = "Fleet Aura",     percent = true },
    { key = "hullThrust",        label = "Thrust as Hull Fails",    percent = true },
    { key = "wellThrust",        label = "Thrust Near Planets",     percent = true },
    { key = "exposedArmor",      label = "Armor, Shield Down" },
    { key = "learnedResist",     label = "Learned Resistance",      percent = true },
    { key = "thorns",            label = "Damage Returned",         percent = true },
    { key = "salvageHull",       label = "Hull per Salvage",        percent = true },
    { key = "killShield",        label = "Shield per Kill",         percent = true },
    { key = "warhorn",           label = "Allied Tracking on Kill", percent = true },
    { key = "gaze",              label = "Beam Slow, at Most",      percent = true },
    { key = "blindAft",          label = "Blind Behind" },
    { key = "covenant",          label = "Cargo Saved on Loss",     percent = true },
}

--- Active abilities: their name, and what one use does from its magnitude
--- (as AbilitySystem applies it).
FittingDefinition.ABILITIES = {
    shieldBoost = {
        name = "Shield Boost",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("restores %d%% of shield", math.floor((a.magnitude or 0.5) * 100 + 0.5))
        end,
    },
    afterburner = {
        name = "Emberwake Burner",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("×%.1f thrust for %gs", a.magnitude or 2.0, a.duration or 0)
        end,
    },
    repairPulse = {
        name = "Repair Pulse",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("repairs %d%% of hull", math.floor((a.magnitude or 0.2) * 100 + 0.5))
        end,
    },
    surveyScan = {
        name = "Survey Scan",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("×%.1f scan reach", a.magnitude or 2.5)
        end,
    },
    cloak = {
        name = "Phase Cloak",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return a.duration and string.format("hidden for %gs", a.duration) or "hides the ship"
        end,
    },
    chaff = {
        name = "Mirage Shroud",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% enemy accuracy for %gs",
                math.floor((a.magnitude or 0.55) * 100 + 0.5), a.duration or 6)
        end,
    },
    gravTether = {
        name = "Maelstrom Anchor",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% target thrust for %gs",
                math.floor((a.magnitude or 0.50) * 100 + 0.5), a.duration or 8)
        end,
    },
    fireControl = {
        name = "Aether Sightline",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("+%d%% tracking & +25%% range for %gs",
                math.floor((a.magnitude or 0.45) * 100 + 0.5), a.duration or 8)
        end,
    },
    weaponOverclock = {
        name = "Fury Conduit",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("+%d%% weapon damage for %gs",
                math.floor((a.magnitude or 0.35) * 100 + 0.5), a.duration or 7)
        end,
    },
    damageBarrier = {
        name = "Aegis Bastion",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% incoming damage for %gs",
                math.floor((a.magnitude or 0.60) * 100 + 0.5), a.duration or 5)
        end,
    },
    gravField = {
        name = "Graviton Tether Array",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% thrust to all hostiles within 25 km for %gs",
                math.floor((a.magnitude or 0.40) * 100 + 0.5), a.duration or 8)
        end,
    },
    repairDrone = {
        name = "Repair Transfer Drones",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("repairs %d%% hull & 25%% shield (self + fleet)",
                math.floor((a.magnitude or 0.18) * 100 + 0.5))
        end,
    },
    interdictPulse = {
        name = "Interdiction Pulse",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("pins hostiles within 30 km for %gs", a.duration or 10)
        end,
    },
    cloakField = {
        name = "Cloaking Field Array",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("engages stealth cloak (+%gs charge)", a.duration or 15)
        end,
    },
    barrowAnchor = {
        name = "Barrow Anchor",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% damage taken for %gs, engines cut", math.floor((a.magnitude or 0) * 100 + 0.5), a.duration or 0)
        end,
    },
    bloodprice = {
        name = "Bloodprice",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("trades %d%% of the shield for twice that share of the capacitor", math.floor((a.magnitude or 0) * 100 + 0.5))
        end,
    },
    balefulEye = {
        name = "Baleful Eye",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% target gun damage for %gs", math.floor((a.magnitude or 0) * 100 + 0.5), a.duration or 0)
        end,
    },
    overdueClock = {
        name = "Overdue Clock",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("shield and hull as they were %gs ago", a.magnitude or 0)
        end,
    },
    foundryHeart = {
        name = "Foundry Heart",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("burns ore for %d%% of hull and a full capacitor", math.floor((a.magnitude or 0) * 100 + 0.5))
        end,
    },
    wail = {
        name = "Keening Array",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("-%d%% enemy accuracy within 60 km for %gs",
                math.floor((a.magnitude or 0.5) * 100 + 0.5), a.duration or 0)
        end,
    },
    mend = {
        name = "Repair Gantry",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("repairs %d%% of hull, on this ship and friends within 30 km",
                math.floor((a.magnitude or 0.2) * 100 + 0.5))
        end,
    },
    launchBays = {
        name = "Named Bays",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("launches %d fighters, or calls them back", a.magnitude or 2)
        end,
    },
    riftRefine = {
        name = "Root Still",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("refines up to %d Raw Remnant aboard", (a.magnitude or 4) * 3)
        end,
    },
    falseFace = {
        name = "Falseface Beacon",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("passes for another ship for %gs, or until you fire", a.duration or 0)
        end,
    },
    silence = {
        name = "Silence Engine",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("halves every sensor within 60 km for %gs, yours too", a.duration or 0)
        end,
    },
    conjoinedFate = {
        name = "Conjoined Fate",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("neither you nor the target can warp for %gs", a.duration or 0)
        end,
    },
    censer = {
        name = "Censer Array",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("burns 1 Censer Resin: seen from %d%% less far for %gs", math.floor((a.magnitude or 0) * 100 + 0.5), a.duration or 0)
        end,
    },
    vesperBell = {
        name = "Vesper Bell",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("names every ship within 300 km for %gs, and is heard by them", a.magnitude or 0)
        end,
    },
    cuttingStill = {
        name = "Cutting Still",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("cuts 3 Raw Remnant and 3 Anodized Slag into 4 Cut Remnant, %d%% chance to go wrong",
                math.floor((a.magnitude or 0) * 100 + 0.5))
        end,
    },
    onboardRefine = {
        name = "Onboard Refinery",
        ---@param a { magnitude?: number, duration?: number }
        ---@return string
        effect = function(a)
            return string.format("refines hold ore in space (%d%% yield)",
                math.floor((a.magnitude or 0.75) * 100 + 0.5))
        end,
    },
}

---@param n number
---@return string
local function grouped(n)
    local str = string.format("%d", math.floor(math.abs(n) + 0.5))
    return (str:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- What a scale changes, as whole percent: 1.25 is 25, 0.94 is -6.
---@param scale number
---@return integer
function FittingDefinition.percentChange(scale)
    return math.floor((scale - 1) * 100 + 0.5)
end

---@class (exact) FittingAttribute
---@field label string
---@field value string
---@field tone "good"|"warn"|"normal" better, worse, or neither

--- Stats that are on or off (`FittingDefinition.Stat`)
---@type table<string, boolean>
local SWITCHES = { mournveil = true, shieldLoan = true, vow = true, lastStand = true, crowsight = true,
    warpscent = true, dread = true, ledger = true, hush = true, riftSight = true, shroudedHold = true, screen = true, blindAft = true }

--- What this fitting does, one line per attribute, for tooltips and the
--- refit screen: its stat changes (a scale as a percentage), the ability
--- it gives, a tool's cycle. Every stat here is better higher, so a rise
--- is "good" and a fall "warn".
---@return FittingAttribute[]
function FittingDefinition:attributes()
    ---@type FittingAttribute[]
    local out = {}
    local add = self.effects and self.effects.add or {}
    local scale = self.effects and self.effects.scale or {}
    for _, stat in ipairs(FittingDefinition.STATS) do
        local v = add[stat.key]
        if type(v) == "number" and v ~= 0 then
            ---@type string
            local amount
            if stat.percent then
                amount = string.format("%d%%", math.floor(math.abs(v) * 100 + 0.5))
            elseif stat.thousands then
                amount = grouped(v)
            else
                amount = string.format("%g", math.abs(v))
            end
            out[#out + 1] = { label = stat.label, value = (v > 0 and "+" or "-") .. amount .. (stat.unit or ""),
                tone = v > 0 and "good" or "warn" }
        end
        local m = scale[stat.key]
        if type(m) == "number" and math.abs(m - 1) > 1e-4 then
            local pct = FittingDefinition.percentChange(m)
            out[#out + 1] = { label = stat.label, value = string.format("%+d%%", pct),
                tone = pct > 0 and "good" or "warn" }
        end
    end
    -- Stats the list above doesn't know yet still show, by their key
    ---@type table<string, boolean>
    local known = {}
    for _, stat in ipairs(FittingDefinition.STATS) do known[stat.key] = true end
    for _, kind in ipairs({ "add", "scale" }) do
        local t = kind == "add" and add or scale
        ---@type string[]
        local keys = {}
        for k in pairs(t) do if not known[k] then keys[#keys + 1] = k end end
        table.sort(keys)
        for _, k in ipairs(keys) do
            local v = t[k]
            -- (a switch, not an amount: the description says what it does)
            if not SWITCHES[k] then
                out[#out + 1] = { label = k, value = kind == "add" and string.format("%+g", v)
                    or string.format("×%.2f", v), tone = "normal" }
            end
        end
    end
    local ability = self.ability
    if ability then
        local kind = FittingDefinition.ABILITIES[ability.key]
        out[#out + 1] = { label = "Active: " .. (kind and kind.name or tostring(ability.key)),
            value = kind and kind.effect(ability) or "", tone = "good" }
        out[#out + 1] = { label = "Cooldown", value = string.format("%gs", ability.cooldown or 0), tone = "normal" }
    end
    if self.tool then
        out[#out + 1] = { label = "Cycle", value = string.format("%gs · %d unit%s", self.tool.cycle,
            self.tool.units, self.tool.units == 1 and "" or "s"), tone = "normal" }
    end
    return out
end

--- What this fitting does, in a line, for the refit screen's lists:
--- "Max Shield +60, Shield Regen +10%" (the description when it changes no
--- stat).
---@return string
function FittingDefinition:describeEffects()
    ---@type string[]
    local parts = {}
    for _, attr in ipairs(self:attributes()) do
        if attr.label ~= "Cooldown" then
            parts[#parts + 1] = attr.value ~= "" and (attr.label .. " " .. attr.value) or attr.label
        end
    end
    if #parts == 0 then return self.description end
    return table.concat(parts, ", ")
end

return FittingDefinition

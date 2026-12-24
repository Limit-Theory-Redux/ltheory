--- Item tier classification, color-blind-safe 5-tier palette, and structured
--- tooltip metadata builder for Meridian's WoW/EVE-style `[Item]` links.
---
--- Palette uses high luminance + hue separation (Okabe-Ito inspired) so T3
--- Advanced (bright sky cyan) and T4 Mk II / Capital (vivid magenta-rose)
--- remain unmistakably distinct for deuteranopia/protanopia, reinforced by
--- tier pills (`T1`..`T5`).

local Items = require("Shared.Registries.Items")

---@class (exact) ItemTierStyle
---@field tier integer
---@field label string
---@field short string
---@field color Color
---@field bg Color
---@field border Color
---@field headerTint Color

---A tooltip row: the same shape as a fitting's attribute
---@alias ItemTooltipStat FittingAttribute

---@class (exact) ItemTooltipData
---@field item ItemDefinition
---@field tier integer
---@field style ItemTierStyle
---@field name string
---@field group string
---@field badge string
---@field stats ItemTooltipStat[]
---@field ability string|nil
---@field description string|nil
---@field origin string
---@field massText string
---@field priceText string

---@class (exact) ItemTiers
---@field STYLES table<integer, ItemTierStyle>
---@field resolveItem fun(itemOrId: ItemRef|nil): ItemDefinition|nil
---@field fittingOf fun(item: ItemDefinition|nil): FittingDefinition|nil
---@field tierOf fun(itemOrId: ItemRef|nil): integer
---@field styleOf fun(itemOrId: ItemRef|nil): ItemTierStyle
---@field colorOf fun(itemOrId: ItemRef|nil): Color
---@field classLabel fun(raw: string|nil): string
---@field describe fun(itemOrId: ItemRef|nil): ItemTooltipData|nil
local ItemTiers = {}

---@type table<integer, ItemTierStyle>
ItemTiers.STYLES = {
    [1] = {
        tier = 1,
        label = "T1 STANDARD",
        short = "T1",
        color = Color(0.86, 0.90, 0.94, 1.00),      -- Crisp cool white/silver
        bg = Color(0.58, 0.64, 0.72, 0.14),
        border = Color(0.58, 0.64, 0.72, 0.45),
        headerTint = Color(0.58, 0.64, 0.72, 0.16),
    },
    [2] = {
        tier = 2,
        label = "T2 REFINED",
        short = "T2",
        color = Color(0.18, 0.91, 0.62, 1.00),      -- Bright mint-green
        bg = Color(0.18, 0.91, 0.62, 0.14),
        border = Color(0.18, 0.91, 0.62, 0.50),
        headerTint = Color(0.18, 0.91, 0.62, 0.16),
    },
    [3] = {
        tier = 3,
        label = "T3 ADVANCED ◆",
        short = "T3 ◆",
        color = Color(0.22, 0.84, 1.00, 1.00),      -- Bright sky cyan (high lum, distinct from T4)
        bg = Color(0.22, 0.84, 1.00, 0.14),
        border = Color(0.22, 0.84, 1.00, 0.55),
        headerTint = Color(0.22, 0.84, 1.00, 0.18),
    },
    [4] = {
        tier = 4,
        label = "T4 MK II ★",
        short = "T4 ★",
        color = Color(1.00, 0.31, 0.64, 1.00),      -- Vivid magenta-rose (color-blind-safe vs cyan)
        bg = Color(1.00, 0.31, 0.64, 0.15),
        border = Color(1.00, 0.31, 0.64, 0.60),
        headerTint = Color(1.00, 0.31, 0.64, 0.20),
    },
    [5] = {
        tier = 5,
        label = "T5 BLACK MARKET ▲",
        short = "T5 ▲",
        color = Color(1.00, 0.72, 0.19, 1.00),      -- Warm bright amber-gold
        bg = Color(1.00, 0.72, 0.19, 0.15),
        border = Color(1.00, 0.72, 0.19, 0.65),
        headerTint = Color(1.00, 0.72, 0.19, 0.20),
    },
}

local Fittings = require("Shared.Registries.Fittings")
local FittingDefinition = require("Shared.Types.FittingDefinition")

---@type table<string, ItemDefinition>|nil
local nameIndex = nil

---@return table<string, ItemDefinition>
local function ensureNameIndex()
    if nameIndex then return nameIndex end
    nameIndex = {}
    for _, def in pairs(Items.byName or {}) do
        if def and def.displayName then
            nameIndex[string.lower(def.displayName)] = def
        end
    end
    return nameIndex
end

--- Anything that names an item: its definition, its id, its display name, or a
--- table that carries one (`itemId`, or `item` as a definition or a name).
---@alias ItemRefById { itemId: integer }
---@alias ItemRefByItem { item: ItemDefinition|string }
---@alias ItemRef ItemDefinition|integer|string|ItemRefById|ItemRefByItem

--- Resolve an ItemDefinition, item id, fitting definition, or display name
--- string to an ItemDefinition (or nil if unknown).
---@param itemOrId ItemRef|nil
---@return ItemDefinition|nil
function ItemTiers.resolveItem(itemOrId)
    if not itemOrId then return nil end
    local t = type(itemOrId)
    if t == "number" then
        return Items:getDefinition(itemOrId)
    elseif t == "string" then
        return Items:getByName(itemOrId) or ensureNameIndex()[string.lower(itemOrId)]
    elseif t == "table" then
        if itemOrId.id and itemOrId.displayName and itemOrId.group then
            ---@cast itemOrId -ItemRefById,-ItemRefByItem
            return itemOrId
        end
        if itemOrId.itemId then
            return Items:getDefinition(itemOrId.itemId)
        end
        local item = itemOrId.item
        if type(item) == "table" then
            return ItemTiers.resolveItem(item)
        elseif type(item) == "string" then
            return Items:getByName(item) or ensureNameIndex()[string.lower(item)]
        end
    end
    return nil
end

--- Look up the FittingDefinition associated with an ItemDefinition, if any.
---@param item ItemDefinition|nil
---@return FittingDefinition|nil
function ItemTiers.fittingOf(item)
    if not item or not item.id then return nil end
    return Fittings:forItem(item.id)
end

--- Compute the tier (1..5) for an item or fitting.
---@param itemOrId ItemRef|nil
---@return integer
function ItemTiers.tierOf(itemOrId)
    local item = ItemTiers.resolveItem(itemOrId)
    if not item then return 1 end

    local fit = ItemTiers.fittingOf(item)
    if fit then
        if fit.blackMarket or fit.pattern then return 5 end
        if fit.line then return fit.rank and fit.rank >= 3 and 5 or 4 end
        if fit.prize or fit.moduleClass == "C" or fit.sizeClass == "c" then return 4 end
        if fit.moduleClass == "L" or fit.sizeClass == "l" then return 3 end
        local fn = string.lower(tostring(fit.displayName or fit.name or ""))
        if fn:find("mk ii") or fn:find("mk 2") then return 4 end
        if fn:find("railgun") or fn:find("torpedo") or fn:find("deep%-space") or fn:find("triangulator") then
            return 3
        end
        return 2
    end

    local g = string.lower(tostring(item.group or ""))
    local n = string.lower(tostring(item.displayName or ""))
    if g:find("contraband") or n:find("contraband") or n:find("narcotic") or n:find("relic") then
        return 5
    end
    if n:find("mk ii") or n:find("capital") or n:find("outpost kit") or n:find("space station") then
        return 4
    end
    if g:find("construct") or g:find("equipment") then
        local p = item.startEquilibriumPrice or 0
        if p >= 25000 then return 4 end
        if p >= 4000 then return 3 end
        return 2
    end
    if g:find("data") or n:find("quantum") or n:find("iridium") or n:find("isotope") then
        return 3
    end
    if g:find("refined") or g:find("component") or g:find("alloy") or g:find("chemical") then
        return 2
    end
    local price = item.startEquilibriumPrice or 0
    if price >= 1800 then return 3 end
    if price >= 110 then return 2 end
    return 1
end

---@param itemOrId ItemRef|nil
---@return ItemTierStyle
function ItemTiers.styleOf(itemOrId)
    return ItemTiers.STYLES[ItemTiers.tierOf(itemOrId)] or ItemTiers.STYLES[1]
end

---@param itemOrId ItemRef|nil
---@return Color
function ItemTiers.colorOf(itemOrId)
    return ItemTiers.styleOf(itemOrId).color
end

local CLASS_LABELS = {
    S = "Small",
    SMALL = "Small",
    M = "Mid",
    MID = "Mid",
    MEDIUM = "Mid",
    L = "Large",
    LARGE = "Large",
    C = "Capital",
    CAPITAL = "Capital",
}

--- Convert raw size/module class codes ("S", "M", "L", "C") into
--- clean display labels ("Small", "Mid", "Large", "Capital").
---@param raw string|nil
---@return string
function ItemTiers.classLabel(raw)
    local key = string.upper(tostring(raw or "S"))
    return CLASS_LABELS[key] or tostring(raw or "Small")
end

--- Weapon type id -> a readable name ("MissileTorpedo" -> "Missile Torpedo"),
--- built on first use (the enums load after this file can be required)
---@type table<integer, string>|nil
local weaponNames = nil
local ROMAN_NUMERALS = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }
---@param id integer
---@return string|nil
local function weaponName(id)
    if not weaponNames then
        weaponNames = {}
        for name, typeId in pairs(Enums.Weapon.Type) do
            local spaced = name:gsub("(%l)(%u)", "%1 %2")
            spaced = spaced:gsub("Mk(%d+)$", function(digits)
                local n = tonumber(digits)
                return "Mk " .. ((n and ROMAN_NUMERALS[n]) or digits)
            end)
            weaponNames[typeId] = spaced
        end
    end
    return weaponNames[id]
end

---@param n number|nil
---@return string
local function formatCredits(n)
    if not n or n <= 0 then return "—" end
    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    return PlayerWallet.format(n)
end

---@param hull HullDefinition
---@return string
local function hullMountSummary(hull)
    local Hulls = require("Shared.Registries.Hulls")
    ---@type table<string, integer>
    local sizes = {}
    for _, socket in ipairs(hull.sockets or {}) do
        local label = ItemTiers.classLabel(socket.mountSizeClass or "S")
        sizes[label] = (sizes[label] or 0) + Hulls.mountsOf(socket)
    end
    ---@type string[]
    local parts = {}
    for _, label in ipairs({ "Capital", "Large", "Mid", "Small" }) do
        if sizes[label] then
            parts[#parts + 1] = string.format("%d× %s", sizes[label], label)
        end
    end
    return #parts > 0 and table.concat(parts, ", ") or "None"
end

--- Build complete Meridian Hybrid tooltip data for an item, id, or fitting.
---@param itemOrId ItemRef|nil
---@return ItemTooltipData|nil
function ItemTiers.describe(itemOrId)
    local item = ItemTiers.resolveItem(itemOrId)
    if not item then return nil end

    local tier = ItemTiers.tierOf(item)
    local style = ItemTiers.STYLES[tier] or ItemTiers.STYLES[1]
    local fit = ItemTiers.fittingOf(item)

    ---@type ItemTooltipStat[]
    local stats = {}
    local badge = ""
    local abilityText = nil
    local desc = item.description
    local origin = "Station Market"
    -- The line under the name: the item's group, or a hull's role
    local group = tostring(item.group or "Item")

    if fit then
        if (not desc or desc == "") and fit.description and fit.description ~= "" then
            desc = fit.description
        end
        if fit.slot == "weapon" then
            local size = ItemTiers.classLabel(fit.sizeClass or "M")
            if fit.tool and fit.tool.kind then
                badge = string.format("%s · Tool", size)
            else
                badge = string.format("%s · Weapon", size)
                -- (a gun made from another is of that gun's kind)
                local gunId = fit.weaponId
                local gun = gunId and require("Shared.Registries.WeaponRegistry"):get(gunId)
                local typeName = gunId and weaponName(gun and gun.baseWeaponId or gunId)
                if typeName then
                    stats[#stats + 1] = { label = "Weapon Class", value = typeName, tone = "normal" }
                end
                local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
                local WeaponClassData = require("Shared.Data.WeaponClassData")
                local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
                local w = fit.weaponId and WeaponRegistry:has(fit.weaponId) and WeaponRegistry:get(fit.weaponId) or nil
                if w then
                    local isBeam = w.damagePerSecond and w.damagePerSecond > 0 and (not w.damage or w.damage <= 0)
                    if isBeam then
                        local dps = require("Shared.Helpers.LoadoutRangePolicy").weaponRawDps(w)
                        stats[#stats + 1] = {
                            label = "DPS",
                            value = string.format("%.0f", dps),
                            tone = "good",
                        }
                    else
                        local dmg = w.damage or 0
                        local cd = w.cooldown or 0
                        if dmg > 0 then
                            stats[#stats + 1] = {
                                label = "Damage",
                                value = string.format("%.0f", dmg),
                                tone = "good",
                            }
                        end
                        if dmg > 0 and cd > 0 then
                            stats[#stats + 1] = {
                                label = "DPS",
                                value = string.format("%.1f", dmg / cd),
                                tone = "good",
                            }
                            stats[#stats + 1] = {
                                label = "Fire Rate",
                                value = string.format("%.2fs (%.1f/s)", cd, 1 / cd),
                                tone = "normal",
                            }
                        end
                    end
                    if w.range and w.range > 0 then
                        stats[#stats + 1] = {
                            label = "Range",
                            value = UniverseScaleConfig:formatDistance(w.range),
                            tone = "normal",
                        }
                    end
                    local profile = WeaponClassData.forWeaponId(fit.weaponId)
                    if profile then
                        if profile.shieldMult and math.abs(profile.shieldMult - 1.0) > 0.01 then
                            local pct = FittingDefinition.percentChange(profile.shieldMult)
                            stats[#stats + 1] = {
                                label = "vs Shield",
                                value = string.format("%+d%%", pct),
                                tone = pct > 0 and "good" or "warn",
                            }
                        end
                        if profile.armorMult and math.abs(profile.armorMult - 1.0) > 0.01 then
                            local pct = FittingDefinition.percentChange(profile.armorMult)
                            stats[#stats + 1] = {
                                label = "vs Armor",
                                value = string.format("%+d%%", pct),
                                tone = pct > 0 and "good" or "warn",
                            }
                        end
                    end
                    if w.capacitorCost and w.capacitorCost > 0 then
                        stats[#stats + 1] = {
                            label = "Capacitor",
                            value = string.format("%g / %s", w.capacitorCost, isBeam and "s" or "shot"),
                            tone = "normal",
                        }
                    end
                end
            end
        else
            badge = string.format("%s · Module", ItemTiers.classLabel(fit.moduleClass or "S"))
        end

        -- What it does: the same attributes the refit screen lists. An
        -- active ability gets the callout instead of two rows.
        for _, attr in ipairs(fit:attributes()) do
            if fit.ability and attr.label:find("^Active: ") then
                abilityText = string.format("%s — %s, every %gs", attr.label, attr.value, fit.ability.cooldown or 0)
            elseif not (fit.ability and attr.label == "Cooldown") then
                stats[#stats + 1] = attr
            end
        end

        if fit.blackMarket then
            stats[#stats + 1] = { label = "Legality", value = "Illicit / Black Market", tone = "warn" }
            origin = "Pirate Fence Only"
        elseif fit.pattern then
            origin = "Mk II Pattern · Your Research Hub"
        elseif fit.line then
            origin = string.format("Faction Gear · Rank %d", fit.rank or 1)
        elseif fit.prize then
            origin = "Bounty Prize · Commendations"
        else
            origin = "Manufactured · Station Market"
        end
    else
        local Hulls = require("Shared.Registries.Hulls")
        local hull = Hulls:forItem(item.id)
        if hull then
            if (not desc or desc == "") and hull.description and hull.description ~= "" then
                desc = hull.description
            end
            local cls = ItemTiers.classLabel(hull.class or "S")
            -- Its role under its name; the class is the first row
            group = hull.role or "Ship Hull"
            stats[#stats + 1] = { label = "Hull Class", value = cls, tone = "normal" }
            stats[#stats + 1] = { label = "Weapon Slots", value = hullMountSummary(hull), tone = "good" }
            stats[#stats + 1] = { label = "Module Slots", value = tostring(hull.moduleSlots or 0), tone = "good" }
            if (hull.auxiliarySlots or 0) > 0 then
                stats[#stats + 1] = { label = "Auxiliary (A) Slots", value = tostring(hull.auxiliarySlots), tone = "good" }
            end
            if (hull.keystoneSlots or 0) > 0 then
                stats[#stats + 1] = { label = "Keystone (K) Core", value = tostring(hull.keystoneSlots), tone = "good" }
            end
            if hull.stats then
                stats[#stats + 1] = { label = "Hull HP", value = tostring(hull.stats.maxHealth or 0), tone = "normal" }
                stats[#stats + 1] = {
                    label = "Shield HP",
                    value = string.format("%d (+%d/s)", hull.stats.maxShield or 0, hull.stats.shieldRegen or 0),
                    tone = "normal",
                }
            end
            if hull.capacitor then
                stats[#stats + 1] = {
                    label = "Capacitor",
                    value = string.format("%.0f (+%.0f/s)", hull.capacitor.maxCharge or 0, hull.capacitor.chargeRate or 0),
                    tone = "normal",
                }
            end
            local baseCargo = hull.cargoCapacity
                or (Config.game and Config.game.cargo and Config.game.cargo.holdCapacity) or 2400
            stats[#stats + 1] = { label = "Cargo Hold", value = string.format("%d m³", baseCargo),
                tone = hull.cargoCapacity and hull.cargoCapacity > 2400 and "good" or "normal" }
            if hull.bonuses then
                if hull.bonuses.miningRate and hull.bonuses.miningRate ~= 1 then
                    stats[#stats + 1] = { label = "Harvest Speed",
                        value = string.format("+%d%%", math.floor((hull.bonuses.miningRate - 1) * 100 + 0.5)), tone = "good" }
                end
                if hull.bonuses.scanRange and hull.bonuses.scanRange ~= 1 then
                    stats[#stats + 1] = { label = "Sensor Range",
                        value = string.format("+%d%%", math.floor((hull.bonuses.scanRange - 1) * 100 + 0.5)), tone = "good" }
                end
                if hull.bonuses.warpSpool and hull.bonuses.warpSpool > 1 then
                    stats[#stats + 1] = { label = "Warp Spool",
                        value = string.format("+%d%%", math.floor((hull.bonuses.warpSpool - 1) * 100 + 0.5)), tone = "good" }
                end
            end
            -- What it does by itself; a ship with several runs one at a time
            for _, trait in ipairs(hull.traits or {}) do
                abilityText = (abilityText and abilityText .. "\n" or "")
                    .. string.format("%s: %s", trait.displayName, trait.description)
            end
            origin = "Built at stations with a hullworks"
        else
            local g = tostring(item.group or "Goods")
            if string.lower(g):find("contraband") then
                stats[#stats + 1] = { label = "Legality", value = "Contraband (Scanned)", tone = "warn" }
                origin = "Pirate Fence · Illicit"
            elseif string.lower(g):find("raw") then
                origin = "Mined / Harvested"
            elseif string.lower(g):find("refined") then
                origin = "Refinery Production"
            elseif string.lower(g):find("component") then
                origin = "Factory Sub-Component"
            elseif string.lower(g):find("salvage") then
                origin = "Wrecks & Salvage Sites"
            end
        end
    end

    -- Build List / Shopping List requirement callout when hovering a needed item
    local okSL, ShoppingList = pcall(require, "Modules.Economy.Managers.ShoppingList")
    if okSL and ShoppingList and not ShoppingList:isEmpty() then
        local dockedKey = nil
        local okSt, Shared = pcall(require, "UI.HmGui.Views.Gameplay.StationTabs.Shared")
        if okSt and Shared and Shared.stationKey then
            local okK, k = pcall(Shared.stationKey)
            if okK then dockedKey = k end
        end
        local need = ShoppingList:itemNeed(item.id, dockedKey)
        if need and need.needed > 0 then
            if need.missing > 0 then
                stats[#stats + 1] = {
                    label = "Build List",
                    value = string.format("Need %d (Have %d · Short %d)", need.needed, need.have, need.missing),
                    tone = "warn",
                }
            else
                stats[#stats + 1] = {
                    label = "Build List",
                    value = string.format("Need %d (Have %d · Ready)", need.needed, need.have),
                    tone = "good",
                }
            end
        end
    end

    ---@param val number
    ---@param unit string
    ---@return string
    local function fmtMeasure(val, unit)
        if val >= 100 then
            local digits = tostring(math.floor(val + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
            return digits:gsub("^,", "") .. " " .. unit
        elseif val > 0 then
            return string.format("%.1f %s", val, unit)
        end
        return "0 " .. unit
    end
    local vol = item.volume ~= nil and item.volume or (item.mass or 0)
    local mass = item.mass or 0
    local massText = fmtMeasure(vol, "m³") .. " · " .. fmtMeasure(mass, "t")
    local priceText = formatCredits(item.startEquilibriumPrice)

    return {
        item = item,
        tier = tier,
        style = style,
        name = tostring(item.displayName or "Unknown Item"),
        group = group,
        badge = badge,
        stats = stats,
        ability = abilityText,
        description = desc,
        origin = origin,
        massText = massText,
        priceText = priceText,
    }
end

return ItemTiers

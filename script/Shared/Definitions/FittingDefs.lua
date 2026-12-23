-- Types --
local FittingDefinition = require("Shared.Types.FittingDefinition")
local Fittings = require("Shared.Registries.Fittings")
-- The fittings name items, so the item registry has to be filled first.
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")
local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")

-- What a ship can be fitted with: the weapons that go in its mounts and the
-- modules that go in its slots. Every one of them is an item you buy or make
-- (see doc/items.md), so a loadout is goods you own and had hauled to where
-- your ship is.
--
-- They come from res/data/modules.toml (its header explains every field).
-- Every fitting carries an explicit `id`, permanent and never reused: a
-- ship's loadout records them.
--
-- Weapons name a weapon definition (Shared/Definitions/WeaponDefs.lua) and
-- the smallest mount they fit. Modules carry `effects`, added up over the
-- whole fit by ShipFittingSystem (`add` summed, `scale` multiplied), and an
-- `ability` when they do something on command.

local Slot = FittingDefinition.Slot
local Stat = FittingDefinition.Stat
local Weapon = Enums.Weapon
local Size = Weapon.MountSizeClass

local FIELDS = { "id", "name", "item", "slot", "description", "weapon", "size", "class", "effects", "ability", "tool",
    "prize", "blackMarket", "line", "rank", "pattern", "keystone" }
-- A module's size class (EVE's S/M/L/capital): it fits a hull of that class
-- or bigger (Shared/Definitions/HullDefs.lua); a C module only a capital
local CLASSES = { S = true, M = true, L = true, C = true }
local TOOL_KINDS = { mining = true, moon = true, planet = true, salvage = true, scoop = true, collector = true, carve = true,
    harrow = true }
local TOOL_FIELDS = { "kind", "cycle", "units", "wake" }
local EFFECTS_FIELDS = { "add", "scale" }
local ABILITY_FIELDS = { "key", "cooldown", "duration", "magnitude" }

-- The stats a module may name, as their values in FittingDefinition.Stat
---@type table<string, boolean>
local STATS = {}
for _, value in pairs(Stat) do STATS[value] = true end

--- A module's `effects.add` or `effects.scale`, checked.
---@param f Fields
---@param effects Fields the TOML's `effects`
---@param kind string "add" or "scale"
---@return table<string, number>|nil by FittingDefinition.Stat
local function statTable(f, effects, kind)
    local out = effects:optNumMap(kind)
    if out == nil then return nil end
    for stat in pairs(out) do
        if not STATS[stat] then
            ---@type string[]
            local names = {}
            for name in pairs(STATS) do names[#names + 1] = name end
            table.sort(names)
            f:fail("effects.%s names no stat '%s' (stats: %s)", kind, tostring(stat), table.concat(names, ", "))
        end
    end
    return out
end

local file = Toml.load("modules.toml")
if type(file.module) ~= "table" or #file.module == 0 then
    error("res/data/modules.toml has no [[module]] entries", 0)
end

---@type table<integer, string>
local ids = {}
---@type table<integer, string>
local claimed = {}
local slots = {
    [Slot.Weapon] = true,
    [Slot.Module] = true,
    [Slot.Auxiliary] = true,
    [Slot.Keystone] = true,
}
for _, f in ipairs(Fields.of(file, "modules.toml"):subList("module", "module", FIELDS)) do
    local id = f:id()
    f:unique(ids, id)
    local name = f:str("name")
    local itemName = f:str("item")
    local item = Items:getByName(itemName)
    if not item then f:fail("`item` names no item '%s' (names are as in items.toml)", itemName) end
    assert(item)
    if claimed[item.id] then f:fail("is the item '%s', which '%s' already is", itemName, claimed[item.id]) end
    claimed[item.id] = name
    local slot = f:oneOf("slot", slots)

    ---@type FittingDefinitionArgs
    local def = {
        id = id,
        name = name,
        description = f:optStr("description"),
        slot = slot,
        itemName = item.name,
        -- Won, not made: a bounty prize (no recipe makes it; data-check knows)
        prize = f:optBool("prize"),
        -- Sold only by pirate fences (no recipe makes it; data-check knows)
        blackMarket = f:optBool("blackMarket"),
    }
    -- Faction gear: a realm's or clan's line, awarded for rank with it (no
    -- recipe makes it; data-check knows)
    if f:get("line") ~= nil or f:get("rank") ~= nil then
        def.line = f:str("line")
        def.rank = f:int("rank", 1)
        if def.rank > 4 then f:fail("`rank` is 1 to 4") end
    end
    -- A Mk II pattern: the player's hub reverse-engineers it from the named
    -- fitting and then builds it (SovereignResearch; no recipe makes it)
    def.pattern = f:optStr("pattern")
    -- Won, sold by a fence, awarded or researched: kept off the markets and the haulers
    if def.prize or def.line or def.pattern then item.prize = true end
    if slot == Slot.Weapon then
        def.sizeClass = Size[f:oneOf("size", Size)]
        if f:get("effects") or f:get("ability") or f:get("keystone") then
            f:fail("a weapon takes no `effects`, `ability`, or `keystone`")
        end
        if f:get("tool") ~= nil then
            -- A tool on a mount (the mining laser), not a gun
            if f:get("weapon") ~= nil then f:fail("a mount fitting is a `weapon` or a `tool`, not both") end
            local tool = f:sub("tool", TOOL_FIELDS)
            local kind = tool:oneOf("kind", TOOL_KINDS)
            local cycle = tool:num("cycle")
            if cycle <= 0 then f:fail("tool.cycle must be seconds above 0") end
            local units = tool:int("units", 1)
            def.tool = {
                kind = kind,
                cycle = cycle,
                units = units,
                wake = tool:optNum("wake"),
            }
        else
            def.weaponId = Weapon.Type[f:oneOf("weapon", Weapon.Type)]
        end
    else
        if f:get("weapon") or f:get("size") or f:get("tool") then
            f:fail("only a mount fitting has `weapon`, `tool` and `size`")
        end
        def.moduleClass = f:optOneOf("class", CLASSES) or (slot == Slot.Keystone and "C" or "S")
        if slot == Slot.Keystone and def.moduleClass ~= "C" then
            f:fail("a keystone module must be class 'C' (Capital-only)")
        end
        def.keystone = f:optBool("keystone")
        local effects = f:optSub("effects", EFFECTS_FIELDS)
        if effects then
            def.effects = { add = statTable(f, effects, "add"), scale = statTable(f, effects, "scale") }
        end
        local ability = f:optSub("ability", ABILITY_FIELDS)
        if ability then
            def.ability = {
                key = ability:str("key"),
                cooldown = ability:num("cooldown", 0),
                duration = ability:optNum("duration"),
                magnitude = ability:optNum("magnitude"),
            }
        end
    end
    Fittings:add(FittingDefinition(def), item.id)
end

return Fittings

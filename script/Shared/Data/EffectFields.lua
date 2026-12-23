local FittingDefinition = require("Shared.Types.FittingDefinition")

--- The `effects` and `ability` of a module (modules.toml) or of a hull's own
--- trait (hulls.toml), read and checked the same way.
---@class (exact) EffectFields
---@field effects fun(f: Fields): { add?: table<string, number>, scale?: table<string, number> }|nil
---@field ability fun(f: Fields): FittingAbility|nil
local EffectFields = {}

local EFFECTS_FIELDS = { "add", "scale" }
local ABILITY_FIELDS = { "key", "cooldown", "duration", "magnitude" }

-- The stats that may be named, as their values in FittingDefinition.Stat
---@type table<string, boolean>
local STATS = {}
for _, value in pairs(FittingDefinition.Stat) do STATS[value] = true end

--- An `effects.add` or `effects.scale`, checked.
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

---@param f Fields
---@return { add?: table<string, number>, scale?: table<string, number> }|nil
function EffectFields.effects(f)
    local effects = f:optSub("effects", EFFECTS_FIELDS)
    if not effects then return nil end
    return { add = statTable(f, effects, "add"), scale = statTable(f, effects, "scale") }
end

---@param f Fields
---@return FittingAbility|nil
function EffectFields.ability(f)
    local ability = f:optSub("ability", ABILITY_FIELDS)
    if not ability then return nil end
    return {
        key = ability:str("key"),
        cooldown = ability:num("cooldown", 0),
        duration = ability:optNum("duration"),
        magnitude = ability:optNum("magnitude"),
    }
end

return EffectFields

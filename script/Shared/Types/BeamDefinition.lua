---Constructor and validation for beam definitions.
---Builds a normalized definition table from a spec and registers it with
---BeamRegistry; Shared/Definitions/BeamDefs.lua is the data source.
local BeamRegistry = require("Shared.Registries.BeamRegistry")

---@class WeaponImpactFlash
---@field color Color
---@field intensity number
---@field radius number
---@field duration number

---@class WeaponImpactPreset
---@field hull? WeaponImpactFlash
---@field shield? WeaponImpactFlash

---@class WeaponFiringLight
---@field color Color
---@field radius number
---@field intensity number
---@field muzzleOffset number
---@field duration number
---@field fadeOutDuration number

---@class WeaponVisual: ProjectileVisual, BeamVisual
---@field kind? integer
---@field firingLight? WeaponFiringLight

---@class BeamSwayConfig
---@field amplitude number
---@field frequency number
---@field secondaryFrequency? number
---@field secondaryAmplitude? number

---Fields every weapon effect (beam or projectile) may carry; the weapon
---generator sets the optional ones on its clones.
---@class WeaponEffectDefinition
---@field id integer
---@field kind integer|nil Enums.Weapon.Effect, set by the constructor
---@field name string
---@field visual WeaponVisual
---@field impact WeaponImpactPreset|nil
---@field duration number|nil
---@field burst { count: integer, gap: number }|nil
---@field generatedRef ProceduralContentIdentity|nil
---@field archetype string|integer|nil
---@field shaderKey string|nil

---@class BeamDefinitionConstructor: WeaponEffectDefinition
---@field tickInterval number
---@field sway BeamSwayConfig|nil

---@class BeamDefinition: BeamDefinitionConstructor
---@overload fun(args: BeamDefinitionConstructor): BeamDefinition
local BeamDefinition = Class("BeamDefinition")

---@param args BeamDefinitionConstructor
---@return BeamDefinition|nil
function BeamDefinition.new(args)
    if not args.id or args.id <= 0 then
        Log.Warn("No valid ID set for BeamDefinition")
        return nil
    elseif not args.name or #args.name == 0 then
        Log.Warn("No name set for BeamDefinition: " .. tostring(args.id))
        return nil
    elseif BeamRegistry[args.id] then
        Log.Warn("Attempting to recreate BeamDefinition: " .. tostring(args.id))
        return BeamRegistry[args.id]
    end

    ---@class BeamDefinition
    local definition = setmetatable({}, BeamDefinition --[[@as table<string, unknown>]])
    definition.kind = Enums.Weapon.Effect.Beam
    for field, value in pairs(args --[[@as table<string, TableVal>]]) do
        (definition --[[@as table<string, TableVal>]])[field] = value
    end

    BeamRegistry:new(args.id, definition)
    return definition
end

return BeamDefinition

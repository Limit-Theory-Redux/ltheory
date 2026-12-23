---Constructor and validation for laser profile definitions.
---Builds a normalized definition table from a spec and registers it with
---LaserProfileRegistry; Shared/Definitions/LaserProfileDefs.lua is the data
---source.
local LaserProfileRegistry = require("Shared.Registries.LaserProfileRegistry")

---@class (exact) LaserProfileDefinitionConstructor
---@field id integer
---@field name string
---@field family integer
---@field wavelengthNm number
---@field photonEnergyEv number
---@field powerWatts number
---@field strength number
---@field baseDamagePerSecond number
---@field damagePerSecond number|nil
---@field presentation WeaponVisual

local laserProfileClass = Class("LaserProfileDefinition")
---@class (exact) LaserProfileDefinition: LaserProfileDefinitionConstructor
---@field kind integer|nil Enums.Weapon.Effect, set by the constructor
---@field new? fun(args: LaserProfileDefinitionConstructor): LaserProfileDefinition|nil
---@overload fun(args: LaserProfileDefinitionConstructor): LaserProfileDefinition
local LaserProfileDefinition = laserProfileClass

---@param args LaserProfileDefinitionConstructor
---@return LaserProfileDefinition|nil
function LaserProfileDefinition.new(args)
    if not args.id or args.id <= 0 then
        Log.Warn("No valid ID set for LaserProfileDefinition")
        return nil
    elseif not args.name or #args.name == 0 then
        Log.Warn("No name set for LaserProfileDefinition: " .. tostring(args.id))
        return nil
    elseif not args.family or args.family <= 0 then
        Log.Warn("No valid family set for LaserProfileDefinition: " .. tostring(args.id))
        return nil
    elseif not args.wavelengthNm or args.wavelengthNm <= 0 then
        Log.Warn("No valid wavelength set for LaserProfileDefinition: " .. tostring(args.id))
        return nil
    elseif not args.strength or args.strength <= 0 then
        Log.Warn("No valid strength set for LaserProfileDefinition: " .. tostring(args.id))
        return nil
    elseif LaserProfileRegistry[args.id] then
        Log.Warn("Attempting to recreate LaserProfileDefinition: " .. tostring(args.id))
        return LaserProfileRegistry[args.id]
    end

    ---@class (exact) LaserProfileDefinition
    local definition = setmetatable({}, laserProfileClass)
    definition.kind = Enums.Weapon.Effect.Beam
    for field, value in pairs(args) do
        rawset(definition, field, value)
    end
    definition.photonEnergyEv = definition.photonEnergyEv
        or (1239.841984 / definition.wavelengthNm)
    definition.damagePerSecond = definition.baseDamagePerSecond
        and definition.baseDamagePerSecond * definition.strength
        or nil

    LaserProfileRegistry:new(args.id, definition)
    return definition
end

return LaserProfileDefinition

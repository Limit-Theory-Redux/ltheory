---Constructor and validation for projectile definitions.
---Builds a normalized definition table from a spec and registers it with
---ProjectileRegistry; Shared/Definitions/ProjectileDefs.lua is the data
---source.
local ProjectileRegistry = require("Shared.Registries.ProjectileRegistry")

---@class (exact) ProjectileDefinitionConstructor: WeaponEffectDefinition
---@field speed number
---@field lifetime number
---@field scale number
---@field guidance ProjectileGuidance|nil

local projectileClass = Class("ProjectileDefinition")
---@class (exact) ProjectileDefinition: ProjectileDefinitionConstructor
---@field new? fun(args: ProjectileDefinitionConstructor): ProjectileDefinition|nil
---@overload fun(args: ProjectileDefinitionConstructor): ProjectileDefinition
local ProjectileDefinition = projectileClass

---@param args ProjectileDefinitionConstructor
---@return ProjectileDefinition|nil
function ProjectileDefinition.new(args)
    if not args.id or args.id <= 0 then
        Log.Warn("No valid ID set for ProjectileDefinition")
        return nil
    elseif not args.name or #args.name == 0 then
        Log.Warn("No name set for ProjectileDefinition: " .. tostring(args.id))
        return nil
    elseif ProjectileRegistry[args.id] then
        Log.Warn("Attempting to recreate ProjectileDefinition: " .. tostring(args.id))
        return ProjectileRegistry[args.id]
    end

    ---@class (exact) ProjectileDefinition
    local definition = setmetatable({}, projectileClass)
    definition.kind = Enums.Weapon.Effect.Projectile
    for field, value in pairs(args) do
        rawset(definition, field, value)
    end

    ProjectileRegistry:new(args.id, definition)
    return definition
end

return ProjectileDefinition

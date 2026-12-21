---Constructor and validation for projectile definitions.
---Builds a normalized definition table from a spec and registers it with
---ProjectileRegistry; Shared/Definitions/ProjectileDefs.lua is the data
---source.
local ProjectileRegistry = require("Shared.Registries.ProjectileRegistry")

---@class ProjectileDefinitionConstructor: WeaponEffectDefinition
---@field speed number
---@field lifetime number
---@field scale number
---@field guidance ProjectileGuidance|nil

---@class ProjectileDefinition: ProjectileDefinitionConstructor
---@overload fun(args: ProjectileDefinitionConstructor): ProjectileDefinition
local ProjectileDefinition = Class("ProjectileDefinition")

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

    ---@class ProjectileDefinition
    local definition = setmetatable({}, ProjectileDefinition --[[@as table<string, unknown>]])
    definition.kind = Enums.Weapon.Effect.Projectile
    for field, value in pairs(args --[[@as table<string, TableVal>]]) do
        (definition --[[@as table<string, TableVal>]])[field] = value
    end

    ProjectileRegistry:new(args.id, definition)
    return definition
end

return ProjectileDefinition

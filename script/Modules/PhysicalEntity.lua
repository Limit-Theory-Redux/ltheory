local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")

---An entity of a kind ("PlanetEntity") with a place in the world; named later, if at all.
---@param kind string
---@param seed integer
---@return Entity
return function(kind, seed, ...)
    return Entity.CreateKind(
        kind,
        Core.Seed(seed),
        Physics.Transform(),
        Physics.Mass(),
        ...
    )
end

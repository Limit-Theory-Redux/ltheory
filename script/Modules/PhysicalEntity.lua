local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")

---@param name string
---@param seed GameSeed
---@return Entity
---@param ... Component more components
return function(name, seed, ...)
    return Entity.Create(
        name,
        Core.Seed(seed),
        Physics.Transform(),
        Physics.Mass(),
        ...
    )
end

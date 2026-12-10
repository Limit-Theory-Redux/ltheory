local PhysicalEntity = require("Modules.PhysicalEntity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Core = require("Modules.Core.Components")
local Travel = require("Modules.Travel.Components")

---A jump gate: its hull, a body ships collide with (its mouth open), and the gate it is.
---@param seed integer
---@param meshes MeshWithMaterial[]
---@param gate GateComponent
---@return Entity
return function(seed, meshes, gate)
    return PhysicalEntity("GateEntity", seed,
        gate,
        Physics.RigidBody(),
        Rendering.Render(meshes),
        Core.Health(nil))
end

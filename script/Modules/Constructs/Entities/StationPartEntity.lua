local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")

--- A station's moving part (`StationPartComponent`): its mesh drawn on a body of its own that nothing
--- collides with (the station's body holds the part at rest for that) and that is not in the physics
--- world; `StationMotionSystem` places it.
---@param station Entity
---@param meshes MeshWithMaterial[]
---@param part table {pivot: Vec3f, axis: Vec3f, radius, gravity, sign, phase, rate}
---@return Entity
return function(station, meshes, part)
    local entity = Entity.CreateKind(
        "StationPartEntity",
        Physics.Transform(),
        Physics.RigidBody(),
        Rendering.Render(meshes),
        Constructs.StationPart(station, part.pivot, part.axis, part.radius, part.gravity, part.sign, part.phase,
            part.rate)
    )
    local rb = RigidBody.CreateBox()
    rb:setKinematic(true)
    rb:setCollidable(false)
    entity:get(Physics.RigidBody):setRigidBody(rb)
    return entity
end

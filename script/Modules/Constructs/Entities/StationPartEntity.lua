local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")

--- A station's moving part (`StationPartComponent`): its mesh is drawn on a
--- non-collidable kinematic body kept out of the physics world; `StationMotionSystem`
--- places and rotates it relative to its parent station every frame.
---@param station Entity
---@param meshes MeshWithMaterial[]
---@param part { pivot: Vec3f, axis: Vec3f, sign?: number, phase?: number, rate?: number }
---@return Entity
return function(station, meshes, part)
    local entity = Entity.Create(
        "StationPartEntity",
        Physics.Transform(),
        Physics.RigidBody(),
        Rendering.Render(meshes),
        Constructs.StationPart(station, part.pivot, part.axis, part.sign or 1, part.phase or 0, part.rate or 0.12)
    )
    local rb = RigidBody.CreateBox()
    rb:setKinematic(true)
    rb:setCollidable(false)
    entity:get(Physics.RigidBody):setRigidBody(rb)
    return entity
end

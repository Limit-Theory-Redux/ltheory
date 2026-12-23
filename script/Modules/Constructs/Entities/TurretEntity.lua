local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")

---@param mountId string
---@param localPosition Position
---@param meshes MeshWithMaterial[]|nil
---@param config { position?: Position, scale?: number, localRotation?: Quat, weaponId?: integer, weaponRef?: ProceduralContentRef, pairId?: string, mountSizeClass?: string, mountRole?: string, surfaceBand?: string, trackingModuleRef?: ProceduralContentRef, trackingModuleStats?: table<string, number>, yawMin?: number, yawMax?: number, pitchMin?: number, pitchMax?: number, traverseRate?: number }|nil
---@return Entity, TurretComponent
return function(mountId, localPosition, meshes, config)
    config = config or {}

    local turretComponent = Constructs.Turret(mountId, localPosition, config)
    local entity = Entity.Create(
        "TurretEntity",
        Physics.Transform(),
        Physics.RigidBody(),
        Rendering.Render(meshes or {}),
        turretComponent
    )

    local rb = RigidBody.CreateBox()
    rb:setKinematic(true)
    rb:setCollidable(false)
    rb:setPos(config.position or localPosition or Position())
    rb:setScale(config.scale or 1)
    entity:get(Physics.RigidBody):setRigidBody(rb)

    return entity, turretComponent
end

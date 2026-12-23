local Component = require("Core.ECS.Component")

---@class (exact) TurretConfig
---@field localRotation? Quat
---@field weaponId? integer
---@field weaponRef? ProceduralContentRef
---@field pairId? string
---@field mountSizeClass? string
---@field mountRole? string
---@field surfaceBand? string
---@field trackingModuleRef? ProceduralContentRef
---@field trackingModuleStats? table<string, number>
---@field yawMin? number
---@field yawMax? number
---@field pitchMin? number
---@field pitchMax? number
---@field traverseRate? number

---@param self TurretComponent
---@param mountId string
---@param localPosition Position
---@param config? TurretConfig
local function initTurretComponent(self, mountId, localPosition, config)
    self:setComponentName("Turret")

    assert(type(mountId) == "string" and #mountId > 0)
    self.mountId = mountId
    self.localPosition = localPosition or Position()
    self.localRotation = config and config.localRotation or Quat.Identity()
    assert(type(config) == "table"
        and ((type(config.weaponId) == "number" and config.weaponId > 0)
            or (type(config.weaponRef) == "table" and config.weaponRef.canonicalKey)),
        "turret " .. mountId .. " requires an explicit weaponId or procedural weaponRef")
    ---@cast config -nil
    self.weaponId = config.weaponId
    self.weaponRef = config.weaponRef
    self.pairId = config.pairId
    self.mountSizeClass = config.mountSizeClass
    self.mountRole = config.mountRole
    self.surfaceBand = config.surfaceBand
    self.trackingModuleRef = config.trackingModuleRef
    self.trackingModuleStats = config.trackingModuleStats or {}
    self.burstRemaining = 0
    self.burstGap = 0

    self.yaw = 0
    self.pitch = 0
    self.desiredYaw = 0
    self.desiredPitch = 0
    self.yawMin = config and config.yawMin or -math.pi
    self.yawMax = config and config.yawMax or math.pi
    self.pitchMin = config and config.pitchMin or -math.rad(65)
    self.pitchMax = config and config.pitchMax or math.rad(82)
    self.traverseRate = config and config.traverseRate or math.rad(210)
    self.cooldown = 0
    self.ready = false
end

---@class (exact) TurretComponent: Component
---@field mountId string
---@field localPosition Position
---@field localRotation Quat
---@field weaponId integer|nil
---@field weaponRef ProceduralContentRef|nil
---@field weapon WeaponDefinition|nil
---@field pairId string|nil
---@field mountSizeClass string|nil a Weapon.MountSizeClass
---@field mountRole string|nil a Weapon.MountRole
---@field surfaceBand string|nil a Weapon.MountSurfaceBand
---@field trackingModuleRef ProceduralContentRef|nil
---@field trackingModuleStats table<string, number>
---@field burstRemaining integer
---@field burstGap number
---@field yaw number
---@field pitch number
---@field desiredYaw number
---@field desiredPitch number
---@field yawMin number
---@field yawMax number
---@field pitchMin number
---@field pitchMax number
---@field traverseRate number
---@field cooldown number
---@field ready boolean
---@field aimError number|nil
---@field withinAimLimits boolean|nil
---@field silenced boolean|nil true when a Vow Engine has sworn the ship to another gun
---@field groupDisabled boolean|nil true when the mount's weapon group is toggled off
---@field fireSolution WeaponFireSolution|nil where its next shot goes (WeaponTrackingSystem), nil when it has none
---@field aimPosition Position|nil
---@field inRange boolean|nil
---@field hasLineOfSight boolean|nil
---@field shotGlow number|nil how recently it fired: 1 at the shot, fading out (the HUD's flash)
---@overload fun(mountId: string, localPosition: Position, config?: TurretConfig): TurretComponent
local TurretComponent = Subclass("TurretComponent", Component, initTurretComponent)

function TurretComponent:getMountId()
    return self.mountId
end

function TurretComponent:getLocalPosition()
    return self.localPosition
end

---@param position Position
function TurretComponent:setLocalPosition(position)
    self.localPosition = position
end

function TurretComponent:getLocalRotation()
    return self.localRotation
end

function TurretComponent:getWeaponId()
    return self.weaponId
end

function TurretComponent:getYaw()
    return self.yaw
end

---@param yaw number
function TurretComponent:setYaw(yaw)
    self.yaw = yaw
end

function TurretComponent:getPitch()
    return self.pitch
end

---@param pitch number
function TurretComponent:setPitch(pitch)
    self.pitch = pitch
end

return TurretComponent

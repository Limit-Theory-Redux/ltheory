local Component = require("Core.ECS.Component")

---@class (exact) BeamSwayBasis
---@field distance? number
---@field lookX? number
---@field lookY? number
---@field lookZ? number
---@field rightX number
---@field rightY number
---@field rightZ number
---@field upX number
---@field upY number
---@field upZ number

---@class (exact) BeamVisual
---@field bodyColor? Color
---@field beamWidth? number
---@field lightColor? Color
---@field lightRadius? number
---@field lightIntensity? number

---@param self BeamComponent
---@param source Entity
---@param target Entity
---@param effect BeamDefinition
---@param damagePerSecond number
---@param duration number
---@param targetPoint Position|Vec3f|nil
---@param visual BeamVisual|nil
---@param targetPointLocal Vec3f|nil
---@param aimAngles Vec3f|nil
---@param swayPhase number|nil
---@param swayTime number|nil
---@param swayBasis BeamSwayBasis|nil
local function initBeamComponent(self, source, target, effect, damagePerSecond, duration, targetPoint, visual, targetPointLocal, aimAngles, swayPhase, swayTime, swayBasis)
    self:setComponentName("Beam")
    self.source = source
    self.sourceShip = nil
    self.target = target
    self.effect = effect
    self.damagePerSecond = damagePerSecond or 0
    self.duration = duration or 0
    self.baseTargetPoint = targetPoint
    self.targetPoint = targetPoint
    self.targetPointLocal = targetPointLocal
    self.aimAngles = aimAngles or Vec3f()
    self.swayPhase = swayPhase or 0
    self.swayTime = swayTime or 0
    self.swayBasis = swayBasis
    self.visual = visual or effect.visual
    self.remainingDuration = self.duration
    local tickInterval = effect and effect.tickInterval or 0
    self.nextTick = tickInterval and tickInterval > 0 and tickInterval or 0
end

---@class (exact) BeamComponent: Component
---@field source Entity
---@field sourceShip Entity|nil
---@field target Entity
---@field effect BeamDefinition
---@field damagePerSecond number
---@field duration number
---@field baseTargetPoint Position|Vec3f|nil
---@field targetPoint Position|Vec3f|nil
---@field targetPointLocal Vec3f|nil
---@field aimAngles Vec3f
---@field swayPhase number
---@field swayTime number
---@field swayBasis BeamSwayBasis|nil
---@field visual BeamVisual|nil
---@field remainingDuration number
---@field nextTick number
---@field _rpgResolved boolean|nil its hit roll was made (TurretHitModel)
---@field _rpgHit boolean|nil
---@field _rpgMult number|nil the rolled hit's damage multiplier
---@field hitValidated boolean|nil whether it struck this frame (BeamSystem)
---@field hitReason string|nil
---@overload fun(source: Entity, target: Entity, effect: BeamDefinition, damagePerSecond: number, duration: number, targetPoint: Position|Vec3f|nil, visual: BeamVisual|nil, targetPointLocal: Vec3f|nil, aimAngles: Vec3f|nil, swayPhase: number|nil, swayTime: number|nil, swayBasis: BeamSwayBasis|nil): BeamComponent
local BeamComponent = Subclass("BeamComponent", Component, initBeamComponent)

function BeamComponent:getSource()
    return self.source
end

---@return Entity
function BeamComponent:getSourceShip()
    return self.sourceShip or self.source
end

function BeamComponent:getTarget()
    return self.target
end

function BeamComponent:getTargetPoint()
    return self.targetPoint
end

function BeamComponent:getBaseTargetPoint()
    return self.baseTargetPoint
end

function BeamComponent:getTargetPointLocal()
    return self.targetPointLocal
end

function BeamComponent:getEffect()
    return self.effect
end

function BeamComponent:getVisual()
    return self.visual
end

function BeamComponent:getDamagePerSecond()
    return self.damagePerSecond
end

function BeamComponent:getRemainingDuration()
    return self.remainingDuration
end

return BeamComponent

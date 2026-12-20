local Component = require("Core.ECS.Component")

---@class ProjectileGuidance
---@field fuelLifetime? number
---@field turnRate? number
---@field leadFactor? number
---@field mode? string
---@field lockConeCos? number
---@field armDelay? number
---@field acceleration? number
---@field maxSpeed? number
---@field proximityRadius? number
---@field maximumTurnRate? number
---@field maximumAcceleration? number
---@field thrust? number
---@field maximumSpeed? number
---@field seekerLeadTime? number

---@class ProjectileVisual
---@field dissipationDuration? number
---@field lightColor? Color
---@field lightRadius? number
---@field lightIntensity? number
---@field color? Color
---@field scale? number

---@class ProjectileGuidanceState
---@field elapsed? number
---@field armed? boolean
---@field lost? boolean
---@field lastTargetPos? Position|Vec3f

---@class ProjectileComponent: Component
---@field source Entity
---@field velocity Vec3f
---@field damage number
---@field remainingLifetime number
---@field guidance ProjectileGuidance|nil
---@field targetBody RigidBody|nil
---@field targetEntity Entity|nil
---@field visual ProjectileVisual
---@field dissipationDuration number
---@field guidanceFuel number|nil
---@field guidanceState ProjectileGuidanceState
---@field previousPosition Position|Vec3f|nil
---@field sourceShip Entity|nil
---@field _rpgResolved boolean|nil its hit roll was made (TurretHitModel)
---@field _rpgHit boolean|nil
---@field _rpgMult number|nil the rolled hit's damage multiplier
---@overload fun(source: Entity, velocity: Vec3f, damage: number, lifetime: number, guidance?: ProjectileGuidance, targetBody?: RigidBody, targetEntity?: Entity, visual?: ProjectileVisual): ProjectileComponent
local ProjectileComponent = Subclass("ProjectileComponent", Component, function(self, source, velocity, damage, lifetime, guidance, targetBody, targetEntity, visual)
    ---@cast self ProjectileComponent
    ---@cast source Entity
    ---@cast velocity Vec3f
    ---@cast damage number
    ---@cast lifetime number
    ---@cast guidance ProjectileGuidance|nil
    ---@cast targetBody RigidBody|nil
    ---@cast targetEntity Entity|nil
    ---@cast visual ProjectileVisual|nil
    self:setComponentName("Projectile")
    self.source = source
    self.velocity = velocity or Vec3f()
    self.damage = damage or 0
    self.remainingLifetime = lifetime or 0
    self.guidance = guidance
    self.targetBody = targetBody
    self.targetEntity = targetEntity
    self.visual = visual or {}
    self.dissipationDuration = math.max(0, self.visual.dissipationDuration or 0)
    self.guidanceFuel = guidance and guidance.fuelLifetime or nil
    self.guidanceState = {}
    self.previousPosition = nil
end)

function ProjectileComponent:getSource()
    return self.source
end

function ProjectileComponent:getVelocity()
    return self.velocity
end

---@param velocity Vec3f
function ProjectileComponent:setVelocity(velocity)
    self.velocity = velocity
end

function ProjectileComponent:getDamage()
    return self.damage
end

function ProjectileComponent:getRemainingLifetime()
    return self.remainingLifetime
end

---@param lifetime number
function ProjectileComponent:setRemainingLifetime(lifetime)
    self.remainingLifetime = lifetime
end

return ProjectileComponent

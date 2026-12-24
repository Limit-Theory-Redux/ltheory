local Component = require("Core.ECS.Component")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Without a size or light reach given: a fireball of 100 m radius, lighting 150 m round it.
local DEFAULT_SIZE_M, DEFAULT_LIGHT_M = 100, 150

---@class ExplosionEffectComponent: Component
---@overload fun(config?: table): ExplosionEffectComponent
---Data-only parameters and runtime state for a volumetric explosion effect.
---Behavior (aging, looping, teardown, light envelope) lives in
---ExplosionEffectSystem; rendering reads this component in the scene passes.
---
---Loop mode: when `loop` is true the system restarts the effect every
---`duration` seconds instead of destroying the entity - one persistent
---entity replaces periodic spawn/destroy churn for repeating effects.
---
---Frozen: while `frozen` is true the system leaves `age` alone (and never
---removes the effect), so whoever froze it can scrub through it.
---
---Flare: with `flare` true, ExplosionEffectSystem:drawFlares draws a lens
---flare for the ignition flash.
local ExplosionEffectComponent = Subclass("ExplosionEffectComponent", Component, function(self, config)
    config = config or {}
    self:setComponentName("ExplosionEffect")

    -- Static visual parameters.
    ---Deterministic shader seed (per-instance noise variation).
    self.seed = config.seed or 0
    ---What blew up, a name in `VacuumBlast.Kind`.
    self.kind = config.kind or "ship"
    ---The way it is thrown (a unit Vec3f), for a kind that throws.
    self.way = config.way
    ---More gas than its kind has, as a share of it (a hold's).
    self.gas = config.gas or 0
    ---About how far its fire shows, in world units.
    self.size = config.size or ScaleConfig:toGameUnits(DEFAULT_SIZE_M, "starSystem")

    -- Lifetime state (owned by ExplosionEffectSystem).
    self.age = 0.0
    self.duration = config.duration or 2.5
    self.loop = config.loop == true
    self.frozen = false
    self.flare = config.flare == true

    -- Deferred point-light parameters (illumination of nearby hulls).
    self.lightColor = config.lightColor or Color(1.0, 0.55, 0.25, 1.0)
    self.lightIntensity = config.lightIntensity or 3.0
    self.lightRadius = config.lightRadius or ScaleConfig:toGameUnits(DEFAULT_LIGHT_M, "starSystem")
    -- Game units a second: it carries on with the ship that blew up (nil: it stays put).
    self.velocity = config.velocity
end)

return ExplosionEffectComponent

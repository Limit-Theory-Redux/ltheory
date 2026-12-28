local Entity        = require("Core.ECS.Entity")
local Core          = require("Modules.Core.Components")
local Physics       = require("Modules.Physics.Components")
local Rendering     = require("Modules.Rendering.Components")
local ScaleConfig   = require("Config.Gen.UniverseScaleConfig")

local ExplosionEffectComponent =
    require("Modules.Constructs.Components.ExplosionEffectComponent")
local VacuumBlast = require("Shared.Helpers.VacuumBlast")
local CombatEvents = require("Shared.Helpers.CombatEvents")

---Render callback, run by RenderCoreSystem in the see-through passes: its gas in the alpha pass, its pieces
---in the additive one.
local spec = {}
local function render(entity, blendMode)
    local config = entity:get(ExplosionEffectComponent)
    local transform = entity:get(Physics.Transform)
    if not config or not transform or config.age >= config.duration then return end
    spec.kind, spec.pos = VacuumBlast.Kind[config.kind], transform:getPos()
    spec.age, spec.life, spec.size, spec.seed = config.age, config.duration, config.size, config.seed
    spec.way, spec.gas = config.way, config.gas
    VacuumBlast.draw(blendMode, spec)
end

---Transient explosion in vacuum (`VacuumBlast`): its gas and pieces, and the light it
---throws on what is round it. Aging, looping and teardown are owned by
---ExplosionEffectSystem (call update(dt) once per frame); spawn-and-forget.
---@param seed integer
---@param config table {position, size, duration, kind?, way?, gas?, loop?, flare?, velocity?,
--- lightColor=Color, lightIntensity, lightRadius} (`kind`, `way` and `gas`: `ExplosionEffectComponent`)
---@return Entity
return function(seed, config)
    config = config or {}

    local entity = Entity.CreateKind(
        "ExplosionEffectEntity",
        Core.Seed(seed or 0),
        Physics.Transform(),
        Rendering.PointLight(
            config.lightColor or Color(1.0, 0.55, 0.25, 1.0),
            config.lightRadius or ScaleConfig:toGameUnits(150, "starSystem"), -- the component's default
            config.lightIntensity or 3.0),
        ExplosionEffectComponent({
            seed = seed or 0,
            size = config.size,
            duration = config.duration,
            kind = config.kind,
            way = config.way,
            gas = config.gas,
            loop = config.loop,
            flare = config.flare,
            lightColor = config.lightColor,
            lightIntensity = config.lightIntensity,
            lightRadius = config.lightRadius,
            velocity = config.velocity,
        }),
        Rendering.Render(render, { BlendMode.Additive, BlendMode.Alpha }))

    local transform = entity:get(Physics.Transform)
    transform:setPos(config.position or Position())
    entity:get(Rendering.PointLight):setLimited(true)
    if not config.loop then
        CombatEvents:blast(transform:getPos(), entity:get(ExplosionEffectComponent).size, config.kind)
    end
    return entity
end

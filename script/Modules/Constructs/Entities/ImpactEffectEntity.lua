local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")
local ImpactLightBudget = require("Shared.Helpers.ImpactLightBudget")
local HullSide = require("Shared.Helpers.HullSide")
local VacuumBlast = require("Shared.Helpers.VacuumBlast")
local Registry = require("Core.ECS.Registry")
local Celestial = require("Modules.CelestialObjects.Components")

local arcMesh, arcShader, ArcBlock

-- The burst's least half size on screen, as a share of its distance (a few pixels at 1080p).
local MIN_ANGULAR_SIZE = 0.004
-- The burst's half size, in its light's reach: a small flash where it struck (an energy hit's about
-- 14 m across, a shield's about 22 m, from a ship's gun), its light lighting the hull well past it.
local SIZE_PER_RADIUS = 0.125
-- A hit's damage that bursts at that size (a ship's gun), and the least and most a hit's burst is of
-- it: a heavier hit bursts larger, as the square root of its damage (a heavy cannon's, a torpedo's).
local SIZE_DAMAGE, SIZE_MIN, SIZE_MAX = 20, 0.6, 3
-- Its fire's size in that half size (`VacuumBlast`), and how much longer than its light it flies on:
-- its sparks cool and scatter after the flash is over.
local FIRE_SIZE, FLIGHT, FLIGHT_MIN_S = 1.3, 4, 0.8

-- What each kind of hit throws off (`VacuumBlast.Kind`), and whether its gas shines in the weapon's
-- own colour.
local KINDS = {
    energy  = { blast = "energy", tinted = true },
    kinetic = { blast = "kinetic" },
    shield  = { blast = "shield", tinted = true },
    ion     = { blast = "ion", tinted = true, arcs = true },
    blast   = { blast = "warhead" },
    rock    = { blast = "rock" },
}

---The arcs an ion bolt leaves on what it strikes (res/shader/fragment/effect/ion_arcs.glsl), over the
---light's own life.
local function drawArcs(effect, dx, dy, dz, halfSize, brightness)
    local progress = (effect.duration - effect.remaining) / math.max(effect.lightS, 0.001)
    if progress >= 1 then return end
    if not arcMesh then
        arcMesh = Primitive.Billboard(-1, -1, 1, 1)
        arcShader = Cache.Shader("billboard/quad_draw", "effect/ion_arcs")
        ArcBlock = arcShader:blockType("DrawBlock")
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(arcShader, Pipelines.Additive))
    local d = pass:alloc(ArcBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = dx, dy, dz
    local user, color = d.drawUser, effect.impactColor
    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], brightness
    user[4], user[5], user[6], user[7] = halfSize, 0, progress, effect.impactSeed
    pass:drawMesh(arcMesh)
end

---Render callback, run by RenderCoreSystem in every scene pass: what the hit throws off
---(`VacuumBlast`), and an ion bolt's arcs.
local spec = {}
local function render(entity, blendMode)
    if blendMode ~= BlendMode.Additive and blendMode ~= BlendMode.Alpha then return end
    local light = entity:get(Rendering.PointLight)
    local effect = entity:get(Rendering.LightEffect)
    local transform = entity:get(Physics.Transform)
    if not light or not effect or not transform or effect.remaining <= 0 then return end

    local pos, eye = transform:getPos(), CameraManager:getEye()
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    local radius = light:getRadius() > 0 and light:getRadius() or ScaleConfig:toGameUnits(40, "starSystem")
    local halfSize = math.max(radius * SIZE_PER_RADIUS * effect.impactScale, distance * MIN_ANGULAR_SIZE)
    -- Dimmer the more of the screen it covers (`ImpactGlare`), and a hit on the camera's own ship dimmer.
    local brightness = effect.impactAlpha * ImpactGlare.burstDim(halfSize, distance)
    local kind = effect.impactKind
    spec.kind, spec.pos = VacuumBlast.Kind[kind.blast], pos
    spec.age, spec.life = effect.duration - effect.remaining, effect.duration
    spec.size, spec.seed, spec.way = halfSize * FIRE_SIZE, effect.impactSeed, effect.impactWay
    spec.brightness, spec.color = brightness, kind.tinted and effect.impactColor or nil
    VacuumBlast.draw(blendMode, spec)
    if kind.arcs and blendMode == BlendMode.Additive then drawArcs(effect, dx, dy, dz, halfSize, brightness) end
end

---A colour's hue, its brightest channel 1. Colours may be Color (r, g, b) or Vec3f (x, y, z).
---@param color Color|Vec3f
---@return number[]
local function hueOf(color)
    local r = color.r ~= nil and color.r or color.x
    local g = color.g ~= nil and color.g or color.y
    local b = color.b ~= nil and color.b or color.z
    local most = math.max(r, g, b, 1e-6)
    return { r / most, g / most, b / most }
end

---Transient impact effect at a hit position: a flash of light and what the hit throws off, away from
---the hull it struck and carried on with it. Colour, size and duration come from the damage source's
---impact definition.
---@param seed integer
---@param config table {position, color, intensity, dim, radius, duration, kind, damage, targetId} (`dim`: the
---share of its light it gives, default 1; `kind`: "energy", "kinetic", "shield", "ion", "blast" or "rock";
---default "energy", and a hit on an asteroid throws off rock whatever struck it; `damage` the hit's, its
---burst's size: a ship's gun's when nil; `targetId` the entity hit: a hit on the ship the camera follows
---bursts a little smaller and brighter and gives far less light, `ImpactGlare`)
---@return Entity
return function(seed, config)
    config = config or {}
    local duration = config.duration or 0.3
    local own = ImpactGlare.isOwn(config.targetId)
    local radius = config.radius or ScaleConfig:toGameUnits(800, "starSystem")
    local intensity = config.intensity or 1.5
    if own then
        radius, intensity = radius * ImpactGlare.OWN_REACH, intensity * ImpactGlare.OWN_LIGHT
    end
    -- What it throws off flies on after its light, unless enough of its target's do
    local life = math.max(duration * FLIGHT, FLIGHT_MIN_S)
    if not ImpactLightBudget.claimBurst(config.targetId, life, Engine:getTime()) then life = duration end
    local entity = Entity.CreateKind(
        "ImpactEffectEntity",
        Core.Seed(seed or 0),
        Physics.Transform(),
        Rendering.PointLight(
            config.color or Vec3f(1, 1, 1),
            radius,
            intensity),
        Rendering.LightEffect(
            life,
            duration,
            "transient"),
        Rendering.Render(render))

    -- The hit's look rides on its lifetime component (an entity is only a handle).
    local effect = entity:get(Rendering.LightEffect)
    effect.lightS = duration
    local target = config.targetId and Entity(config.targetId)
    if target and not Registry:hasEntity(target) then target = nil end
    local kind = config.kind or "energy"
    if target and kind ~= "shield" and target:get(Celestial.Asteroid) then kind = "rock" end
    effect.impactKind = KINDS[kind] or KINDS.energy
    effect.impactColor = hueOf(config.color or Vec3f(1, 1, 1))
    effect.impactSeed = ((seed or 0) * 0.618034) % 1 * 100
    effect.impactAlpha = 1
    local rbc = target and target:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if body and config.position then
        effect.impactWay = HullSide.at(body, config.position)
        local v = body:getVelocity()
        effect.velocity = { x = v.x, y = v.y, z = v.z }
    end
    effect.impactScale = config.damage
        and math.max(SIZE_MIN, math.min(SIZE_MAX, math.sqrt(math.max(config.damage, 0) / SIZE_DAMAGE))) or 1
    if own then
        -- The burst is sized by its light's reach, which is another here: it is `OWN_SIZE` of its own size.
        effect.impactScale = effect.impactScale * ImpactGlare.OWN_SIZE / ImpactGlare.OWN_REACH
        effect.impactAlpha = ImpactGlare.OWN_BURST
    end
    local transform = entity:get(Physics.Transform)
    transform:setPos(config.position or Position())
    local light = entity:get(Rendering.PointLight)
    light:setLimited(true)
    light:setDim(config.dim or 1)
    return entity
end

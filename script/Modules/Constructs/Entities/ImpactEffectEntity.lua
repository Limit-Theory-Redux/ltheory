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

local quadMesh
local quadShaders = {}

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
-- The flash as it strikes: vapour at some 5000 K for a moment, then the glow of its cooling droplets, as
-- impacts on the Moon are seen to flash. Its brightness at first; the seconds its two parts take to fall to
-- 1/e, and the second part's share; how long it is drawn.
local FLASH, FLASH_S, GLOW_S, GLOW_SHARE, FLASH_END_S = 9, 0.06, 0.18, 0.35, 0.6
-- Its half size, in the burst's, and the least on screen, as a share of its distance (some 8 pixels at 1080p): a
-- light this bright is a point of glare from afar. Grown to that, it dims, by the square root of how much.
local FLASH_SIZE, FLASH_MIN_ANGULAR = 1.4, 0.011

-- What each kind of hit throws off (`VacuumBlast.Kind`), whether its gas and its flash shine in the weapon's
-- own colour, and how bright its flash is of a gun's on a hull (on a shield, the shield's light shows it too).
-- `wide`: how many times further it flies than a gun's hit's: a rock's chips keep the speed it came in with.
local KINDS = {
    energy  = { blast = "energy", tinted = true, flash = 1 },
    kinetic = { blast = "kinetic", flash = 1 },
    shield  = { blast = "shield", tinted = true, flash = 0.6 },
    ion     = { blast = "ion", tinted = true, arcs = true, flash = 1 },
    blast   = { blast = "warhead", flash = 1 },
    rock    = { blast = "rock", flash = 0.6 },
    crumble = { blast = "crumble", flash = 0.05, wide = 4.5 },
    shards  = { blast = "shards", flash = 0.12, wide = 4.5 },
}
-- The colour of a flash that isn't the weapon's own: hot metal vapour.
local HOT = { 1, 0.78, 0.5 }

---A camera-facing quad at dx, dy, dz from the eye, its light added, drawn by res/shader/fragment/effect/`name`.
local function drawQuad(name, dx, dy, dz, halfSize, color, brightness, progress, seed)
    quadMesh = quadMesh or Primitive.Billboard(-1, -1, 1, 1)
    local shader = quadShaders[name]
    if not shader then
        shader = Cache.Shader("billboard/quad_draw", "effect/" .. name)
        quadShaders[name] = shader
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    local d = pass:alloc(shader:blockType("DrawBlock"))
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = dx, dy, dz
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], brightness
    user[4], user[5], user[6], user[7] = halfSize, 0, progress, seed
    pass:drawMesh(quadMesh)
end

---The arcs an ion bolt leaves on what it strikes, over the light's own life.
local function drawArcs(effect, dx, dy, dz, halfSize, brightness)
    local progress = (effect.duration - effect.remaining) / math.max(effect.lightS, 0.001)
    if progress >= 1 then return end
    drawQuad("ion_arcs", dx, dy, dz, halfSize, effect.impactColor, brightness, progress, effect.impactSeed)
end

---The flash as it strikes.
local function drawFlash(effect, dx, dy, dz, distance, burstSize, brightness)
    local age, kind = effect.duration - effect.remaining, effect.impactKind
    if age >= FLASH_END_S then return end
    local size = burstSize * FLASH_SIZE
    local shown = math.max(size, distance * FLASH_MIN_ANGULAR)
    local left = (1 - GLOW_SHARE) * math.exp(-age / FLASH_S) + GLOW_SHARE * math.exp(-age / GLOW_S)
    drawQuad("impact_flash", dx, dy, dz, shown, kind.tinted and effect.impactColor or HOT,
        FLASH * kind.flash * left * math.sqrt(size / shown) * brightness, 0, 0)
end

---Render callback, run by RenderCoreSystem in the see-through passes: the flash, what the hit throws off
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
    local burstSize = radius * SIZE_PER_RADIUS * effect.impactScale
    local halfSize = math.max(burstSize, distance * MIN_ANGULAR_SIZE)
    local kind = effect.impactKind
    local size = halfSize * FIRE_SIZE * (kind.wide or 1)
    -- (Its flash is a square: its corners reach further than its half size.)
    local flashReach = 1.5 * math.max(burstSize * FLASH_SIZE, distance * FLASH_MIN_ANGULAR)
    if CameraManager:isBehind(dx, dy, dz, math.max(size * VacuumBlast.FARTHEST, flashReach)) then return end
    -- Dimmer the more of the screen it covers (`ImpactGlare`), and a hit on the camera's own ship dimmer.
    local brightness = effect.impactAlpha * effect:getLeft() * ImpactGlare.burstDim(halfSize, distance)
    spec.kind, spec.pos = VacuumBlast.Kind[kind.blast], pos
    spec.age, spec.life = effect.duration - effect.remaining, effect:getWholeDuration()
    spec.size, spec.seed, spec.way = size, effect.impactSeed, effect.impactWay
    spec.brightness, spec.color = brightness, kind.tinted and effect.impactColor or nil
    VacuumBlast.draw(blendMode, spec)
    if blendMode == BlendMode.Alpha then return end
    if kind.arcs then drawArcs(effect, dx, dy, dz, halfSize, brightness) end
    drawFlash(effect, dx, dy, dz, distance, burstSize, brightness)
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
---@param config table {position, color, intensity, dim, radius, duration, kind, damage, targetId, place} (`dim`: the
---share of its light it gives, default 1; `kind`: "energy", "kinetic", "shield", "ion", "blast", "rock", or
---"crumble" or "shards": a rock or a wreck's piece that runs into a ship, far too slow to flash into vapour;
---default "energy", and a hit on an asteroid throws off rock whatever struck it; `damage` the hit's, its
---burst's size: a ship's gun's when nil; `targetId` the entity hit: a hit on the ship the camera follows
---bursts a little smaller and brighter and gives far less light, `ImpactGlare`; `place`: its light's among its
---target's, `ImpactLightBudget.claim`)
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
    local flies, burst = ImpactLightBudget.claimBurst(config.targetId, life, Engine:getTime(),
        config.damage or SIZE_DAMAGE)
    if not flies then life = duration end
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
        Rendering.Render(render, { BlendMode.Additive, BlendMode.Alpha }))

    -- The hit's look rides on its lifetime component (an entity is only a handle).
    local effect = entity:get(Rendering.LightEffect)
    effect.lightS = duration
    if config.place then config.place.effect = effect end
    if burst then burst.effect = effect end
    local target = config.targetId and Entity(config.targetId)
    if target and not Registry:hasEntity(target) then target = nil end
    local kind = config.kind or "energy"
    if target and KINDS[kind] ~= KINDS.shield and target:get(Celestial.Asteroid) then kind = "rock" end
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

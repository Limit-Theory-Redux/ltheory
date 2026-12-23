local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")

local impactMesh
local impactShader
local DrawBlock

-- The burst's least half size on screen, as a share of its distance (a few pixels at 1080p).
local MIN_ANGULAR_SIZE = 0.004
-- The burst's half size, in its light's reach: a small flash where it struck (an energy hit's about
-- 14 m across, a shield's about 22 m, from a ship's gun), its light lighting the hull well past it.
local SIZE_PER_RADIUS = 0.125
-- A hit's damage that bursts at that size (a ship's gun), and the least and most a hit's burst is of
-- it: a heavier hit bursts larger, as the square root of its damage (a heavy cannon's, a torpedo's).
local SIZE_DAMAGE, SIZE_MIN, SIZE_MAX = 20, 0.6, 3

-- The look of each impact kind (res/shader/fragment/effect/impact_burst.glsl).
local KIND_INDEX = { energy = 0, kinetic = 1, shield = 2, ion = 3, blast = 4 }

---Draw the impact's burst at the effect position (res/shader/fragment/effect/impact_burst.glsl):
---a flash, a shock ring and the kind's sparks, arcs or fireball, played out over the LightEffect's
---lifetime. Colour and size come from the damage source's impact definition.
local function render(entity, blendMode)
    if blendMode ~= BlendMode.Additive then
        return
    end

    local light = entity:get(Rendering.PointLight)
    local effect = entity:get(Rendering.LightEffect)
    if not light or not effect or effect.remaining <= 0 then
        return
    end

    if not impactMesh then
        impactMesh = Primitive.Billboard(-1, -1, 1, 1)
        impactShader = Cache.Shader("billboard/quad_draw", "effect/impact_burst")
        DrawBlock = impactShader:blockType("DrawBlock")
    end

    local transform = entity:get(Physics.Transform)
    local pos = transform and transform:getPos()
    if not pos then
        return
    end

    local eye = CameraManager:getEye()
    local progress = 1 - math.min(1, math.max(0,
        effect.remaining / math.max(effect.duration, 0.001)))

    local color = light:getColor()
    -- Colors may be Color (r/g/b) or Vec3f (x/y/z) depending on the def.
    local cr = color.r ~= nil and color.r or color.x
    local cg = color.g ~= nil and color.g or color.y
    local cb = color.b ~= nil and color.b or color.z
    -- One draw in the additive pass: the pipeline sets the state, the draw
    -- block (group 2) carries the transform and the sprite parameters.
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(impactShader, Pipelines.Additive))
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    m[12], m[13], m[14] = dx, dy, dz
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    local radius = light:getRadius() > 0 and light:getRadius() or ScaleConfig:toGameUnits(40, "starSystem")
    local halfSize = math.max(radius * SIZE_PER_RADIUS * (effect.impactScale or 1), distance * MIN_ANGULAR_SIZE)
    -- Dimmer the more of the screen it covers (`ImpactGlare`), and a hit on the camera's own ship dimmer.
    local alpha = (effect.impactAlpha or 1) * ImpactGlare.burstDim(halfSize, distance)
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = cr, cg, cb, alpha
    user[4] = halfSize
    user[5], user[6], user[7] = effect.impactKind or 0, progress, effect.impactSeed or 0
    pass:drawMesh(impactMesh)
end

---Transient impact effect at a hit position: colored light flash plus a
---billboard sprite whose color/size/duration come from the damage source's
---impact definition.
---@param seed integer
---@param config table {position, color, intensity, dim, radius, duration, kind, damage, targetId} (`dim`: the
---share of its light it gives, default 1; `kind`:
---"energy", "kinetic", "shield", "ion" or "blast"; default "energy"; `damage` the hit's, its burst's
---size: a ship's gun's when nil; `targetId` the entity hit: a hit on the ship the camera follows bursts
---a little smaller and brighter and gives far less light, `ImpactGlare`)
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
    local entity = Entity.CreateKind(
        "ImpactEffectEntity",
        Core.Seed(seed or 0),
        Physics.Transform(),
        Rendering.PointLight(
            config.color or Vec3f(1, 1, 1),
            radius,
            intensity),
        Rendering.LightEffect(
            duration,
            duration,
            "transient"),
        Rendering.Render(render))

    -- The burst's look rides on its lifetime component (an entity is only a handle).
    local effect = entity:get(Rendering.LightEffect)
    effect.impactKind = KIND_INDEX[config.kind or "energy"] or 0
    effect.impactSeed = ((seed or 0) * 0.618034) % 1 * 100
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

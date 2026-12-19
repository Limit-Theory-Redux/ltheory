local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")

local impactMesh
local impactShader
local DrawBlock
local shieldMesh, shieldShader, ShieldBlock

---@type table<Entity, { of: Entity, dir: Vec3f }> the shield an impact struck (weak: goes with the effect)
local shields = setmetatable({}, { __mode = "k" })
---@type table<Entity, { scale: number, alpha: number }> own-ship glare attenuation (weak: goes with the effect)
local glareByEntity = setmetatable({}, { __mode = "k" })

--- The struck shield's ripple: a sphere round the ship, hexagons lit round
--- the hit (effect/shieldhit_draw).
---@param pass RenderPass
---@param shield { of: Entity, dir: Vec3f }
---@param color table
---@param fade number 1 at the hit, 0 gone
---@param eye Position
local function renderShield(pass, shield, color, fade, eye)
    local ship = shield.of
    if not ship:isValid() then return end
    local rbCmp = ship:get(Physics.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return end
    if not shieldMesh then
        shieldMesh = Gen.Primitive.IcoSphere(3, 1.0)
        shieldShader = Cache.Shader("wvp", "effect/shieldhit_draw")
        ShieldBlock = shieldShader:blockType("DrawBlock")
    end
    local pos = body:getPos()
    local r = body:getBoundingRadius() * 1.15
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    local shieldFade = fade * ImpactGlare.bubbleDim(dist / math.max(r, 1e-6))
    pass:setPipeline(Pipelines.get(shieldShader, Pipelines.Additive))
    local d = pass:alloc(ShieldBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = r, r, r, 1
    m[12], m[13], m[14] = dx, dy, dz
    local it = d.mWorldIT
    it[0], it[5], it[10], it[15] = 1 / r, 1 / r, 1 / r, 1
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], shieldFade
    user[4], user[5], user[6], user[7] = shield.dir.x, shield.dir.y, shield.dir.z, 1 - fade
    pass:drawMesh(shieldMesh)
end

---Draw one billboard flash at the effect position. Color/intensity come
---from the damage source's impact definition; alpha fades over the
---LightEffect lifetime so the flash decays smoothly.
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
        impactMesh = Gen.Primitive.Billboard(-1, -1, 1, 1)
        impactShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        DrawBlock = impactShader:blockType("DrawBlock")
    end

    local transform = entity:get(Physics.Transform)
    local pos = transform and transform:getPos()
    if not pos then
        return
    end

    local eye = CameraManager:getEye()
    local fade = math.min(1, math.max(0,
        effect.remaining / math.max(effect.duration, 0.001)))

    local color = light:getColor()
    -- Colors may be Color (r/g/b) or Vec3f (x/y/z) depending on the def.
    local cr = color.r ~= nil and color.r or color.x
    local cg = color.g ~= nil and color.g or color.y
    local cb = color.b ~= nil and color.b or color.z
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    local glare = glareByEntity[entity]
    local halfSize = (light:getRadius() > 0 and light:getRadius() or 0.2) * 4.0 * (glare and glare.scale or 1)
    local alpha = fade * 0.9 * (glare and glare.alpha or 1) * ImpactGlare.burstDim(halfSize, distance)
    -- One draw in the additive pass: the pipeline sets the state, the draw
    -- block (group 2) carries the transform and the sprite parameters.
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(impactShader, Pipelines.Additive))
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = dx, dy, dz
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = cr, cg, cb, alpha -- color, alpha
    user[4] = halfSize
    pass:drawMesh(impactMesh)

    local shield = shields[entity]
    if shield then renderShield(pass, shield, { cr, cg, cb }, fade, eye) end
end

---Transient impact effect at a hit position: colored light flash plus a
---billboard sprite whose color/size/duration come from the damage source's
---impact definition.
---@param seed GameSeed
--- With `shieldOf` (the ship whose shield took the hit) the shield ripples
--- round it too, for at least `SHIELD_SECONDS`.
---@param config table {position, color, intensity, radius, duration, shieldOf?, targetId?}
---@return Entity
return function(seed, config)
    config = config or {}
    local duration = config.duration or 0.3
    if config.shieldOf then duration = math.max(duration, 0.5) end
    local targetId = config.targetId or (config.shieldOf and config.shieldOf.id or nil)
    local own = ImpactGlare.isOwn(targetId)
    local radius = config.radius or 0.08
    local intensity = config.intensity or 1.5
    if own then
        radius = radius * ImpactGlare.OWN_REACH
        intensity = intensity * ImpactGlare.OWN_LIGHT
    end
    local entity = Entity.Create(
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

    if own then
        glareByEntity[entity] = {
            scale = ImpactGlare.OWN_SIZE / ImpactGlare.OWN_REACH,
            alpha = ImpactGlare.OWN_BURST,
        }
    end
    local transform = entity:get(Physics.Transform)
    if transform then transform:setPos(config.position or Position()) end
    local ship = config.shieldOf
    if ship and ship:isValid() and config.position then
        local rbCmp = ship:get(Physics.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then
            local c, h = body:getPos(), config.position
            local dx, dy, dz = h.x - c.x, h.y - c.y, h.z - c.z
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len > 1e-9 then
                shields[entity] = { of = ship, dir = Vec3f(dx / len, dy / len, dz / len) }
            end
        end
    end
    return entity
end

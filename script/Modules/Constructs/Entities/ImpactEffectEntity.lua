local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")
local Primitive = require("Shared.Gen.Primitive")

---@type Mesh|nil
local impactMesh
---@type Shader|nil
local impactShader
---@type ShaderBlockType|nil
local DrawBlock
---@type Mesh|nil
local shieldMesh
---@type Shader|nil
local shieldShader
---@type ShaderBlockType|nil
local ShieldBlock

---@type table<Entity, { of: Entity, dir: Vec3f }> the shield an impact struck (weak: goes with the effect)
local shields = setmetatable({}, { __mode = "k" })
---@type table<Entity, { scale: number, alpha: number }> own-ship glare attenuation (weak: goes with the effect)
local glareByEntity = setmetatable({}, { __mode = "k" })

--- The struck shield's ripple: a sphere round the ship, hexagons lit round
--- the hit (effect/shieldhit_draw).
---@param pass RenderPass
---@param shield { of: Entity, dir: Vec3f }
---@param color Color
---@param fade number 1 at the hit, 0 gone
---@param eye Position
local function renderShield(pass, shield, color, fade, eye)
    local ship = shield.of
    if not ship:isValid() then return end
    local rbCmp = ship:get(Physics.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return end
    if not shieldMesh then
        shieldMesh = Primitive.IcoSphere(3, 1.0)
        shieldShader = Cache.Shader("effect/shieldhit_vert", "effect/shieldhit_draw")
        ShieldBlock = shieldShader:blockType("DrawBlock")
    end
    local pos = body:getPos()
    local rot = body:getRot()
    local rt, up, fwd = rot:getRight(), rot:getUp(), rot:getForward()
    local r = body:getBoundingRadius() * 1.12
    -- Hull-hugging ellipsoid (slightly elongated along ship forward, flattened vertically)
    local rx, ry, rz = r * 1.04, r * 0.84, r * 1.22
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    local shieldFade = fade * ImpactGlare.bubbleDim(dist / math.max(r, 1e-6))
    -- Express hit direction in ship-local space to match objPos
    local hx = shield.dir.x * rt.x + shield.dir.y * rt.y + shield.dir.z * rt.z
    local hy = shield.dir.x * up.x + shield.dir.y * up.y + shield.dir.z * up.z
    local hz = shield.dir.x * fwd.x + shield.dir.y * fwd.y + shield.dir.z * fwd.z
    local hLen = math.sqrt(hx * hx + hy * hy + hz * hz)
    if hLen > 1e-6 then hx, hy, hz = hx / hLen, hy / hLen, hz / hLen else hx, hy, hz = 0, 0, 1 end

    ---@cast shieldShader Shader
    ---@cast ShieldBlock ShaderBlockType
    ---@cast shieldMesh Mesh
    pass:setPipeline(Pipelines.get(shieldShader, Pipelines.Additive))
    ---@type DrawBlockData
    local d = pass:alloc(ShieldBlock)
    local m = d.mWorld
    m[0], m[1], m[2], m[3] = rt.x * rx, rt.y * rx, rt.z * rx, 0
    m[4], m[5], m[6], m[7] = up.x * ry, up.y * ry, up.z * ry, 0
    m[8], m[9], m[10], m[11] = fwd.x * rz, fwd.y * rz, fwd.z * rz, 0
    m[12], m[13], m[14], m[15] = dx, dy, dz, 1
    local it = d.mWorldIT
    local irx, iry, irz = 1 / math.max(rx, 1e-6), 1 / math.max(ry, 1e-6), 1 / math.max(rz, 1e-6)
    it[0], it[1], it[2], it[3] = rt.x * irx, rt.y * irx, rt.z * irx, 0
    it[4], it[5], it[6], it[7] = up.x * iry, up.y * iry, up.z * iry, 0
    it[8], it[9], it[10], it[11] = fwd.x * irz, fwd.y * irz, fwd.z * irz, 0
    it[12], it[13], it[14], it[15] = 0, 0, 0, 1
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color.r, color.g, color.b, shieldFade
    user[4], user[5], user[6], user[7] = hx, hy, hz, 1 - fade
    pass:drawMesh(shieldMesh)
end

---Draw one billboard flash at the effect position. Color/intensity come
---from the damage source's impact definition; alpha fades over the
---LightEffect lifetime so the flash decays smoothly.
---@param entity Entity
---@param blendMode BlendMode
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
    local cr, cg, cb = color.r, color.g, color.b
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    local glare = glareByEntity[entity]
    local halfSize = (light:getRadius() > 0 and light:getRadius() or 0.2) * 4.0 * (glare and glare.scale or 1)
    local alpha = fade * 0.9 * (glare and glare.alpha or 1) * ImpactGlare.burstDim(halfSize, distance)
    -- One draw in the additive pass: the pipeline sets the state, the draw
    -- block (group 2) carries the transform and the sprite parameters.
    local pass = Renderer:currentPass()
    ---@cast impactShader Shader
    ---@cast DrawBlock ShaderBlockType
    ---@cast impactMesh Mesh
    pass:setPipeline(Pipelines.get(impactShader, Pipelines.Additive))
    ---@type DrawBlockData
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = dx, dy, dz
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = cr, cg, cb, alpha -- color, alpha
    user[4] = halfSize
    pass:drawMesh(impactMesh)

    local shield = shields[entity]
    if shield then renderShield(pass, shield, color, fade, eye) end
end

---@class ImpactEffectConfig
---@field position? Position
---@field color? ColorLike
---@field intensity? number
---@field radius? number
---@field duration? number
---@field shieldOf? Entity
---@field targetId? uint64|integer

---Transient impact effect at a hit position: colored light flash plus a
---billboard sprite whose color/size/duration come from the damage source's
---impact definition.
--- With `shieldOf` (the ship whose shield took the hit) the shield ripples
--- round it too, for at least `SHIELD_SECONDS`.
---@param seed GameSeed
---@param config ImpactEffectConfig|nil
---@return Entity
return function(seed, config)
    config = config or {}
    ---@type number
    local duration = config.duration or 0.3
    if config.shieldOf and duration < 0.5 then duration = 0.5 end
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
            Color.from(config.color),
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
    local hitPos = config.position
    if ship and ship:isValid() and hitPos then
        local rbCmp = ship:get(Physics.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then
            local c = body:getPos()
            local dx, dy, dz = hitPos.x - c.x, hitPos.y - c.y, hitPos.z - c.z
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len > 1e-9 then
                shields[entity] = { of = ship, dir = Vec3f(dx / len, dy / len, dz / len) }
            end
        end
    end
    return entity
end

local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local SimClock = require("Shared.Helpers.SimClock")
local GunSize = require("Shared.Helpers.GunSize")

local beamMesh
-- Each beam style's shader and its draw block type (`Enums.Weapon.BeamStyle`).
local beamShaders = {}
local SHADER_BY_STYLE = {
    [Enums.Weapon.BeamStyle.Laser] = "effect/beam_draw",
    [Enums.Weapon.BeamStyle.Particle] = "effect/beam_particle_draw",
    [Enums.Weapon.BeamStyle.Arc] = "effect/beam_arc_draw",
}

---The shader of a beam style, made on first use.
---@param style integer|nil
local function shaderOf(style)
    local entry = beamShaders[style or 0]
    if not entry then
        local shader = Cache.Shader("billboard/beam", SHADER_BY_STYLE[style or 0] or SHADER_BY_STYLE[0])
        entry = { shader = shader, DrawBlock = shader:blockType("DrawBlock") }
        beamShaders[style or 0] = entry
    end
    return entry
end

-- World positions stay in double precision (a Vec3f is kilometres off this far
-- from the origin); only the eye-relative values below are single precision.
---@param entity Entity|nil
---@param into Position Written when the entity has a body
---@return Position|nil
local function getPosition(entity, into)
    if not entity or not entity:isValid() then
        return nil
    end

    local rigidBody = entity:get(Physics.RigidBody)
    if rigidBody and rigidBody:getRigidBody() then
        return rigidBody:getRigidBody():getPos(into)
    end

    local transform = entity:get(Physics.Transform)
    return transform and transform:getPos() or nil
end

-- A beam's least half width on screen, as a share of the distance, along all of it (about a pixel at 1080p).
local MIN_ANGULAR_WIDTH = 0.0005
-- More than that share, and than the pixels it is drawn wide at least on a small screen.
local LEAST_SHARE = 0.02

-- Where the beam being drawn starts and ends.
local startAt, endAt = Position(), Position()

local function render(entity, blendMode)
    if blendMode ~= BlendMode.Additive then
        return
    end

    local beam = entity:get(Constructs.Beam)
    local startPosition = getPosition(beam:getSource(), startAt)
    local endPosition = beam:getTargetPoint() or getPosition(beam:getTarget(), endAt)
    if not startPosition or not endPosition then
        return
    end

    local ax, ay, az = endPosition.x - startPosition.x, endPosition.y - startPosition.y,
        endPosition.z - startPosition.z
    local length = math.sqrt(ax * ax + ay * ay + az * az)
    if length <= 1e-6 then
        return
    end

    if not beamMesh then
        beamMesh = Primitive.Billboard(-1, 0, 1, 1)
    end

    local eye = CameraManager:getEye()
    local visual = beam:getVisual()
    local halfWidth = (visual.beamWidth or 0.0005) * GunSize.beam(beam:getGunScale())
    local sx, sy, sz = startPosition.x - eye.x, startPosition.y - eye.y, startPosition.z - eye.z
    -- Both its ends behind the eye, by more than it is wide there (on screen a pixel or two at least).
    local far = math.sqrt(sx * sx + sy * sy + sz * sz) + length
    local margin = 2 * halfWidth + far * LEAST_SHARE
    if CameraManager:isBehind(sx, sy, sz, margin)
        and CameraManager:isBehind(sx + ax, sy + ay, sz + az, margin) then
        return
    end
    local color = visual.bodyColor
    local entry = shaderOf(visual.style)

    -- One draw in the additive pass: the pipeline sets the state, the draw
    -- block (group 2) carries the transform and the effect parameters.
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(entry.shader, Pipelines.Additive))
    local d = pass:alloc(entry.DrawBlock)
    local m = d.mWorld
    m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    m[12], m[13], m[14] = sx, sy, sz
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color.r, color.g, color.b, 1.0 -- color, alpha
    -- Size, seed (each beam its own), seconds (wrapped: the beams' looks move).
    user[4], user[5] = halfWidth, length
    user[6], user[7] = (tonumber(entity.id) or 0) % 97, SimClock:now() % 1000
    user[8], user[9], user[10], user[11] = ax / length, ay / length, az / length, MIN_ANGULAR_WIDTH
    pass:drawMesh(beamMesh)
end

---@param seed integer
---@param meshes MeshWithMaterial[]|nil
---@param config table What `BeamComponent` takes, and `gunScale`: the scale of the gun it leaves, which its width and
---its light's reach follow (`GunSize`)
---@return Entity
return function(seed, meshes, config)
    config = config or {}
    local effect = config.effect
    assert(effect and effect.kind == Enums.Weapon.Effect.Beam,
        "BeamEntity requires a beam effect definition")
    local visual = config.visual or effect.visual or {}

    local entity = Entity.CreateKind(
        "BeamEntity",
        Core.Seed(seed or 0),
        Physics.Transform(),
        Physics.Mass(),
        Rendering.PointLight(
            visual.lightColor,
            visual.lightRadius and visual.lightRadius * GunSize.glow(config.gunScale),
            visual.lightIntensity),
        Rendering.Render(render, { BlendMode.Additive }),
        Constructs.Beam(
            config.source,
            config.target,
            effect,
            config.damagePerSecond or 0,
            config.duration or 0,
            config.targetPoint,
            config.visual,
            config.targetPointLocal,
            config.aimAngles,
            config.swayPhase,
            config.swayTime,
            config.swayBasis
        )
    )
    entity:get(Constructs.Beam).gunScale = config.gunScale
    entity:get(Rendering.PointLight):setLimited(true)
    return entity
end

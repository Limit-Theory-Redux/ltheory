local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local SimClock = require("Shared.Helpers.SimClock")

---Fires on burning hulls: a few plumes jetting out of breaches in a wreck's hulk, carried with it as
---it drifts and tumbles, flickering, lighting the hull orange, and dying down over their last
---seconds. A hulk lights its fires when it is built and loses them when it is taken down (`WreckSystem`).
---Vents are the same plumes in their other style: atmosphere and sparks escaping from a breach in a
---damaged ship (`HullDamageSystem`), lit faintly.
---@class FireSystem
---@overload fun(self: FireSystem): FireSystem class internal
---@overload fun(): FireSystem class external
local FireSystem = Class("FireSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Seconds a fire takes to die down at its end.
local DIE_DOWN_S = 5
-- Plumes on a hull, and a plume's length in its hull's half breadth (times four).
local PLUMES_MIN, PLUMES_MAX = 1, 3
local LENGTH_MIN, LENGTH_MAX = 0.35, 0.7
local WIDTH_SHARE = 0.35
-- Its light: the hull lit orange round the breach.
local LIGHT_COLOR = Color(1.0, 0.45, 0.15, 1.0)
local LIGHT_INTENSITY = 2.0
-- A plume's styles (the shader's `drawUser[0].w`) and their lights.
FireSystem.Style = { Fire = 0, Vent = 1 }
local STYLE_LIGHT = {
    [0] = { color = LIGHT_COLOR, intensity = LIGHT_INTENSITY },
    [1] = { color = Color(0.7, 0.8, 1.0, 1.0), intensity = 0.5 },
}

local plumeMesh, plumeShader, DrawBlock

---Draws a plume in the alpha pass: an axis billboard along its direction, from the breach out.
local function render(entity, blendMode)
    if blendMode ~= BlendMode.Alpha then return end
    local fire = entity:get(Salvage.Fire)
    local transform = entity:get(Physics.Transform)
    local dir = fire and fire.worldDirection
    if not dir or not transform or fire.strength <= 0 then return end
    if not plumeMesh then
        plumeMesh = Primitive.Billboard(-1, -1, 1, 1)
        plumeShader = Cache.Shader("billboard/axis_draw", "effect/fire_plume_draw")
        DrawBlock = plumeShader:blockType("DrawBlock")
    end
    local pos, eye = transform:getPos(), CameraManager:getEye()
    -- The billboard's centre half its length out of the breach; its z axis the plume's direction.
    local half = fire.halfLength
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(plumeShader, Pipelines.PreMultAlpha))
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    -- Any axes across the plume (the vertex shader turns it to the camera about its length).
    local ax, ay, az = 0, 1, 0
    if math.abs(dir.y) > 0.9 then ax, ay, az = 1, 0, 0 end
    local rx, ry, rz = ay * dir.z - az * dir.y, az * dir.x - ax * dir.z, ax * dir.y - ay * dir.x
    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
    rx, ry, rz = rx / rl, ry / rl, rz / rl
    local ux, uy, uz = dir.y * rz - dir.z * ry, dir.z * rx - dir.x * rz, dir.x * ry - dir.y * rx
    m[0], m[1], m[2], m[3] = rx, ry, rz, 0
    m[4], m[5], m[6], m[7] = ux, uy, uz, 0
    m[8], m[9], m[10], m[11] = dir.x, dir.y, dir.z, 0
    m[12], m[13], m[14], m[15] = pos.x + dir.x * half - eye.x, pos.y + dir.y * half - eye.y, pos.z + dir.z * half - eye.z, 1
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = SimClock:now() % 1000, fire.strength, fire.seed, fire.style
    user[4], user[5] = fire.halfWidth, half
    pass:drawMesh(plumeMesh)
end

function FireSystem:registerVars()
    self.rng = RNG.Create(9133)
    ---@type Entity[]
    self.fires = {}
end

function FireSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Sets a hull burning until `untilTime`: a few plumes out of breaches round it (`count` of them, by
---default one to three; `style` a `FireSystem.Style`, by default fire; `size` scales their length).
---With `sites` the plumes break out there instead, one a site, `length` long (game units): a hull
---whose box is mostly empty space (a station's rings and piers round its spire) burns on its plates.
---@param hull Entity With a rigid body
---@param untilTime number `SimClock` when the fires go out
---@param opts { count: integer|nil, style: integer|nil, size: number|nil, sites: table[]|nil, length: number|nil }|nil
---`sites` as `DyingComponent`'s: {offset, normal} in the body's axes
---@return Entity[] fires The plumes lit
function FireSystem:ignite(hull, untilTime, opts)
    local rbc = hull:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body or untilTime <= SimClock:now() then return {} end
    opts = opts or {}
    local style = opts.style or FireSystem.Style.Fire
    local light = STYLE_LIGHT[style]
    local lit = {}
    local rng = self.rng
    local radius = body.getBoundingRadius and body:getBoundingRadius() or 0.005
    -- Breaches on the hull's own box (a long thin hull has its sides close to its centre line): a
    -- point along its length on one of its faces, the plume leaving about along that face's normal.
    local box = Box3f()
    body:getBoundingBoxLocal(box)
    local cx, cy, cz = (box.lowerx + box.upperx) / 2, (box.lowery + box.uppery) / 2, (box.lowerz + box.upperz) / 2
    local hx, hy, hz = (box.upperx - box.lowerx) / 2, (box.uppery - box.lowery) / 2, (box.upperz - box.lowerz) / 2
    for _, site in ipairs(opts.sites or {}) do
        local spread = rng:getDir3()
        local n = site.normal
        local dx, dy, dz = n.x + spread.x * 0.3, n.y + spread.y * 0.3, n.z + spread.z * 0.3
        local dl = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-6)
        local length = (opts.length or radius * 0.1) * rng:getUniformRange(0.7, 1.2)
        local fire = Entity.Create("Fire",
            Physics.Transform(),
            Rendering.PointLight(light.color, length * 1.5, light.intensity),
            Salvage.Fire({
                anchorId = hull.id,
                offset = Vec3f(site.offset.x, site.offset.y, site.offset.z),
                direction = Vec3f(dx / dl, dy / dl, dz / dl),
                halfWidth = length * WIDTH_SHARE * 0.5,
                halfLength = length * 0.5,
                untilTime = untilTime - rng:getUniformRange(0, 6),
                seed = rng:getUniformRange(0, 100),
                style = style,
            }),
            Rendering.Render(render))
        self.fires[#self.fires + 1] = fire
        lit[#lit + 1] = fire
    end
    if opts.sites then return lit end
    for _ = 1, opts.count or rng:getInt(PLUMES_MIN, PLUMES_MAX) do
        local side = rng:getUniform() < 0.6
        local sign = rng:getUniform() < 0.5 and -1 or 1
        local nx, ny = side and sign or 0, side and 0 or sign
        local z = cz + hz * rng:getUniformRange(-0.75, 0.75)
        local spread = rng:getDir3()
        local dx, dy, dz = nx + spread.x * 0.45, ny + spread.y * 0.45, spread.z * 0.45
        local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
        local length = math.max(hx, hy) * rng:getUniformRange(LENGTH_MIN, LENGTH_MAX) * 4 * (opts.size or 1)
        local fire = Entity.Create("Fire",
            Physics.Transform(),
            Rendering.PointLight(light.color, radius * 0.5, light.intensity),
            Salvage.Fire({
                anchorId = hull.id,
                offset = Vec3f(cx + nx * hx * 0.85, cy + ny * hy * 0.85, z),
                direction = Vec3f(dx / dl, dy / dl, dz / dl),
                halfWidth = length * WIDTH_SHARE * 0.5,
                halfLength = length * 0.5,
                untilTime = untilTime - rng:getUniformRange(0, 6),
                seed = rng:getUniformRange(0, 100),
                style = style,
            }),
            Rendering.Render(render))
        self.fires[#self.fires + 1] = fire
        lit[#lit + 1] = fire
    end
    return lit
end

---Keeps every fire on its hull (as it moves and turns) and lets it die down; a fire whose hull is
---gone, or whose time is up, goes out.
function FireSystem:onPreRender()
    if #self.fires == 0 then return end
    local now = SimClock:now()
    local kept = {}
    for _, entity in ipairs(self.fires) do
        local fire = Registry:hasEntity(entity) and entity:get(Salvage.Fire)
        local hull = fire and Registry:getEntityById(fire.anchorId)
        local rbc = hull and hull:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        if body and now < fire.untilTime then
            local rot, pos = body:getRot(), body:getPos()
            local o = rot:mulV(fire.offset)
            entity:get(Physics.Transform):setPos(Position(pos.x + o.x, pos.y + o.y, pos.z + o.z))
            fire.worldDirection = rot:mulV(fire.direction)
            fire.strength = math.min(1, (fire.untilTime - now) / DIE_DOWN_S)
            local flicker = 0.75 + 0.25 * math.sin(now * 13 + fire.seed) * math.sin(now * 7.3 + fire.seed * 2)
            entity:get(Rendering.PointLight):setIntensity(STYLE_LIGHT[fire.style].intensity * fire.strength * flicker)
            kept[#kept + 1] = entity
        elseif Registry:hasEntity(entity) then
            Registry:destroyEntity(entity)
        end
    end
    self.fires = kept
end

---Puts every fire out (a new scene).
function FireSystem:clear()
    for _, entity in ipairs(self.fires) do
        if Registry:hasEntity(entity) then Registry:destroyEntity(entity) end
    end
    self.fires = {}
end

return FireSystem()

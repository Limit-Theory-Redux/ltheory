local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local InstanceList = require("Render.InstanceList")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local SimClock = require("Shared.Helpers.SimClock")

---Fires on burning hulls: a few jets of burning gas and soot blown out of breaches in a wreck's hulk
---(straight out, as nothing rises in empty space), carried with it as it drifts and tumbles, flickering,
---lighting the hull orange, and dying down over their last seconds. A hulk lights its fires when it is built and
---loses them when it is taken down (`WreckSystem`). Vents are the same jets in their other style: air and sparks
---escaping from a breach in a damaged ship (`HullDamageSystem`), freezing into a mist the star lights.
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
-- A jet's width at its tip and at the breach, in its length: with no air round it the gas opens wide.
local WIDTH_SHARE, BREACH_SHARE = 0.75, 0.12
-- Its light: the hull lit orange round the breach.
local LIGHT_COLOR = Color(1.0, 0.45, 0.15, 1.0)
local LIGHT_INTENSITY = 2.0
-- A plume's styles (the shader's numbers) and their lights.
FireSystem.Style = { Fire = 0, Vent = 1 }
local STYLE_LIGHT = {
    [0] = { color = LIGHT_COLOR, intensity = LIGHT_INTENSITY },
    [1] = { color = Color(0.7, 0.8, 1.0, 1.0), intensity = 0.5 },
}

-- Samples along a pixel's ray through a plume: a far one's fewest, one filling the view's most.
local MIN_SAMPLES, MAX_SAMPLES = 4, 10

local quadMesh, plumeShader
local plumeList = InstanceList()

---Draws every plume in the alpha pass, in one instanced draw (none in the first moments of a run, while the
---noise volume they are shaped by is being baked).
---@param fires Entity[]
---@param blendMode BlendMode
local function render(fires, blendMode)
    if blendMode ~= BlendMode.Alpha or #fires == 0 then return end
    local noise = require("Modules.Rendering.Systems.RenderCoreSystem"):fogNoise()
    if not noise then return end
    if not quadMesh then
        quadMesh = Primitive.Billboard(-1, -1, 1, 1)
        plumeShader = Cache.Shader("billboard/plume", "effect/fire_plume_draw")
    end
    local eye = CameraManager:getEye()
    plumeList:reset()
    for _, entity in ipairs(fires) do
        local fire = Registry:hasEntity(entity) and entity:get(Salvage.Fire)
        local dir = fire and fire.worldDirection
        if dir and fire.strength > 0 then
            local pos = entity:get(Physics.Transform):getPos()
            local x, y, z = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
            local span = 2 * fire.halfLength / math.max(math.sqrt(x * x + y * y + z * z), 1e-9)
            -- vertex/billboard/plume: the breach and style, the way out and length, the look.
            local m = plumeList:add()
            m[0], m[1], m[2], m[3] = x, y, z, fire.style
            m[4], m[5], m[6], m[7] = dir.x, dir.y, dir.z, 2 * fire.halfLength
            m[8], m[9], m[10] = fire.halfWidth, fire.seed, fire.strength
            m[11] = math.min(MAX_SAMPLES, math.ceil(MIN_SAMPLES + span * 12))
            m[12] = BREACH_SHARE / WIDTH_SHARE
        end
    end
    if plumeList.count == 0 then return end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(plumeShader, Pipelines.PreMultAlpha))
    pass:setInputs(noise:view(), Samplers.LinearMipRepeat)
    plumeList:draw(pass, quadMesh)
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
            }))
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
            }))
        self.fires[#self.fires + 1] = fire
        lit[#lit + 1] = fire
    end
    return lit
end

---@private
function FireSystem:makeDrawer()
    self.drawer = Entity.Create("Fires",
        Rendering.Render(function(_, blendMode) render(self.fires, blendMode) end, { BlendMode.Alpha }))
end

---Keeps every fire on its hull (as it moves and turns) and lets it die down; a fire whose hull is
---gone, or whose time is up, goes out.
function FireSystem:onPreRender()
    if #self.fires == 0 then return end
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        self:makeDrawer()
    end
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
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

return FireSystem()

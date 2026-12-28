local Registry       = require("Core.ECS.Registry")
local Entity         = require("Core.ECS.Entity")
local Physics        = require("Modules.Physics.Components")
local Rendering      = require("Modules.Rendering.Components")
local Nav            = require("Modules.Navigation.Components")
local Pipelines      = require("Render.Pipelines")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local ScaleConfig    = require("Config.Gen.UniverseScaleConfig")
local BoltShape      = require("Modules.Weather.Managers.BoltShape")

---The lightning of the ion storms (`WeatherSystem`), drawn: channels of ribbons (`BoltShape`), each
---lighting what is round it.
---
---- `strike`: a discharge through a storm, as long as the storm is wide, along the way its gas is drawn
---  out (its currents run there). It lights the gas round its own channel (`lightOf`, for the space fog)
---  and the ships near it, not the storm.
---- `spark`: a discharge a few kilometres long near the eye, inside a storm. A hull standing in a strong
---  field draws one at its tips, where the field is strongest, so a spark near a ship or a station goes to
---  its nose, a wing's end or a mast, or to its shield, over which it spreads. It does no damage.
---
---A discharge grows out from its root in the first moments, then flashes twice and fades
---(`Config.game.weather.flashS`).
---@class StormLightningSystem
---@overload fun(self: StormLightningSystem): StormLightningSystem class internal
---@overload fun(): StormLightningSystem class external
local StormLightningSystem = Class("StormLightningSystem", function(self)
    ---@type StormSpark[]
    self.sparks = {}
    self.round = 0 -- counts `clear`
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

---@class StormDischarge
---@field mesh Mesh
---@field path number[] its channel's 6 points, x y z after each other, in the storm's unit and axes
---@field light number[] how bright it is at each

---@class StormSpark
---@field mesh Mesh in kilometres from where it ends
---@field body RigidBody|nil the hull it goes to: it moves along with it
---@field entity Entity|nil
---@field offset Vec3f its end from the hull's origin, in the hull's axes
---@field x number where it ends (world), without a hull
---@field y number
---@field z number
---@field palette table the storm's
---@field age number simulated seconds
---@field dim number
---@field light Entity

local KM = ScaleConfig:toGameUnits(1000, "starSystem")
-- A strike's channel, in the storm's unit: its width, its nodes' distance, how many each way.
local WIDTH, STEP, OUT, BACK = 0.0026, 0.055, 12, 9
-- How far a strike lights the gas, in the storm's unit, and how brightly.
local REACH, GAS_LIGHT = 0.24, 0.45
-- The share of its brightness a strike keeps with the eye inside its storm: it covers more of the view.
local INSIDE = 0.45
-- The share of a flash the channel takes to grow out.
local GROW = 0.12
-- Sparks at once; how far from the eye one is looked for (kilometres) and how long one is.
local MAX_SPARKS = 3
local LOOK_KM, SPARK_KM = 9, { 0.8, 2.4 }
-- A spark's channel: its width as a share of its distance from the eye, within bounds (kilometres), and the
-- steps it takes to its end; how far it lights a hull, and how brightly.
local SPARK_ANGLE, SPARK_THIN, SPARK_WIDE, SPARK_STEPS = 0.0018, 0.0001, 0.0022, 12
local SPARK_REACH_KM, SPARK_LIGHT = 0.6, 2.5
-- ... and what is left of it on the hull the camera follows.
local OWN = 0.35
-- Channels creeping over a shield from where a spark strikes it.
local CREEPS = 9

local shader, DrawBlock

---Grows a strike through a storm.
---@param shape StormShape
---@param seed integer
---@return StormDischarge
local function growStrike(shape, seed)
    local bolt = BoltShape.new(seed)
    local rng = bolt.rng
    -- From near the middle, both ways along the gas
    local r, a = shape.form == "rope" and 0.12 or 0.3, rng:getUniform() * 2 * math.pi
    local x, y, z = r * math.cos(a), r * math.sin(a), (rng:getUniform() - 0.5) * 0.2
    local function along(px, py, pz) return shape:along(px, py, pz) end
    local dx, dy, dz = along(x, y, z)
    local function channel(sign, steps)
        return bolt:grow(x, y, z, sign * dx, sign * dy, sign * dz,
            { width = WIDTH, step = STEP, steps = steps, light = 1, follow = 0.55 }, along)
    end
    local out, back = channel(1, OUT), channel(-1, BACK)
    -- Its channel from one end to the other, by six of its nodes
    local nodes = {}
    local function node(from, i)
        nodes[#nodes + 1] = { from[i * 3 - 2], from[i * 3 - 1], from[i * 3], 1 - 0.6 * i / (#from / 3) }
    end
    for i = #back / 3, 2, -1 do node(back, i) end
    for i = 1, #out / 3 do node(out, i) end
    local path, light = {}, {}
    for i = 0, 5 do
        local n = nodes[1 + math.floor(i / 5 * (#nodes - 1) + 0.5)]
        path[#path + 1], path[#path + 2], path[#path + 3] = n[1], n[2], n[3]
        light[#light + 1] = n[4]
    end
    return { mesh = bolt:mesh(), path = path, light = light }
end

---Plans a storm's next strike, over the coming frames.
---@param s table the storm's record (`WeatherSystem.storms`)
function StormLightningSystem:plan(s)
    s.strikes = (s.strikes or 0) + 1
    local shape, seed = s.shape, s.storm.seed * 131 + s.strikes
    s.planned = FrameScheduler:spawn("Storm strike", function() return growStrike(shape, seed) end)
end

---The strike planned for a storm goes off.
---@param s table
---@return number x, number y, number z where its middle lies, from the storm's (world axes)
function StormLightningSystem:strike(s)
    local planned = s.planned
    s.discharge = planned and planned:getResult() or growStrike(s.shape, s.storm.seed * 131 + (s.strikes or 0))
    self:plan(s)
    local p, unit = s.discharge.path, s.storm.radius * s.shape.UNIT
    local x, y, z = s.shape:axes(s.storm.age)
    local px, py, pz = (p[7] + p[10]) / 2 * unit, (p[8] + p[11]) / 2 * unit, (p[9] + p[12]) / 2 * unit
    return x.x * px + y.x * py + z.x * pz, x.y * px + y.y * py + z.y * pz, x.z * px + y.z * py + z.z * pz
end

---How a storm's last strike lights the gas now, for the space fog; nil when it is over.
---@param s table
---@param flash number 0..1
---@param inside boolean the eye is inside the storm
---@return StormStrikeLight|nil
function StormLightningSystem:lightOf(s, flash, inside)
    local d = s.discharge
    if not d or flash <= 0 then return nil end
    local light, k = {}, GAS_LIGHT * flash * (inside and INSIDE or 1)
    for i = 1, 6 do light[i] = d.light[i] * k end
    return { path = d.path, light = light, reach = REACH }
end

-- Sparks near the eye ------------------------------------------------------------------------------

---@return Physics|nil
local function physicsWorld()
    for _, navWorld in Registry:view(Nav.NavWorld) do return navWorld:getPhysics() end
    return nil
end

---Where a spark from `from` meets a hull: at the end of it that reaches out most toward the spark.
---@param body RigidBody
---@param from Position
---@param rng RNG
---@return Position
local function tipOf(body, from, rng)
    local box = Box3f()
    body:getBoundingBoxLocal(box)
    local rot, pos = body:getRot(), body:getPos()
    local mx, my, mz = (box.lowerx + box.upperx) / 2, (box.lowery + box.uppery) / 2, (box.lowerz + box.upperz) / 2
    local tips = {
        Vec3f(mx, my, box.lowerz), Vec3f(mx, my, box.upperz), Vec3f(box.lowerx, my, mz), Vec3f(box.upperx, my, mz),
        Vec3f(mx, box.lowery, mz), Vec3f(mx, box.uppery, mz),
    }
    local to = Vec3f(from.x - pos.x, from.y - pos.y, from.z - pos.z):normalize()
    local best, most = nil, -math.huge
    local size = math.max(box.upperx - box.lowerx, box.uppery - box.lowery, box.upperz - box.lowerz, 1e-9)
    for _, tip in ipairs(tips) do
        local t = rot:mulV(tip)
        local out = t:dot(to) / size + 0.25 * rng:getUniform()
        if out > most then best, most = t, out end
    end
    local world = physicsWorld()
    local function at(k) return Position(pos.x + best.x * k, pos.y + best.y * k, pos.z + best.z * k) end
    if world then
        -- The hull itself: the box's end may stand clear of it
        local RaycastHelper = require("Shared.Helpers.RaycastHelper")
        for _, k in ipairs({ 0.9, 0.5, 0 }) do
            local hit = RaycastHelper:castSegment(world, from, at(k))
            if hit and hit.body == body then return hit.position end
        end
    end
    return at(0.9)
end

---Ways over a shield from the point a spark strikes, for channels to creep along.
---@param bolt BoltShape
---@param entity Entity
---@param at Position
---@return number[][] ways points in kilometres from there
local function waysOver(bolt, entity, at)
    local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
    local _, middle = ShieldSystem:bubbleReach(entity, Vec3f(0, 1, 0))
    if not middle then return {} end
    local rng, ways = bolt.rng, {}
    local d0 = Vec3f(at.x - middle.x, at.y - middle.y, at.z - middle.z):normalize()
    for i = 1, CREEPS do
        local d, points = d0, { 0, 0, 0 }
        -- A way over the shell from there, wandering
        local gx, gy, gz = bolt:_across(d0.x, d0.y, d0.z)
        for _ = 1, 5 + rng:getInt(0, 4) do
            gx, gy, gz = gx + 0.9 * bolt:_off(), gy + 0.9 * bolt:_off(), gz + 0.9 * bolt:_off()
            d = Vec3f(d.x + 0.2 * gx, d.y + 0.2 * gy, d.z + 0.2 * gz):normalize()
            local reach = (ShieldSystem:bubbleReach(entity, d) or 0) * 1.01
            points[#points + 1] = (middle.x + d.x * reach - at.x) / KM
            points[#points + 1] = (middle.y + d.y * reach - at.y) / KM
            points[#points + 1] = (middle.z + d.z * reach - at.z) / KM
        end
        ways[i] = points
    end
    return ways
end

---A spark near the eye: to a ship or a station when one is near enough, else through open gas. It
---goes off once its channel has grown, a few frames later.
---@param s table the storm's record
---@param eye Position
---@param rng RNG
function StormLightningSystem:spark(s, eye, rng)
    if #self.sparks >= MAX_SPARKS or (self.growing and not self.growing:isDone()) then return end
    local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
    local near = ContactIndex:within(eye, LOOK_KM * KM, function(row)
        return row.source == "body" and row.radius > 0 and not row.destroyed and row.entity:isValid()
    end, 6)
    local target = near[1] and near[rng:getInt(1, #near)]
    local bolt = BoltShape.new(rng:get31())
    local u, a = rng:getUniformRange(-1, 1), rng:getUniform() * 2 * math.pi
    local w = math.sqrt(1 - u * u)
    local length = rng:getUniformRange(SPARK_KM[1], SPARK_KM[2]) * KM
    local spark = { palette = s.shape.palette, age = 0, dim = 1 }
    local from, at
    local ways, shielded = {}, false
    local body = target and target.entity:get(Physics.RigidBody):getRigidBody()
    if body then
        local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
        local ImpactGlare = require("Shared.Helpers.ImpactGlare")
        local p, off = body:getPos(), target.radius + length
        from = Position(p.x + w * math.cos(a) * off, p.y + u * off, p.z + w * math.sin(a) * off)
        at = tipOf(body, from, rng)
        local shell = ShieldSystem:surface(target.id, from, at, from)
        if shell then
            at, shielded = shell, true
            ways = waysOver(bolt, target.entity, at)
        end
        local rot = body:getRot()
        local d = Vec3f(at.x - p.x, at.y - p.y, at.z - p.z)
        spark.entity = target.entity
        spark.offset = Vec3f(d:dot(rot:getRight()), d:dot(rot:getUp()), -d:dot(rot:getForward()))
        spark.right, spark.up, spark.back = rot:getRight(), rot:getUp(), -rot:getForward()
        if ImpactGlare.isOwn(target.id) then spark.dim = OWN end
    else
        local off = (0.3 + 0.5 * rng:getUniform()) * LOOK_KM * KM
        at = Position(eye.x + w * math.cos(a) * off, eye.y + u * off, eye.z + w * math.sin(a) * off)
        local v, b = rng:getUniformRange(-1, 1), rng:getUniform() * 2 * math.pi
        local q = math.sqrt(1 - v * v) * length
        from = Position(at.x + q * math.cos(b), at.y + v * length, at.z + q * math.sin(b))
    end
    spark.x, spark.y, spark.z = at.x, at.y, at.z
    local width = Math.Clamp(at:distance(eye) / KM * SPARK_ANGLE, SPARK_THIN, SPARK_WIDE)
    local round = self.round
    self.growing = FrameScheduler:spawn("Storm spark", function()
        bolt:reach((from.x - at.x) / KM, (from.y - at.y) / KM, (from.z - at.z) / KM, 0, 0, 0,
            width, SPARK_STEPS)
        for _, way in ipairs(ways) do bolt:creep(way, width * 0.5, 0.8) end
        spark.mesh = bolt:mesh()
        -- Cleared while it grew: its place is another scene's
        if self.round ~= round then return end
        self:_setOff(spark, from, shielded)
    end)
end

---A grown spark goes off: its light, and its hit on the shield it strikes.
---@param spark StormSpark
---@param from Position where it comes from
---@param shielded boolean
function StormLightningSystem:_setOff(spark, from, shielded)
    local at = Position(spark.x, spark.y, spark.z)
    if spark.entity then
        if not spark.entity:isValid() then return end
        local body = spark.entity:get(Physics.RigidBody):getRigidBody()
        if not body then return end
        local p, w = body:getPos(), body:getRot():mulV(spark.offset)
        at = Position(p.x + w.x, p.y + w.y, p.z + w.z)
        -- A shield that fell while the channel grew takes no hit: it would show as the one that broke it
        local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
        if shielded and ShieldSystem:guards(spark.entity.id) then ShieldSystem:hit(spark.entity.id, at) end
    end
    -- The light a little way off along the channel, so it falls over the hull rather than on one point
    local c = spark.palette.bolt
    local l = math.sqrt((from.x - at.x) ^ 2 + (from.y - at.y) ^ 2 + (from.z - at.z) ^ 2)
    local back = math.min(0.08 * KM, l * 0.2)
    spark.light = Entity.Create("StormSparkLight", Physics.Transform(),
        Rendering.PointLight(Color(c[1], c[2], c[3], 1), SPARK_REACH_KM * KM, SPARK_LIGHT))
    -- So near a hull a point's light has no bound
    spark.light:get(Rendering.PointLight):setLimited(true)
    spark.light:get(Rendering.PointLight):setDim(0)
    local d = Vec3f((from.x - at.x) / l * back, (from.y - at.y) / l * back, (from.z - at.z) / l * back)
    spark.light:get(Physics.Transform):setPos(Position(at.x + d.x, at.y + d.y, at.z + d.z))
    if spark.entity then
        -- In the hull's axes, as `offset`, so it goes along with the hull
        local rot, o = spark.entity:get(Physics.RigidBody):getRigidBody():getRot(), spark.offset
        spark.lightOffset = Vec3f(o.x + d:dot(rot:getRight()), o.y + d:dot(rot:getUp()), o.z - d:dot(rot:getForward()))
    end
    self.sparks[#self.sparks + 1] = spark
end

---Moves the sparks on: their flashes, and along with the hulls they went to.
---@param dt number simulated seconds
---@param flashAt fun(age: number): number
function StormLightningSystem:advance(dt, flashAt)
    for i = #self.sparks, 1, -1 do
        local spark = self.sparks[i]
        spark.age = spark.age + dt
        spark.flash = flashAt(spark.age)
        local gone = spark.age >= Config.game.weather.flashS or (spark.entity and not spark.entity:isValid())
        if gone or not Registry:hasEntity(spark.light) then
            if Registry:hasEntity(spark.light) then Registry:destroyEntity(spark.light) end
            table.remove(self.sparks, i)
        else
            spark.light:get(Rendering.PointLight):setDim(spark.flash * spark.dim)
            local body = spark.entity and spark.entity:get(Physics.RigidBody):getRigidBody()
            if body then
                local p, w = body:getPos(), body:getRot():mulV(spark.lightOffset)
                spark.light:get(Physics.Transform):setPos(Position(p.x + w.x, p.y + w.y, p.z + w.z))
            end
        end
    end
end

---Ends every spark at once, one still growing too, and takes down what draws them (made again with the next frame).
function StormLightningSystem:clear()
    self.round, self.growing = self.round + 1, nil
    for i = #self.sparks, 1, -1 do
        local light = self.sparks[i].light
        if Registry:hasEntity(light) then Registry:destroyEntity(light) end
        self.sparks[i] = nil
    end
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

-- Drawing ------------------------------------------------------------------------------------------

---@param pass RenderPass
---@param mesh Mesh
---@param palette table
---@param brightness number
---@param age number simulated seconds since it began
---@return ffi.cdata* m the draw's world matrix, to be set
local function draw(pass, mesh, palette, brightness, age)
    local d = pass:alloc(DrawBlock)
    local u, bolt, lit = d.drawUser, palette.bolt, palette.lit
    u[0], u[1], u[2], u[3] = bolt[1], bolt[2], bolt[3], brightness
    u[4], u[5], u[6] = lit[1], lit[2], lit[3]
    u[7] = 0.15 + age / (Config.game.weather.flashS * GROW)
    d.mWorld[15] = 1
    return d.mWorld
end

---@param m ffi.cdata* column major
local function setColumn(m, i, v, k) m[i], m[i + 1], m[i + 2], m[i + 3] = v.x * k, v.y * k, v.z * k, 0 end

local function render(self, blendMode)
    if blendMode ~= BlendMode.Additive then return end
    local WeatherSystem = require("Modules.Weather.Systems.WeatherSystem")
    if not WeatherSystem.enabled then return end
    local pass, eye
    local function begin()
        if pass then return end
        shader = shader or Cache.Shader("storm_bolt", "effect/storm_bolt")
        DrawBlock = DrawBlock or shader:blockType("DrawBlock")
        eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
        pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    end
    for _, s in ipairs(WeatherSystem:getStorms()) do
        local flash = s.discharge and WeatherSystem:flashOf(s.storm) or 0
        if flash > 0 then
            begin()
            local dx, dy, dz = s.x - eye.x, s.y - eye.y, s.z - eye.z
            local inside = dx * dx + dy * dy + dz * dz < s.storm.radius ^ 2
            local m = draw(pass, s.discharge.mesh, s.shape.palette, math.sqrt(flash) * (inside and INSIDE or 1),
                s.storm.strike.age)
            local x, y, z = s.shape:axes(s.storm.age)
            local unit = s.storm.radius * s.shape.UNIT
            setColumn(m, 0, x, unit)
            setColumn(m, 4, y, unit)
            setColumn(m, 8, z, unit)
            m[12], m[13], m[14] = dx, dy, dz
            pass:drawMesh(s.discharge.mesh)
        end
    end
    for _, spark in ipairs(self.sparks) do
        local flash = spark.flash or 0
        if flash > 0 then
            begin()
            local m = draw(pass, spark.mesh, spark.palette, math.sqrt(flash) * spark.dim ^ 0.5, spark.age)
            local x, y, z = spark.x, spark.y, spark.z
            local rbc = spark.entity and spark.entity:get(Physics.RigidBody)
            local body = rbc and rbc:getRigidBody()
            m[0], m[5], m[10] = KM, KM, KM
            if body then
                -- Its end stays on the hull, which has moved and turned since
                local rot, p, o = body:getRot(), body:getPos(), spark.offset
                local w = rot:mulV(o)
                x, y, z = p.x + w.x, p.y + w.y, p.z + w.z
                local r, u, b = rot:getRight(), rot:getUp(), -rot:getForward()
                local r0, u0, b0 = spark.right, spark.up, spark.back
                for col, axis in ipairs({ "x", "y", "z" }) do
                    local i = (col - 1) * 4
                    m[i] = (r.x * r0[axis] + u.x * u0[axis] + b.x * b0[axis]) * KM
                    m[i + 1] = (r.y * r0[axis] + u.y * u0[axis] + b.y * b0[axis]) * KM
                    m[i + 2] = (r.z * r0[axis] + u.z * u0[axis] + b.z * b0[axis]) * KM
                end
            end
            m[12], m[13], m[14] = x - eye.x, y - eye.y, z - eye.z
            pass:drawMesh(spark.mesh)
        end
    end
end

---Keeps the render entity that draws them.
function StormLightningSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.drawer = Entity.Create("StormLightning",
        Rendering.Render(function(_, blendMode) render(self, blendMode) end, { BlendMode.Additive }))
end

return StormLightningSystem()

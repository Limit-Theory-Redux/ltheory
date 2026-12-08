local Registry = require("Core.ECS.Registry")
local Pipelines = require("Render.Pipelines")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local SkyboxEntity = require("Modules.CelestialObjects.Entities.SkyboxEntity")
local JumpEvents = require("Shared.Helpers.JumpEvents")

-- The lane: the 3D scene the player's ship crosses to another star system in (ai/inter-system-travel.md,
-- 3.6). The ship stays a real object, seen from its chase camera, its travel drive on (so its sheath, its
-- gas and the speed effects run), flying at a wormhole's throat drawn as the scene's sky
-- (fragment/effect/wormhole_lane.glsl) in the direction its nose points. The scene renderer draws only the
-- lane's entities (`RenderCoreSystem:setOnly`) while the next system is built behind it, unseen; the
-- systems that draw the ship's travel (`runsInLane`) run while the rest of the scene waits.
--
-- `begin` starts it (the throat tears open), `depart` engages the drive once the old system is gone,
-- `update` moves it on each frame: a cruise at a steady distance from the throat for as long as the
-- next system takes to build, then (`startApproach`) a fixed approach, then the plunge (`update`'s
-- `leave`); `finish` ends it as the ship comes out in the new system. How it looks never waits on the
-- build: it only decides when the approach starts.

---@class LaneScene
---@overload fun(self: LaneScene): LaneScene class internal
---@overload fun(): LaneScene class external
local LaneScene = Class("LaneScene", function(self) end)

-- The drive's multiplier while the ship is in the lane, and at the plunge.
local LANE_MULT, PLUNGE_MULT = 2000, 20000
-- How bright the lane's sky is drawn against the scene's exposure.
local LANE_GAIN = tonumber(os.getenv('LTHEORY_LANE_GAIN')) or 1
-- How near the throat looks while the ship cruises, how much that breathes, and how long the
-- approach takes once the next system is ready.
local CRUISE_NEAR, CRUISE_BREATH = 0.3, 0.05
LaneScene.APPROACH_SECONDS = 2.5
-- The ship's speed the drive's effects see in the lane, game units a second.
local LANE_SPEED = 2000
-- The renderer's settings the lane turns off while it runs.
local LANE_OFF = { "godRays", "starShadows" }
-- The gas the ship flies through in the lane (the space fog's clouds, `RenderCoreSystem:setNebulaBlobs`):
-- how many blobs, how far ahead and behind they run and how far out from the lane (ship radii), their
-- size, and how dense.
local GAS = { count = 12, ahead = 160, behind = 30, out = { 4, 20 }, size = { 6, 14 }, density = { 0.25, 0.7 } }
-- The space haze in the lane (`RenderCoreSystem.spaceHazeOverride`): thin, there is no system's dust
-- round it; the gas's glow scales with it.
local LANE_HAZE = tonumber(os.getenv('LTHEORY_LANE_HAZE')) or 0.4
-- The light the gas glows in (the scene's star light): the throat's, kept moderate.
local GAS_LIGHT = { 0.9, 1.0, 1.3 }
-- The gas's colours: the travel drive's (include/travel_palette), deep and hot.
local GAS_COLORS = {
    { Vec3f(0.06, 0.12, 0.55), Vec3f(0.25, 0.55, 1.6) },
    { Vec3f(0.30, 0.06, 0.50), Vec3f(1.1, 0.35, 1.6) },
    { Vec3f(0.04, 0.30, 0.40), Vec3f(0.2, 1.2, 1.4) },
}
-- The destination's star when nothing better is known.
local DEFAULT_STAR = { 1.0, 0.86, 0.7, 2.2 }

local function renderSky(lane)
    return function(_, blendMode)
        if blendMode ~= BlendMode.Disabled then return end
        local shader = Cache.Shader("farplane", "effect/wormhole_lane")
        lane.Block = lane.Block or shader:blockType("DrawBlock")
        if not lane.drawnOnce then
            lane.drawnOnce = true
            Log.Info("Lane: the sky draws")
        end
        local pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shader, Pipelines.OpaqueBackdrop))
        -- The lane's values in the draw block's free slots (fragment/effect/wormhole_lane.glsl).
        -- (`vec4 drawUser[7]` is 28 floats in the block's FFI struct: slot i, lane k at i * 4 + k.)
        local u = pass:alloc(lane.Block).drawUser
        local s = lane.star
        local values = {
            lane.time, lane.progress, lane.entry, lane.leave,
            lane.axis.x, lane.axis.y, lane.axis.z, 0,
            lane.up.x, lane.up.y, lane.up.z, 0,
            lane.skyFrom, lane.skyTo, LANE_GAIN, 0,
            s[1], s[2], s[3], s[4],
        }
        for i = 1, #values do u[i - 1] = values[i] end
        Imm.Box3(Box3f(-1, -1, -1, 1, 1, 1))
    end
end

---Starts the lane round `ship`: the throat ahead of its nose, its drive on, everything else unseen.
---@param ship Entity
---@param job table The jump (`skyFrom`, `skyTo`, `star`)
---@param keep table<integer, boolean> The entities the renderer still draws besides the lane's own
function LaneScene:begin(ship, job, keep)
    self.ship, self.job = ship, job
    self.time, self.progress, self.entry, self.leave = 0, 0, 0, 0
    self.skyFrom, self.skyTo = job.skyFrom or 0, job.skyTo or 1
    self.star = job.star or DEFAULT_STAR
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    local rot = rb:getRot()
    local forward, up = rot:getForward(), rot:getUp()
    self.axis, self.up = forward, up
    self.radius = rb:getBoundingRadius()
    self:makeGas(job.skyFrom or 0)
    self.sky = SkyboxEntity(self.skyTo, renderSky(self))
    self.only = {}
    for id in pairs(keep) do self.only[id] = true end
    self.only[self.sky.id] = true
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    RenderCoreSystem:setOnly(self.only)
    RenderCoreSystem.spaceHazeOverride = LANE_HAZE
    -- No light shafts or star shadows in the lane: there is no system round it (and the
    -- frames it saves go to building the next one).
    self.settings = {}
    for _, name in ipairs(LANE_OFF) do
        self.settings[name] = RenderCoreSystem.settings[name]
        RenderCoreSystem.settings[name] = false
    end
    -- The drive on: the ship's sheath, gas and the speed effects run on it.
    local drive = ship:get(Constructs.TravelDrive)
    if drive then
        drive:setState("active")
        drive:setCurrentMult(LANE_MULT)
    end
    self.approachAt = nil
    self:light()
    GameState.lane = self
    Log.Info("Lane: the ship enters the lane")
end

---Sets what the renderer draws besides the lane's own sky (after the old system went).
---@param keep table<integer, boolean>
function LaneScene:setDrawn(keep)
    local only = {}
    for id in pairs(keep) do only[id] = true end
    if self.sky then only[self.sky.id] = true end
    self.only = only
    require("Modules.Rendering.Systems.RenderCoreSystem"):setOnly(only)
end

---The ship jumps into the lane: the drive engages (its sheath, its gas and the jump's moments start).
---Called once the old system is gone, whose teardown clears the effects.
function LaneScene:depart()
    local ship = self.ship
    if not ship or not Registry:hasEntity(ship) then return end
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    JumpEvents:report("depart", ship, rb:getPos(), self.axis, false)
end

---The next system is ready (and the crossing has lasted long enough): the cruise ends, the ship
---closes in on the throat over `APPROACH_SECONDS`; the plunge follows (`update`'s `leave`).
function LaneScene:startApproach()
    if not self.approachAt then self.approachAt = self.time end
end

---Whether the approach is over, and the plunge can begin.
---@return boolean
function LaneScene:approached()
    return self.approachAt ~= nil and self.time - self.approachAt >= LaneScene.APPROACH_SECONDS
end

---How near the throat looks (0..1): while the next system is built, a cruise at a steady distance
---that breathes a little, as long as the build takes; then the approach, the same whatever the build
---took.
---@return number
function LaneScene:nearness()
    local cruise = CRUISE_NEAR + CRUISE_BREATH * math.sin(self.time * 0.45)
    if not self.approachAt then return cruise end
    local a = math.min(1, (self.time - self.approachAt) / LaneScene.APPROACH_SECONDS)
    a = a * a * (3 - 2 * a)
    return cruise + (1 - cruise) * a
end

---The entities of the lane itself (its sky), which a jump's sweep keeps.
---@return table<integer, boolean>
function LaneScene:entities()
    return self.sky and { [self.sky.id] = true } or {}
end

---Moves the lane on: its clock, how near the throat is (`nearness`), the entry's and the plunge's
---progress, and the drive's speed the effects read.
---@param dt number Real seconds
---@param entry number 0..1
---@param leave number 0..1
function LaneScene:update(dt, entry, leave)
    self.time = self.time + dt
    self.progress, self.entry, self.leave = self:nearness(), entry, leave
    self:light()
    -- The gas streams past faster as the ship closes in and plunges.
    self:moveGas(dt, (6 + 10 * self.progress) * (0.2 + 0.8 * math.min(1, entry)) * (1 + 3 * leave))
    local drive = self.ship and Registry:hasEntity(self.ship) and self.ship:get(Constructs.TravelDrive)
    if drive then
        drive:setState("active")
        drive:setCurrentMult(LANE_MULT + (PLUNGE_MULT - LANE_MULT) * leave)
        -- The effects read the ship's way and speed from its body; it is held where it is meanwhile.
        local rb = self.ship:get(Physics.RigidBody):getRigidBody()
        local speed = LANE_SPEED * (1 + 4 * leave)
        rb:setVelocity(Vec3f(self.axis.x * speed, self.axis.y * speed, self.axis.z * speed), Vec3f(0, 0, 0))
    end
end

---The lane's gas: blobs at random along the lane round the ship, each with its own side offset, size,
---density and colour; they stream back past the ship (`moveGas`) and come round again far ahead.
---@param seed integer
function LaneScene:makeGas(seed)
    local rng = RNG.Create(seed + 811)
    local R = self.radius
    self.gas = {}
    for i = 1, GAS.count do
        local angle = rng:getUniform() * math.pi * 2
        local out = (GAS.out[1] + (GAS.out[2] - GAS.out[1]) * rng:getUniform()) * R
        local size = (GAS.size[1] + (GAS.size[2] - GAS.size[1]) * rng:getUniform()) * R
        local colors = GAS_COLORS[rng:getInt(1, #GAS_COLORS)]
        self.gas[i] = {
            along = (-GAS.behind + (GAS.ahead + GAS.behind) * (i - rng:getUniform()) / GAS.count) * R,
            cx = math.cos(angle) * out, cy = math.sin(angle) * out,
            radii = Vec3f(size, size * (0.6 + 0.5 * rng:getUniform()), size * (1.4 + rng:getUniform())),
            density = GAS.density[1] + (GAS.density[2] - GAS.density[1]) * rng:getUniform(),
            color = colors[1], glow = colors[2],
        }
    end
    self.gasBlobs = {}
end

---Moves the lane's gas back past the ship by `dt` at `speed` (ship radii a second) and hands it to
---the space fog, camera-relative, the nearest first.
---@param dt number
---@param speed number
function LaneScene:moveGas(dt, speed)
    if not self.gas then return end
    local R = self.radius
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local eye = CameraManager:getEye()
    if not eye then return end
    local rb = self.ship:get(Physics.RigidBody):getRigidBody()
    local p = rb:getPos()
    local rel = p:relativeTo(eye)
    local a, u = self.axis, self.up
    -- Across the lane: right = up x axis.
    local rx, ry, rz = u.y * a.z - u.z * a.y, u.z * a.x - u.x * a.z, u.x * a.y - u.y * a.x
    local blobs = self.gasBlobs
    for i, g in ipairs(self.gas) do
        g.along = g.along - speed * R * dt
        if g.along < -GAS.behind * R then g.along = g.along + (GAS.ahead + GAS.behind) * R end
        local o = blobs[i] or {}
        blobs[i] = o
        o.x = rel.x + a.x * g.along + rx * g.cx + u.x * g.cy
        o.y = rel.y + a.y * g.along + ry * g.cx + u.y * g.cy
        o.z = rel.z + a.z * g.along + rz * g.cx + u.z * g.cy
        o.radii, o.color, o.glow = g.radii, g.color, g.glow
        -- Thin as it comes out of the distance, and as the plunge clears the way.
        local fade = math.min(1, (GAS.ahead * R - g.along) / (GAS.ahead * R * 0.3))
        o.density = g.density * fade * (1 - self.leave)
        o.dist = math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z) - math.max(g.radii.x, g.radii.y, g.radii.z)
    end
    table.sort(blobs, function(x, y) return x.dist < y.dist end)
    require("Modules.Rendering.Systems.RenderCoreSystem"):setNebulaBlobs(blobs)
end

---The lane's light: a violet fill from behind (the one the fog and the gas scatter) and the throat's,
---blue-white along the lane, brighter as the ship closes in; no star, no dust.
function LaneScene:light()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local a = self.axis
    local strength = 3 + 4 * self.progress + 6 * self.leave
    local front = Vec3f(0.85 * strength, 0.95 * strength, 1.25 * strength)
    local u = self.up
    -- The fill comes from behind the ship and above it, where the camera looks from: the side of the
    -- ship that is seen is lit. It is the first light, the one the space fog and the lane's gas scatter
    -- (`RenderCoreSystem` takes the first directional light for the fog): their forward glow then lies
    -- behind the eye. With the throat's light first, that glow sat over the throat as a huge, near star.
    local fx, fy, fz = a.x * 0.6 - u.x * 0.8, a.y * 0.6 - u.y * 0.8, a.z * 0.6 - u.z * 0.8
    local fl = math.max(math.sqrt(fx * fx + fy * fy + fz * fz), 1e-6)
    fx, fy, fz = fx / fl, fy / fl, fz / fl
    CameraManager:setStarDir(Vec3f(-fx, -fy, -fz))
    local g = 1 + 0.6 * self.progress + self.leave
    Renderer:setStarLight(Vec3f(GAS_LIGHT[1] * g, GAS_LIGHT[2] * g, GAS_LIGHT[3] * g))
    RenderCoreSystem:setDustFields({})
    -- Then the throat's light along the lane, which rims the ship's edges.
    RenderCoreSystem:setDirectionalLights({
        { dir = Vec3f(fx, fy, fz), color = Vec3f(1.6, 1.3, 2.6), occluders = {}, distance = 1e12, radius = 1e9 },
        { dir = Vec3f(-a.x, -a.y, -a.z), color = front, occluders = {}, distance = 1e12, radius = 1e9 },
    })
end

---Ends the lane: the renderer draws everything again, the sky goes, the drive drops out where the ship
---is now (the arrival's streak and shockwave there).
function LaneScene:finish()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    RenderCoreSystem:setOnly(nil)
    RenderCoreSystem:setNebulaBlobs({})
    RenderCoreSystem.spaceHazeOverride = nil
    for name, value in pairs(self.settings or {}) do RenderCoreSystem.settings[name] = value end
    self.settings = nil
    if self.sky and Registry:hasEntity(self.sky) then
        Registry:destroyEntity(self.sky, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.sky = nil
    local ship = self.ship
    if ship and Registry:hasEntity(ship) then
        local drive = ship:get(Constructs.TravelDrive)
        if drive then
            drive:setState("idle")
            drive:setCurrentMult(1)
        end
        ship:get(Physics.RigidBody):getRigidBody():setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local rb = ship:get(Physics.RigidBody):getRigidBody()
        JumpEvents:report("arrive", ship, rb:getPos(), rb:getRot():getForward(), false)
    end
    if GameState.lane == self then GameState.lane = nil end
    Log.Info("Lane: the ship leaves the lane")
end

return LaneScene

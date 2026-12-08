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
-- `begin` starts it as the jump does, `update` moves it on each frame, `exit` starts the plunge through
-- the throat and `finish` ends it as the ship comes out in the new system.

---@class LaneScene
---@overload fun(self: LaneScene): LaneScene class internal
---@overload fun(): LaneScene class external
local LaneScene = Class("LaneScene", function(self) end)

-- The drive's multiplier while the ship is in the lane, and at the plunge.
local LANE_MULT, PLUNGE_MULT = 2000, 20000
-- How bright the lane's sky is drawn against the scene's exposure.
local LANE_GAIN = tonumber(os.getenv('LTHEORY_LANE_GAIN')) or 1
-- The ship's speed the drive's effects see in the lane, game units a second.
local LANE_SPEED = 2000
-- The renderer's settings the lane turns off while it runs.
local LANE_OFF = { "volumetricFog", "godRays", "starShadows" }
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
    self.sky = SkyboxEntity(self.skyTo, renderSky(self))
    self.only = {}
    for id in pairs(keep) do self.only[id] = true end
    self.only[self.sky.id] = true
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    RenderCoreSystem:setOnly(self.only)
    -- No space fog, light shafts or star shadows in the lane: there is no system round it (and the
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
    self.speed = 0
    JumpEvents:report("depart", ship, rb:getPos(), forward, false)
    self:light()
    GameState.lane = self
    Log.Info("Lane: the ship enters the lane")
end

---The entities of the lane itself (its sky), which a jump's sweep keeps.
---@return table<integer, boolean>
function LaneScene:entities()
    return self.sky and { [self.sky.id] = true } or {}
end

---Moves the lane on: its clock, how far the crossing is, the entry's and the exit's progress, and the
---drive's speed the effects read.
---@param dt number Real seconds
---@param progress number 0..1
---@param entry number 0..1
---@param leave number 0..1
function LaneScene:update(dt, progress, entry, leave)
    self.time = self.time + dt
    self.progress, self.entry, self.leave = progress, entry, leave
    self:light()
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

---The lane's light: the throat's, blue-white along the lane (brighter as the ship closes in), and a
---faint violet glow from behind; no star, no fog, no dust.
function LaneScene:light()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local a = self.axis
    local strength = 3 + 4 * self.progress + 6 * self.leave
    local front = Vec3f(0.85 * strength, 0.95 * strength, 1.25 * strength)
    CameraManager:setStarDir(Vec3f(a.x, a.y, a.z))
    Renderer:setStarLight(front)
    RenderCoreSystem:setNebulaBlobs({})
    RenderCoreSystem:setDustFields({})
    -- The fill comes from behind the ship and above it, where the camera looks from: the side of the
    -- ship that is seen is lit, the throat's light rims its edges.
    local u = self.up
    local fx, fy, fz = a.x * 0.6 - u.x * 0.8, a.y * 0.6 - u.y * 0.8, a.z * 0.6 - u.z * 0.8
    local fl = math.max(math.sqrt(fx * fx + fy * fy + fz * fz), 1e-6)
    RenderCoreSystem:setDirectionalLights({
        { dir = Vec3f(-a.x, -a.y, -a.z), color = front, occluders = {}, distance = 1e12, radius = 1e9 },
        { dir = Vec3f(fx / fl, fy / fl, fz / fl), color = Vec3f(1.6, 1.3, 2.6), occluders = {}, distance = 1e12, radius = 1e9 },
    })
end

---Ends the lane: the renderer draws everything again, the sky goes, the drive drops out where the ship
---is now (the arrival's streak and shockwave there).
function LaneScene:finish()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    RenderCoreSystem:setOnly(nil)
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

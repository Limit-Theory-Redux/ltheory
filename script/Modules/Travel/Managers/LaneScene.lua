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
-- next system takes to build; `portal` opens the throat onto the built system (the arrival gate's ring
-- becomes its rim, the system shows through it); then (`startApproach`) a fixed approach, then the
-- plunge (`update`'s `leave`) through the gate's mouth; `finish` ends it as the ship comes out in the
-- new system. How it looks never waits on the build: it only decides when the approach starts.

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
-- How much wider the view opens in the plunge (degrees, over the setting). The lane holds the field of
-- view itself: the speed effects' widening would shrink the ship and the throat as the scene runs again.
local PLUNGE_FOV = 14
-- The destination's star when nothing better is known.
local DEFAULT_STAR = { 1.0, 0.86, 0.7, 2.2 }
-- Through the portal (`portal`): the widest the gate's ring is held at (radians, seen from the eye) as
-- the throat swallows the view, and the shell the lane's sky is drawn on (a share of the way to the
-- mouth, at least so many ship radii past the camera).
local PORTAL = { widest = 1.1, shell = 0.6, shellMin = 4 }
-- The lane's sky drawn as a shell round the eye that hides the scene outside the throat (`portal`).
local PortalBackdrop = {
    blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true, depthWrite = true,
    vertex = VertexLayout.Imm3D,
}

---The throat's angular radius (radians) at `progress`, the entry and the plunge: as
---fragment/effect/wormhole_lane.glsl draws it.
---@return number
local function throatOf(progress, entry, leave)
    local open = entry * entry * (3 - 2 * entry)
    return (0.045 + 0.30 * progress ^ 1.7) * open + leave * leave * 3.2
end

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
        local portal = lane.portalAt
        pass:setPipeline(Pipelines.get(shader, portal and PortalBackdrop or Pipelines.OpaqueBackdrop))
        -- The lane's values in the draw block's free slots (fragment/effect/wormhole_lane.glsl).
        -- (`vec4 drawUser[7]` is 28 floats in the block's FFI struct: slot i, lane k at i * 4 + k.)
        local u = pass:alloc(lane.Block).drawUser
        local s = lane.star
        -- Through the portal the throat is round the mouth as the eye sees it, whichever camera: an
        -- eye off the lane's line would see the mouth off the throat's centre. Back along the lane as
        -- the eye nears the mouth (past it, the way to it turns round).
        local axis, throat = lane.axis, 0
        if portal then
            local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
            throat = lane:portalThroat(eye)
            if eye then
                local a, m, r = lane.axis, lane.mouth, lane.mouthRadius
                local x, y, z = m.x - eye.x, m.y - eye.y, m.z - eye.z
                local l = math.sqrt(x * x + y * y + z * z)
                local along = x * a.x + y * a.y + z * a.z
                local w = math.max(0, math.min(1, (along - r) / (2 * r)))
                w = w * w * (3 - 2 * w)
                if l > 0 and w > 0 then
                    local bx, by, bz = a.x + (x / l - a.x) * w, a.y + (y / l - a.y) * w, a.z + (z / l - a.z) * w
                    local bl = math.sqrt(bx * bx + by * by + bz * bz)
                    if bl > 1e-6 then axis = Vec3f(bx / bl, by / bl, bz / bl) end
                end
            end
        end
        local values = {
            lane.time, lane.progress, lane.entry, lane.leave,
            axis.x, axis.y, axis.z, 0,
            lane.up.x, lane.up.y, lane.up.z, 0,
            lane.skyFrom, lane.skyTo, LANE_GAIN, 0,
            s[1], s[2], s[3], s[4],
            portal and 1 or 0, portal and lane.shell or 0, portal and lane.time - portal or 0, throat,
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
    -- A lens set already (photo mode's) is left alone.
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    self.ownFov = CameraManager.fovOverride == nil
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

---The next system is built: the throat opens onto it. The ship is set behind the arrival gate, its nose
---through the gate's mouth (the lane turns with it: the throat stays ahead), and the scene is drawn
---again, its own lights and fog back; the lane's sky becomes a shell round the eye with the throat cut
---out of it, so what lies inside the throat is the new system itself, the gate's mouth filling it. From
---here on the ship moves with the throat (`update`): the closer the throat, the closer the mouth, and
---the plunge carries it through, to `exit` past the mouth.
---@param mouth Position The arrival gate's mouth
---@param radius number The radius of the ring round it (`GateManager:mouthOf`): the throat's rim lies on it
---@param inward Vec3f Unit length: through the mouth, into the system
---@param exit number How far past the mouth the plunge ends
function LaneScene:portal(mouth, radius, inward, exit)
    local ship = self.ship
    if not ship or not Registry:hasEntity(ship) then return end
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    local rot = Quat.FromLookUp(inward, Vec3f(0, 1, 0))
    rb:setRot(rot)
    self.axis, self.up = rot:getForward(), rot:getUp()
    self.mouth, self.mouthRadius, self.exit = mouth, radius, exit
    self.portalAt = self.time
    self:restoreScene()
    self:moveThroughPortal()
    -- The camera takes the ship's new heading at once: no swing round to it.
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local camera = CameraManager:getActiveCameraEntity()
    local data = camera and camera:get(require("Modules.Cameras.Components").CameraData)
    local controller = data and data:getController()
    if controller and controller.target and controller.setTarget then controller:setTarget(controller.target) end
    Log.Info("Lane: the throat opens onto the new system")
end

---The renderer as the scene has it: everything drawn, its own fog and settings (the lane's lights and
---gas are no longer set: the scene's systems light it).
function LaneScene:restoreScene()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    RenderCoreSystem:setOnly(nil)
    RenderCoreSystem:setNebulaBlobs({})
    RenderCoreSystem.spaceHazeOverride = nil
    for name, value in pairs(self.settings or {}) do RenderCoreSystem.settings[name] = value end
    self.settings = nil
end

---Through the portal, the throat is the arrival gate's ring as the eye sees it: its angular radius
---(radians), whatever the gate's size, the camera or how far along the ship is; past the ring's plane
---it opens beyond a half turn, and the new system is all round.
---@param eye Position|nil
---@return number
function LaneScene:portalThroat(eye)
    if not eye then return throatOf(self.progress, 1, self.leave) end
    local a, m = self.axis, self.mouth
    local along = (m.x - eye.x) * a.x + (m.y - eye.y) * a.y + (m.z - eye.z) * a.z
    return math.atan2(self.mouthRadius, along)
end

---Through the portal, the ship where the lane's throat would be: the gate's ring as wide, seen from
---the eye, as the throat the lane draws (so the throat does not jump as the portal opens), then on
---through it as the throat swallows the view, to `exit` past it. The throat itself is then the ring's
---(`portalThroat`).
function LaneScene:moveThroughPortal()
    local rb = self.ship:get(Physics.RigidBody):getRigidBody()
    local a, m, r = self.axis, self.mouth, self.mouthRadius
    local CameraManager = require("Modules.Cameras.Managers.CameraManager")
    local eye = CameraManager:getEye()
    local p = rb:getPos()
    -- How far the eye is behind the ship along the lane (ahead of it: less than 0), and from it.
    local back, apart = 0, 0
    if eye then
        local ex, ey, ez = p.x - eye.x, p.y - eye.y, p.z - eye.z
        back = ex * a.x + ey * a.y + ez * a.z
        apart = math.sqrt(ex * ex + ey * ey + ez * ez)
    end
    local angle = math.min(throatOf(self.progress, 1, self.leave), PORTAL.widest)
    local held = r / math.tan(angle) - back
    local l = self.leave * self.leave
    local d = held + (-self.exit - held) * l
    local to = Position(m.x - a.x * d, m.y - a.y * d, m.z - a.z * d)
    rb:setPos(to)
    -- The camera placed itself on the ship this frame already: it moves with it, or it trails it by a
    -- frame's way (hundreds of metres in the approach).
    local view = CameraManager.activeCameraTransform
    if view then
        local c = view:getPos()
        view:setPos(Position(c.x + to.x - p.x, c.y + to.y - p.y, c.z + to.z - p.z))
    end
    -- The shell the sky is drawn on: short of the mouth, past the ship (whichever camera sees it).
    self.shell = math.max((d + back) * PORTAL.shell, apart + PORTAL.shellMin * self.radius)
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
    if self.ownFov then
        require("Modules.Cameras.Managers.CameraManager"):setFovOverride(Config.render.camera.fov + PLUNGE_FOV * leave * leave)
    end
    if not self.portalAt then
        self:light()
        -- The gas streams past faster as the ship closes in and plunges.
        self:moveGas(dt, (6 + 10 * self.progress) * (0.2 + 0.8 * math.min(1, entry)) * (1 + 3 * leave))
    end
    local drive = self.ship and Registry:hasEntity(self.ship) and self.ship:get(Constructs.TravelDrive)
    if drive then
        drive:setState("active")
        drive:setCurrentMult(LANE_MULT + (PLUNGE_MULT - LANE_MULT) * leave)
        -- The effects read the ship's way and speed from its body; it is held where it is meanwhile.
        local rb = self.ship:get(Physics.RigidBody):getRigidBody()
        local speed = LANE_SPEED * (1 + 4 * leave)
        rb:setVelocity(Vec3f(self.axis.x * speed, self.axis.y * speed, self.axis.z * speed), Vec3f(0, 0, 0))
    end
    if self.portalAt and self.ship and Registry:hasEntity(self.ship) then self:moveThroughPortal() end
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
    if not self.portalAt then self:restoreScene() end
    if self.ownFov then require("Modules.Cameras.Managers.CameraManager"):setFovOverride(nil) end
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

local Registry = require("Core.ECS.Registry")
local Pipelines = require("Render.Pipelines")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local SkyboxEntity = require("Modules.CelestialObjects.Entities.SkyboxEntity")
local JumpEvents = require("Shared.Helpers.JumpEvents")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local CameraComponents = require("Modules.Cameras.Components")
local CoreComponents = require("Modules.Core.Components")
local RenderComponents = require("Modules.Rendering.Components")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")

-- The lane: the 3D scene the player's ship crosses to another star system in (ai/inter-system-travel.md,
-- 3.6). The ship stays a real object, seen from its chase camera, its travel drive on (so its sheath, its
-- gas and the speed effects run), flying at a wormhole's throat drawn as the scene's sky
-- (fragment/effect/wormhole_lane.glsl) in the direction its nose points. The scene renderer draws only the
-- lane's entities (`RenderCoreSystem:setOnly`) while the next system is built behind it, unseen; the
-- systems that draw the ship's travel (`runsInLane`) run while the rest of the scene waits.
--
-- `begin` starts it (the throat tears open), `depart` engages the drive once the old system is gone,
-- `update` moves it on each frame: a cruise at a steady distance from the throat for as long as the
-- next system takes to build; `arrive` sets the ship at the arrival gate and draws the built system
-- once behind the lane, `open` then opens the throat onto it (the gate's ring becomes its rim, the
-- system shows through it); then (`startApproach`) a fixed approach, then the
-- plunge (`update`'s `leave`) through the gate's mouth; `finish` ends it as the ship comes out in the
-- new system. How it looks never waits on the build: it only decides when the approach starts.

---@class LaneScene
---@overload fun(self: LaneScene): LaneScene class internal
---@overload fun(): LaneScene class external
local LaneScene = Class("LaneScene", function(self) end)

-- The drive's multiplier while the ship is in the lane, and at the plunge.
local LANE_MULT, PLUNGE_MULT = 2000, 20000
-- How bright the lane's sky is drawn against the scene's exposure.
local LANE_GAIN = 1
-- How near the throat looks while the ship cruises, how much that breathes, and how long the
-- approach takes once the next system is ready.
local CRUISE_NEAR, CRUISE_BREATH = 0.3, 0.05
LaneScene.APPROACH_SECONDS = 2.5
-- The ship's speed the drive's effects see in the lane, game units a second.
local LANE_SPEED = 2000
-- The renderer's settings the lane turns off while it runs.
local LANE_OFF = { "godRays", "starShadows" }
-- The lane's violet fill (`light`), from behind the eye: the light the space fog and the gas scatter.
local FILL = { 1.6, 1.3, 2.6 }
-- The lane's key light (`light`), near white, from above, one side and a little ahead: one side of
-- the hull lit and the other in shade, so its form reads and its paint shows its own colours.
local KEY = { 2.0, 1.95, 1.85 }
-- The gas the ship flies through in the lane (the space fog's blobs, `RenderCoreSystem:setNebulaBlobs`):
-- how many blobs, how far ahead and behind they run and how far out from the lane (ship radii), their
-- size, and how dense.
local GAS = { count = 12, ahead = 160, behind = 30, out = { 4, 20 }, size = { 6, 14 }, density = { 0.25, 0.7 } }
-- The space haze in the lane (`RenderCoreSystem.spaceHazeOverride`): thin, there is no system's dust
-- round it; the gas's glow scales with it.
local LANE_HAZE = 0.4
-- The scene's share of the sky's light in the lane (`RenderCoreSystem:setAmbientScale`): its sky
-- glows all round, and at a system's share it lit every face of the hull alike; the hull is lit by
-- the lane's lights instead. Eased in over the entry, out over the plunge.
local LANE_AMBIENT = { diffuse = 0.25, reflection = 0.5 }
-- No dust clouds: the lane runs through none of the system's.
local NO_CLOUDS = {}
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
-- Through the portal (`portal`): the widest the gate's ring is held at (radians, seen from the eye) as
-- the throat swallows the view, and the shell the lane's sky is drawn on (a share of the way to the
-- mouth, at least so many ship radii past the camera).
local PORTAL = { widest = 1.1, shell = 0.6, shellMin = 4 }
-- How many of the new system's entities join the drawn scene a frame while it is warmed (`arrive`):
-- their meshes go up and their pipelines are made a few at a time, behind the shell, not all in the
-- frame the throat opens.
local WARM_BATCH = 6
-- Frames the warmed system is drawn whole, behind the shell, before the throat opens: the first frames
-- of its light shafts and star shadows (back on as the warming starts) go there too.
local WARM_SETTLE = 4
-- The lane's sky: at the far plane, or as a shell round the eye that hides the scene behind it (`arrive`)
-- with the throat cut out of it (`open`). One pipeline for all three, made as the lane begins.
local PortalBackdrop = {
    blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true, depthWrite = true,
    depthFunc = Pipelines.SceneDepthFunc, vertex = VertexLayout.Imm3D,
}

---Has the lane's sky made ahead (`RenderCoreSystem:warm`): its shader is the largest the game has, and
---compiling it as a jump begins was a long frame. Called as the game starts up.
function LaneScene.prewarm()
    RenderCoreSystem:warm("opaque", Cache.Shader("farplane", "effect/wormhole_lane"), PortalBackdrop)
end

-- What every frame of the sky draws with, made with the first: its shader, pipeline, draw block type
-- and box.
local sky = nil

-- Reused for the values set every frame (the engine copies them).
local ZERO = Vec3f(0, 0, 0)
local velocity = Vec3f(0, 0, 0)
local starLight = Vec3f(0, 0, 0)

local function nearestFirst(x, y) return x.dist < y.dist end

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
        if not sky then
            local shader = Cache.Shader("farplane", "effect/wormhole_lane")
            sky = { pipeline = Pipelines.get(shader, PortalBackdrop), block = shader:blockType("DrawBlock"),
                box = Box3f(-1, -1, -1, 1, 1, 1) }
            Log.Info("Lane: the sky draws")
        end
        local pass = Renderer:currentPass()
        pass:setPipeline(sky.pipeline)
        local portal = lane.portalAt
        local eye = portal and CameraManager:getEye()
        local axis = lane:skyAxis(eye)
        local throat = portal and lane:portalThroat(eye) or 0
        -- The lane's values in the draw block's free slots (fragment/effect/wormhole_lane.glsl):
        -- `vec4 drawUser[7]` is 28 floats in the block's FFI struct, slot i, lane k at i * 4 + k.
        local u = pass:alloc(sky.block).drawUser
        local ea, eu, up, star = lane.envAxis, lane.envUp, lane.up, lane.star
        u[0], u[1], u[2], u[3] = lane.time, lane.progress, lane.entry, lane.leave
        u[4], u[5], u[6], u[7] = axis.x, axis.y, axis.z, eu.x
        u[8], u[9], u[10], u[11] = up.x, up.y, up.z, eu.y
        u[12], u[13], u[14], u[15] = lane.skyFrom, lane.skyTo, LANE_GAIN, eu.z
        u[16], u[17], u[18], u[19] = star[1], star[2], star[3], star[4]
        u[20] = portal and 1 or (lane.arrivedAt and 0.5 or 0)
        u[21], u[22], u[23] = lane.arrivedAt and lane.shell or 0, portal and lane.time - portal or 0, throat
        u[24], u[25], u[26], u[27] = ea.x, ea.y, ea.z, 0
        Imm.Box3(sky.box)
    end
end

---Starts the lane round `ship`: the throat ahead of its nose, its drive on, everything else unseen.
---@param ship Entity
---@param job table The jump (`skyFrom`, `skyTo`, `star`)
---@param keep table<integer, boolean> The entities the renderer still draws besides the lane's own
function LaneScene:begin(ship, job, keep)
    self.ship = ship
    self.time, self.progress, self.entry, self.leave = 0, 0, 0, 0
    self.skyFrom, self.skyTo, self.star = job.skyFrom, job.skyTo, job.star
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    local rot = rb:getRot()
    local forward, up = rot:getForward(), rot:getUp()
    self.axis, self.up = forward, up
    -- The frame the sky the ship came from is seen in, kept when the lane turns (`arrive`).
    self.envAxis, self.envUp = Vec3f(forward.x, forward.y, forward.z), Vec3f(up.x, up.y, up.z)
    self.radius = rb:getBoundingRadius()
    self:makeGas(job.skyFrom or 0)
    self.sky = SkyboxEntity(self.skyTo, renderSky(self))
    self:setDrawn(keep)
    RenderCoreSystem.spaceHazeOverride = LANE_HAZE
    RenderCoreSystem:setDustFields({})
    -- The lane's lights (`light` sets them every frame): the fill from behind, the throat's, the key.
    self.starDir = Vec3f(0, 0, 0)
    local function lane(r, g, b)
        return { dir = Vec3f(0, 0, 0), color = Vec3f(r, g, b), occluders = {}, distance = 1e12, radius = 1e9 }
    end
    self.lights = { lane(FILL[1], FILL[2], FILL[3]), lane(0, 0, 0), lane(KEY[1], KEY[2], KEY[3]) }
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
    self.ownFov = CameraManager.fovOverride == nil
    self:ambient(0)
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
    RenderCoreSystem:setOnly(only)
end

---The renderer's settings the lane turned off (`LANE_OFF`), as they were again.
function LaneScene:restoreSettings()
    for name, value in pairs(self.settings or {}) do RenderCoreSystem.settings[name] = value end
    self.settings = nil
end

---The ship jumps into the lane: the drive engages (its sheath, its gas and the jump's moments start).
---Called once the old system is gone, whose teardown clears the effects.
function LaneScene:depart()
    local ship = self.ship
    if not ship or not Registry:hasEntity(ship) then return end
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    JumpEvents:report("depart", ship, rb:getPos(), self.axis, false)
end

---The next system is built: the ship is set behind the arrival gate, its nose through the gate's mouth
---(the lane turns with it: the throat stays ahead, and nothing seen changes), and the lane's sky becomes
---a shell round the eye that hides the system behind it. The system is then warmed (`warmed`): its
---entities join the drawn scene a few a frame, behind the shell, so that what it takes to draw them the
---first time is spread over frames; `open` then cuts the throat out of the shell. From here on the ship
---moves with the throat (`update`): the closer the throat, the closer the mouth, and the plunge carries
---it through, to `exit` past the mouth.
---@param mouth Position The arrival gate's mouth
---@param radius number The radius of the ring round it (`GateManager:mouthOf`): the throat's rim lies on it
---@param inward Vec3f Unit length: through the mouth, into the system
---@param exit number How far past the mouth the plunge ends
function LaneScene:arrive(mouth, radius, inward, exit)
    local ship = self.ship
    if not ship or not Registry:hasEntity(ship) then return end
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    local rot = Quat.FromLookUp(inward, Vec3f(0, 1, 0))
    rb:setRot(rot)
    self.axis, self.up = rot:getForward(), rot:getUp()
    self.mouth, self.mouthRadius, self.exit = mouth, radius, exit
    self.arrivedAt = self.time
    self:moveThroughPortal()
    -- The camera takes the ship's new heading at once: no swing round to it.
    local camera = CameraManager:getActiveCameraEntity()
    local data = camera and camera:get(CameraComponents.CameraData)
    local controller = data and data:getController()
    if controller and controller.target and controller.setTarget then controller:setTarget(controller.target) end
    -- What is still to be drawn the first time: the system's entities, the nearest first.
    local p = rb:getPos()
    local queue = {}
    for entity in Registry:view(RenderComponents.Render) do
        if not self.only[entity.id] then
            local erb = entity:get(Physics.RigidBody)
            local body = erb and erb:getRigidBody()
            local t = not body and entity:get(Physics.Transform)
            local q = body and body:getPos() or t and t:getPos()
            local d = q and ((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2) or math.huge
            queue[#queue + 1] = { id = entity.id, d = d }
        end
    end
    table.sort(queue, function(a, b) return a.d < b.d end)
    self.warmQueue, self.warmNext, self.warmSettle = queue, 1, WARM_SETTLE
    -- The renderer's settings the lane turned off are back on: their first frames are drawn behind the
    -- shell too.
    self:restoreSettings()
    Log.Info("Lane: at the arrival gate; warming %d entities of the new system", #queue)
end

---Whether the new system has been drawn once, all of it (`arrive`), and the throat can open.
---@return boolean
function LaneScene:warmed()
    return self.warmQueue ~= nil and self.warmNext > #self.warmQueue and self.warmSettle <= 0
end

---Draws the next few of the new system's entities, behind the shell (`arrive`): they join the set the
---renderer draws (`setDrawn`'s, which it holds).
function LaneScene:warm()
    local queue = self.warmQueue
    if not queue then return end
    if self.warmNext > #queue then
        self.warmSettle = self.warmSettle - 1
        return
    end
    for i = self.warmNext, math.min(#queue, self.warmNext + WARM_BATCH - 1) do self.only[queue[i].id] = true end
    self.warmNext = self.warmNext + WARM_BATCH
end

---Keeps the sky the ship came from as the scene's environment (what lights the ship and what the lane's
---sky lenses) while the new system is built, though the new system made its own (`newSky`): the old
---one is kept to the end of the lane, when the throat has swallowed the view and the new one takes its
---place unseen (`releaseEnvironment`). The throat shows the new system's own sky meanwhile.
---@param oldSky Entity The sky the ship came from (`Shared.Generation.Skybox`)
---@param newSky Entity The new system's
function LaneScene:holdEnvironment(oldSky, newSky)
    self.heldSky, self.newSky = oldSky, newSky
    local held = oldSky:get(CoreComponents.Empty)
    if held and held.envMap then Renderer:setEnvironment(held.envMap, held.irMap) end
end

---The new system's sky becomes the environment, and the old one goes (`holdEnvironment`).
function LaneScene:releaseEnvironment()
    local newSky = self.newSky
    local maps = newSky and Registry:hasEntity(newSky) and newSky:get(CoreComponents.Empty)
    if maps and maps.envMap then Renderer:setEnvironment(maps.envMap, maps.irMap) end
    if self.heldSky and Registry:hasEntity(self.heldSky) then
        Registry:destroyEntity(self.heldSky, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.heldSky, self.newSky = nil, nil
end

---The throat opens onto the new system (after `arrive`): it is cut out of the shell, so what lies inside
---it is the system itself, the gate's ring its rim; the scene is drawn whole. The lane's light, gas and
---haze stay on to the plunge, and thin out through it (`gasLeft`); the scene's own take over as the
---lane ends.
function LaneScene:open()
    if self.portalAt or not self.arrivedAt then return end
    self.portalAt = self.time
    RenderCoreSystem:setOnly(nil)
    Log.Info("Lane: the throat opens onto the new system")
end

---The renderer as the scene has it: everything drawn, its own fog and settings (the lane's lights and
---gas are no longer set: the scene's systems light it).
function LaneScene:restoreScene()
    RenderCoreSystem:setOnly(nil)
    RenderCoreSystem:setNebulaBlobs({})
    RenderCoreSystem.spaceHazeOverride = nil
    RenderCoreSystem:setAmbientScale(nil, nil)
    self:restoreSettings()
end

---The scene's share of the sky's light, `share` of the way from a system's to the lane's
---(`LANE_AMBIENT`): 0 at its start and end, 1 through the crossing.
---@param share number 0..1
function LaneScene:ambient(share)
    local scale = Config.render.spaceLight.ambientScale
    RenderCoreSystem:setAmbientScale(scale.diffuse + (LANE_AMBIENT.diffuse - scale.diffuse) * share,
        scale.reflection + (LANE_AMBIENT.reflection - scale.reflection) * share)
end

---The way the throat lies from the eye: along the lane, or through the portal round the arrival gate's
---mouth as the eye sees it, whichever camera (an eye off the lane's line would see the mouth off the
---throat's centre), back along the lane as the eye nears the mouth (past it, the way to it turns round).
---@param eye Position|nil Through the portal
---@return Vec3f
function LaneScene:skyAxis(eye)
    local a = self.axis
    if not eye then return a end
    local m, r = self.mouth, self.mouthRadius
    local x, y, z = m.x - eye.x, m.y - eye.y, m.z - eye.z
    local l = math.sqrt(x * x + y * y + z * z)
    local w = Math.SmoothStep3(Math.Clamp01((x * a.x + y * a.y + z * a.z - r) / (2 * r)))
    if l <= 0 or w <= 0 then return a end
    local bx, by, bz = a.x + (x / l - a.x) * w, a.y + (y / l - a.y) * w, a.z + (z / l - a.z) * w
    local bl = math.sqrt(bx * bx + by * by + bz * bz)
    if bl <= 1e-6 then return a end
    self.bentAxis = self.bentAxis or Vec3f(0, 0, 0)
    self.bentAxis.x, self.bentAxis.y, self.bentAxis.z = bx / bl, by / bl, bz / bl
    return self.bentAxis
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
    local ids = {}
    if self.sky then ids[self.sky.id] = true end
    if self.heldSky then ids[self.heldSky.id] = true end
    return ids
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
        CameraManager:setFovOverride(CameraManager:verticalFov(Config.render.camera.fov + PLUNGE_FOV * leave * leave))
    end
    -- The haze eases over to the system's own as the lane's gas thins out in the plunge.
    local own = tonumber(GameState.render.spaceHaze) or Config.render.spaceLight.haze
    RenderCoreSystem.spaceHazeOverride = own + (LANE_HAZE - own) * self:gasLeft()
    self:ambient(math.min(1, entry) * self:gasLeft())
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
        velocity.x, velocity.y, velocity.z = self.axis.x * speed, self.axis.y * speed, self.axis.z * speed
        rb:setVelocity(velocity, ZERO)
    end
    if self.arrivedAt and self.ship and Registry:hasEntity(self.ship) then self:moveThroughPortal() end
    self:warm()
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
        self.gas[i].reach = math.max(self.gas[i].radii.x, self.gas[i].radii.y, self.gas[i].radii.z)
    end
    self.gasBlobs = {}
end

---How much of the lane's gas and haze is left (1..0): all of it to the plunge, thinning out through it,
---gone as the lane ends (the system's own fog takes over there).
---@return number
function LaneScene:gasLeft()
    local l = self.leave or 0
    return 1 - l * l * (3 - 2 * l)
end

---Moves the lane's gas back past the ship by `dt` at `speed` (ship radii a second) and hands it to
---the space fog, camera-relative, the nearest first.
---@param dt number
---@param speed number
function LaneScene:moveGas(dt, speed)
    if not self.gas then return end
    local R = self.radius
    local eye = CameraManager:getEye()
    if not eye then return end
    local left = self:gasLeft()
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
        o.density = g.density * fade * left
        o.dist = math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z) - g.reach
    end
    table.sort(blobs, nearestFirst)
    RenderCoreSystem:setNebulaBlobs(blobs)
    RenderCoreSystem:setDustClouds(NO_CLOUDS)
end

---The lane's light: a violet fill from behind (the one the fog and the gas scatter) and the throat's,
---blue-white along the lane, brighter as the ship closes in; no star, no dust.
function LaneScene:light()
    local a, u = self.axis, self.up
    -- The fill comes from behind the ship and above it, where the camera looks from: the side of the
    -- ship that is seen is lit. It is the first light, the one the space fog and the lane's gas scatter
    -- (`RenderCoreSystem` takes the first directional light for the fog): their forward glow then lies
    -- behind the eye. With the throat's light first, that glow sat over the throat as a huge, near star.
    local fx, fy, fz = a.x * 0.6 - u.x * 0.8, a.y * 0.6 - u.y * 0.8, a.z * 0.6 - u.z * 0.8
    local fl = math.max(math.sqrt(fx * fx + fy * fy + fz * fz), 1e-6)
    fx, fy, fz = fx / fl, fy / fl, fz / fl
    local star = self.starDir
    star.x, star.y, star.z = -fx, -fy, -fz
    CameraManager:setStarDir(star)
    local g = 1 + 0.6 * self.progress + self.leave
    starLight.x, starLight.y, starLight.z = GAS_LIGHT[1] * g, GAS_LIGHT[2] * g, GAS_LIGHT[3] * g
    Renderer:setStarLight(starLight)
    -- Then the throat's light along the lane, which rims the ship's edges, brighter as the ship closes in.
    local fill, front = self.lights[1], self.lights[2]
    fill.dir.x, fill.dir.y, fill.dir.z = fx, fy, fz
    local strength = 3 + 4 * self.progress + 6 * self.leave
    front.dir.x, front.dir.y, front.dir.z = -a.x, -a.y, -a.z
    front.color.x, front.color.y, front.color.z = 0.85 * strength, 0.95 * strength, 1.25 * strength
    -- The key, travelling down, to the ship's left and back along the lane (from above, the right and
    -- a little ahead). Right is the lane's axis across its up.
    local rx, ry, rz = a.y * u.z - a.z * u.y, a.z * u.x - a.x * u.z, a.x * u.y - a.y * u.x
    local kx, ky, kz = -0.7 * u.x - 0.55 * rx - 0.3 * a.x, -0.7 * u.y - 0.55 * ry - 0.3 * a.y,
        -0.7 * u.z - 0.55 * rz - 0.3 * a.z
    local kl = math.max(math.sqrt(kx * kx + ky * ky + kz * kz), 1e-6)
    local key = self.lights[3]
    key.dir.x, key.dir.y, key.dir.z = kx / kl, ky / kl, kz / kl
    RenderCoreSystem:setDirectionalLights(self.lights)
end

---Ends the lane: the renderer draws everything again, the sky goes, the drive drops out where the ship
---is now (the arrival's streak and shockwave there).
function LaneScene:finish()
    self:restoreScene()
    if self.ownFov then
        -- The speed effects take the view over from where the lane left it, and ease it back.
        local SpeedFeelSystem = require("Modules.Rendering.Systems.SpeedFeelSystem")
        SpeedFeelSystem.fovSmooth = CameraManager:horizontalFov(CameraManager:getFov()) - Config.render.camera.fov
        SpeedFeelSystem.fovKick = 0
        CameraManager:setFovOffset(SpeedFeelSystem.fovSmooth)
        CameraManager:setFovOverride(nil)
    end
    self:releaseEnvironment()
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
        local rb = ship:get(Physics.RigidBody):getRigidBody()
        rb:setVelocity(ZERO, ZERO)
        JumpEvents:report("arrive", ship, rb:getPos(), rb:getRot():getForward(), false)
    end
    if GameState.lane == self then GameState.lane = nil end
    Log.Info("Lane: the ship leaves the lane")
end

return LaneScene

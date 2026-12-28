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
local GateGuideSystem = require("Modules.Travel.Systems.GateGuideSystem")
local TravelSheathSystem = require("Modules.Constructs.Systems.TravelSheathSystem")

-- The lane: the flight through a wormhole that takes the player's ship to another star system
-- (ai/inter-system-travel.md, 3.6). The ship stays a real object, seen from its own cameras. Round it
-- the tunnel's walls are drawn on a shell round the eye (effect/wormhole_lane, include/wormhole_tunnel),
-- which hides the world behind it: the old system while it is torn down, the next one while it is built.
--
--   (near     the wormhole opens in the ring of the gate a ship draws near, `openIn`, before all this: it stands
--             still there, only its gas churns;)
--   in        the way in is a ring: the gate's own, or a mouth that opens ahead of the ship and comes at
--             it. The tunnel shows only through it, the old system round it, until the eye has passed
--             (`inside`): from there on the old system can go;
--   cruise    as long as the next system takes to build. The tunnel winds on without an end in sight: there is
--             nothing yet at the end of it. How far the ship has flown (`way`) only grows;
--   arrive    the built system is drawn once behind the shell, the ship set before its arrival gate;
--   approach  only now the tunnel has an end (`shown`): the gas far ahead parts and clears onto the system itself,
--             its own sky, star and light. It lies at one place along the way, so it comes nearer as fast as the
--             walls stream by, and passes the eye (`APPROACH_SECONDS`), the lane's light giving way to the
--             system's own; `finish` ends the lane, the ship where the approach brought it.
--
-- The gates' rings, the walls and the opening are one tunnel: its radius is the ring's, so nothing jumps
-- where one takes over from another. How it looks never waits on the build: that only says when the end shows.

---@class LaneScene
---@field ship Entity|nil Who flies it; nil while it only shows in a gate's mouth (`openIn`)
---@field rough number|nil How rough its edge is (0..1): 1 with no ring to hold it
---@field isTurned boolean|nil Whether it shows on the far side of an opening without a back
---@field pale number|nil How far its light is blue and white instead of blue, violet and rose (0..1)
---@field past number|nil How far beyond the mouth the tunnel is drawn while a ship is seen inside it (game units)
---@overload fun(self: LaneScene): LaneScene class internal
---@overload fun(): LaneScene class external
local LaneScene = Class("LaneScene", function(self) end)

-- The seconds the wormhole in a gate's mouth takes to open whole, or to close; and what is left of its opening
-- once a ship flies into it.
local OPEN_S, OPEN_IN_S = 1.2, 0.3
-- How long the opening takes to come up and pass once the next system is ready (seconds).
LaneScene.APPROACH_SECONDS = 5
-- The drive's multiplier while the ship is in the lane.
local LANE_MULT = 2000
-- The ship's speed the drive's effects see in the lane, game units a second.
local LANE_SPEED = 2000
-- How fast the walls stream past (tunnel radii a second), once the ship is taken along: from outside they stand still.
local FLOW = 4.5
-- The seconds that takes to come up as the ship flies in.
local RUSH_S = 1.2
-- Where the opening is once the next system is ready (tunnel radii ahead): about as far as the walls stream past in the
-- approach. Until then the ship heads for that place, with no opening in it.
local FAR = 22
-- The seconds the gas before the opening takes to part, once the next system is ready.
local SHOW_S = 1.4
-- The tunnel's radius without a gate (ship radii).
local RADIUS = 14
-- The way in: the seconds the eye takes through a gate's ring, and a mouth without a gate takes to open and
-- reach the eye, from how far (its radii).
local IN_GATE_S, IN_OPEN_S, IN_OPEN_FROM = 0.9, 1.3, 70
-- The most times that the way in through a gate takes: a jump that starts far from its gate is in the tunnel by then
-- too.
local IN_GATE_MOST = 3
-- The seconds the tunnel takes to widen behind an opening that is narrower.
local WIDENS_S = 1.5
-- The seconds the old system's light takes to give way to the lane's once the eye is inside.
local LIGHT_S = 1.2
-- The seconds the new system's sky takes to become what lights the ship, behind the walls (`arrive`): the old one goes
-- from walls and hull in the first half of them, the new one comes in the second.
local SKY_TURN_S = 1.2
-- The seconds the mist in the opening takes to clear.
local CLEAR_S = 1.8
-- The share of the lane's light that is left once the mist in the opening has cleared: its star shines through it
-- from then on, and comes to its full light over the whole approach, not at its end.
local LIGHT_OPEN = 0.6
-- The share of the new system's own light, on all of it and in its haze, that comes in while the opening is far off,
-- and how far off that is (tunnel radii) where half of the rest is left: the opening shows only what lies close to the
-- star, which would be all glare.
local STAR_FAR, STAR_HALF = 0.2, 4
-- The optical depth of a tunnel radius of the gas in the tunnel's bends, for a star's own light
-- (include/wormhole_tunnel `kGasDepth * kDirectDepth`).
local GAS_DEPTH = 1.35
-- How much wider the view opens in the middle of the approach (degrees).
local APPROACH_FOV = 9
-- The furthest the eye is held to be off the tunnel's middle (its radii): the walls stay round it.
local MAX_OFF = 0.55
-- The shell the tunnel is drawn on is at least so many ship radii beyond the ship.
local SHELL_BEYOND = 4
-- The renderer's settings the lane turns off while it runs.
local LANE_OFF = { "godRays", "starShadows" }
-- The lane's violet fill, from behind the eye, and its key, near white, from above, one side and a little
-- ahead: one side of the hull lit and the other in shade, so its form reads and its paint shows its own colours.
local FILL = { 1.0, 0.85, 1.7 }
local KEY = { 1.5, 1.5, 1.6 }
-- The light the tunnel's own glow sends along it, until the next star's does.
local AHEAD = { 0.55, 0.65, 1.2 }
-- The scene's share of the sky's light in the lane (`RenderCoreSystem:setAmbientScale`): the hull is lit by the
-- lane's lights instead.
local LANE_AMBIENT = { diffuse = 0.25, reflection = 0.5 }
-- No dust clouds: the lane runs through none of the system's.
local NO_CLOUDS = {}
-- How many of the new system's entities join the drawn scene a frame while it is warmed (`arrive`):
-- their meshes go up and their pipelines are made a few at a time, behind the shell, not all in the
-- frame the opening clears.
local WARM_BATCH = 6
-- Frames the warmed system is drawn whole, behind the shell, before the opening clears: the first frames
-- of its light shafts and star shadows (back on as the warming starts) go there too.
local WARM_SETTLE = 4

-- The systems whose render entities (`drawer`) show the ship under way (`drawTravel`).
local TRAVEL_DRAWN = {
    "Modules.Constructs.Systems.EngineExhaustSystem",
    "Modules.Constructs.Systems.JumpEffectSystem",
}

local WallState = {
    blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true, depthWrite = true,
    depthFunc = Pipelines.SceneDepthFunc,
}
local MistState = {
    blend = BlendMode.PreMultAlpha, cull = CullFace.None, depthTest = true, depthWrite = false,
    depthFunc = Pipelines.SceneDepthFunc,
}

---Has the lane's pipelines made ahead (`RenderCoreSystem:warm`): compiling them as a jump begins was a long
---frame. Called as the game starts up.
function LaneScene.prewarm()
    RenderCoreSystem:warm("opaque", Cache.Shader("farplane", "effect/wormhole_lane"), WallState)
    RenderCoreSystem:warm("alpha", Cache.Shader("farplane", "effect/wormhole_mist"), MistState)
end

-- What draws the walls and the mist, by blend mode, made with the first frame.
local drawn = nil

-- Reused for the values set every frame (the engine copies them).
local ZERO = Vec3f(0, 0, 0)
local velocity = Vec3f(0, 0, 0)
local starLight = Vec3f(0, 0, 0)
local starDir = Vec3f(0, 0, 0)

local function smooth(t) return Math.SmoothStep3(Math.Clamp01(t)) end

---Where the tunnel's middle runs, `s` along the way (include/wormhole_tunnel `tunnelWinds`).
---@param s number
---@return number x
---@return number y
local function winds(s)
    return 0.62 * math.sin(0.1130 * s) + 0.95 * math.sin(0.0517 * s + 1.3),
        0.55 * math.sin(0.0970 * s + 2.1) + 0.90 * math.sin(0.0431 * s)
end

---What the gas in the bends of a stretch of tunnel leaves (1..0) of a light that shines straight through it: the
---shaders' `tunnelClear`, for a star's own light.
---@param s number Where along the way the stretch begins
---@param long number How long it is (tunnel radii)
---@param ax number How far off its middle the light's line is at its beginning, across
---@param ay number the same, up
---@param bx number and at its end, across
---@param by number the same, up
---@return number
local function gasLeaves(s, long, ax, ay, bx, by)
    local hereX, hereY = winds(s)
    local endX, endY = winds(s + long)
    local steps, gas = 12, 0
    for i = 1, steps do
        local k = (i - 0.5) / steps
        local x, y = winds(s + k * long)
        x = ax + (bx - ax) * k - (x - (hereX + (endX - hereX) * k))
        y = ay + (by - ay) * k - (y - (hereY + (endY - hereY) * k))
        local inner = 1 - 0.18 * (1 - math.exp(-0.35 * (1 - k) * long))
        gas = gas + smooth((math.sqrt(x * x + y * y) - inner) / 0.35)
    end
    return math.exp(-gas * long / steps * GAS_DEPTH)
end

local function renderLane(lane)
    return function(_, blendMode)
        if not drawn then
            local function made(name, state)
                local shader = Cache.Shader("farplane", name)
                return { pipeline = Pipelines.get(shader, state), block = shader:blockType("DrawBlock") }
            end
            drawn = { [BlendMode.Disabled] = made("effect/wormhole_lane", WallState),
                [BlendMode.Alpha] = made("effect/wormhole_mist", MistState), box = Mesh.Box(2) }
        end
        local d, noise = drawn[blendMode], RenderCoreSystem:fogNoise()
        if not d or not noise then return end
        if blendMode == BlendMode.Disabled and not lane.ship then lane:lookIn() end
        if not lane.view or (not lane.ship and lane.view.mouth <= 0) then return end
        local pass = Renderer:currentPass()
        pass:setPipeline(d.pipeline)
        pass:setInputs(noise:view(), Samplers.LinearMipRepeat)
        -- The lane's values in the draw block's free slots (include/wormhole_tunnel, `laneNow`):
        -- `vec4 drawUser[7]` is 28 floats in the block's FFI struct, slot i, lane k at i * 4 + k.
        local b, v = pass:alloc(d.block), lane.view
        local u = b.drawUser
        b.mWorldIT[0], b.mWorldIT[1] = lane.rough or 0, lane.pale or 0
        local a, up, ea, star = lane.axis, lane.up, lane.envAxis, lane.star
        local shown = lane:shown()
        u[0], u[1], u[2], u[3] = lane.way, v.ahead, v.asideX, v.asideY
        u[4], u[5], u[6], u[7] = a.x, a.y, a.z, v.offX
        u[8], u[9], u[10], u[11] = up.x, up.y, up.z, v.offY
        u[12], u[13], u[14], u[15] = ea.x, ea.y, ea.z, lane.portalAt and -v.shell or v.shell
        u[16], u[17], u[18] = shown, lane.rush, lane.stir
        u[19] = v.mouth > 0 and lane.width or lane:mistLeft()
        u[20], u[21], u[22], u[23] = star.x * shown, star.y * shown, star.z * shown, star.angle
        u[24], u[27] = v.mouth, lane.share * (lane.portalAt and 1 or 1 - smooth(2 * lane:skyTurn()))
        if v.mouth > 0 then u[25], u[26] = v.mouthX, v.mouthY else u[25], u[26] = v.starX, v.starY end
        -- (The immediate batcher binds a texture of its own over the noise.)
        pass:drawMesh(drawn.box)
    end
end

---Opens a wormhole in the mouth of a gate a ship is drawing near, before it is through: the tunnel shows in the ring,
---behind what stands before it, while the system goes on as ever. It opens whole by itself, however the ship flies, and
---stays so (`setOpen`). `begin` flies on from what it shows; `close` takes it away.
---@param gate { mouth: Position, ring: number, inward: Vec3f, entity: Entity } As `begin`'s, and the gate itself
---@param star number[] The light of the next system's star { r, g, b }
---@param seed number Which stretch of tunnel it is
function LaneScene:openIn(gate, star, seed)
    self:face(gate)
    self:start(star, seed)
end

---Turns the wormhole that shows (`openIn`) to one side.
---@param gate { mouth: Position, ring: number, inward: Vec3f }
function LaneScene:face(gate)
    self.gateIn = gate
    self.axis = Vec3f(-gate.inward.x, -gate.inward.y, -gate.inward.z)
    self.envAxis = Vec3f(self.axis.x, self.axis.y, self.axis.z)
    self.mouthIn, self.radius = gate.mouth, gate.ring
    self.up = Quat.FromLookUp(self.axis, Vec3f(0, 1, 0)):getUp()
end

---What every lane starts with, however it is entered: its star, its stretch of tunnel, and what draws it.
---@param star number[]
---@param seed number
function LaneScene:start(star, seed)
    self.time, self.share = 0, 0
    -- Whether the way in is to be open, how far on it is in opening (0..1), and how wide that makes it.
    self.opens, self.opened, self.width = true, 0, 0
    self.way = seed % 900
    -- Where the way in lies along it, how far the ship is taken along (0..1), and how long the gas has churned.
    self.mouthWay, self.rush, self.stir = self.way, 0, 0
    local a = self.axis
    -- The way the sky the ship left is seen, kept when the lane turns (`arrive`).
    self.envAxis = Vec3f(a.x, a.y, a.z)
    self.star = { x = star[1], y = star[2], z = star[3], angle = 0.006 }
    self.sky = SkyboxEntity(0, renderLane(self))
end

---Whether the wormhole in the gate's mouth (`openIn`) is to be open: it opens or closes by itself, `width` says how far.
---@param open boolean
function LaneScene:setOpen(open)
    self.opens = open
end

---The wormhole in the gate's mouth (`openIn`) as the eye sees it this frame.
function LaneScene:lookIn()
    local now = Engine:getTime()
    local dt = math.min(now - (self.lookedAt or now), 0.1)
    self.lookedAt = now
    self:widen(dt)
    self.stir = self.stir + dt
    local v = self.view or { starX = 0, starY = 0 }
    self.view = v
    local eye = CameraManager:getEye()
    local a, u, m, r = self.axis, self.up, self.mouthIn, self.radius
    local dx, dy, dz = m.x - eye.x, m.y - eye.y, m.z - eye.z
    local rx, ry, rz = u.y * a.z - u.z * a.y, u.z * a.x - u.x * a.z, u.x * a.y - u.y * a.x
    local ux, uy, uz = a.y * rz - a.z * ry, a.z * rx - a.x * rz, a.x * ry - a.y * rx
    v.mouth = self.width > 0.002 and (dx * a.x + dy * a.y + dz * a.z) / r or 0
    v.mouthX, v.mouthY = (dx * rx + dy * ry + dz * rz) / r, (dx * ux + dy * uy + dz * uz) / r
    -- It stands still in the ring, whichever way the eye goes.
    self.way = self.mouthWay - v.mouth
    v.ahead = v.mouth + FAR
    v.asideX, v.asideY, v.offX, v.offY = v.mouthX, v.mouthY, -v.mouthX, -v.mouthY
    v.shell = v.mouth * r + (self.past or 0)
end

---Holds the wormhole that shows (`openIn`) as whoever keeps it open has it now.
---@param radius number How large it is (game units)
---@param width number How wide it stands open (0..1 of that)
function LaneScene:hold(radius, width)
    self.radius, self.held = radius, width
end

---The wormhole's mouth goes on opening, or closing.
---@param dt number
function LaneScene:widen(dt)
    if self.held then
        self.width = self.held
        return
    end
    local step = dt / (self.ship and OPEN_IN_S or OPEN_S)
    self.opened = Math.Clamp01(self.opened + (self.opens and step or -step))
    self.width = smooth(self.opened)
end

---Takes the wormhole in the gate's mouth away (`openIn`): the ship turned from it.
function LaneScene:close()
    if self.sky and Registry:hasEntity(self.sky) then
        Registry:destroyEntity(self.sky, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.sky, self.view = nil, nil
end

---Starts the lane round `ship`; one that is open in a gate's mouth already (`openIn`) is flown into as it is.
---@param ship Entity
---@param job table The jump (`star`: the destination star's light's colour { r, g, b }; `from`, `to`: the systems)
---@param keep table<integer, boolean> The entities the renderer still draws besides the lane's own, once inside
---@param gate { mouth: Position, ring: number, inward: Vec3f }|nil The gate it flies into: its mouth, the
---  radius of the ring round it, and its way into the system the ship leaves; nil: a mouth opens ahead
---@param own { inS: number, wide: number }|nil Through a wormhole of the ship's own: the seconds its eye takes in,
---  and how wide the tunnel is behind the opening (its radii)
function LaneScene:begin(ship, job, keep, gate, own)
    self.keep = keep
    self.inS, self.wide = own and own.inS or IN_GATE_S, own and own.wide or 1
    gate = self.gateIn or gate
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    local rot = rb:getRot()
    local forward, up = rot:getForward(), rot:getUp()
    self.shipRadius = rb:getBoundingRadius()
    if gate then
        -- Out through the gate: the ship's nose is brought round to that way as it flies in.
        self.axis = Vec3f(-gate.inward.x, -gate.inward.y, -gate.inward.z)
        self.mouthIn, self.radius = gate.mouth, gate.ring
        self.turnFrom = Quat(rot.x, rot.y, rot.z, rot.w)
        self.turnTo = Quat.FromLookUp(self.axis, self.up or up)
        up = self.up or self.turnTo:getUp()
        rb:getVelocity(velocity)
        self.speedIn = Vec3f(velocity.x, velocity.y, velocity.z)
    else
        self.axis, self.radius = forward, RADIUS * self.shipRadius
        self.mouthIn, self.turnTo = nil, nil
    end
    self.up, self.isIn = up, false
    self.radiusIn = self.radius
    if not self.sky then self:start(job.star, LaneScene.seedOf(job.from, job.to)) end
    if not gate then self.opened, self.width = 1, 1 end
    self.ship, self.time, self.opens = ship, 0, true
    -- Everything the scene has drawn so far still shows round the way in, in its own light.
    RenderCoreSystem:setOnly(nil)
    self.sceneLights = RenderCoreSystem.directionalLights
    -- The lane's lights (`light` sets them every frame): the fill from behind, the opening's, the key.
    local function lane()
        return { dir = Vec3f(0, 0, 0), color = Vec3f(0, 0, 0), occluders = {}, distance = 1e12, radius = 1e9 }
    end
    self.fill, self.front, self.key = lane(), lane(), lane()
    -- The drive on: the speed effects run on it.
    local drive = ship:get(Constructs.TravelDrive)
    if drive then
        drive:setState("active")
        drive:setCurrentMult(LANE_MULT)
    end
    self.approachAt = nil
    -- A lens set already (photo mode's) is left alone.
    self.ownFov = CameraManager.fovOverride == nil
    GameState.lane = self
    Log.Info("Lane: the ship enters the lane%s", gate and " through a gate" or "")
end

---Which stretch of tunnel leads from the system `from` to `to`.
---@param from integer|nil
---@param to integer|nil
---@return number
function LaneScene.seedOf(from, to)
    return ((from or 0) * 137.3 + (to or 0) * 59.7) % 900
end

---Whether the eye is inside the tunnel: nothing of the system the ship left shows any more.
---@return boolean
function LaneScene:inside()
    return self.isIn
end

---The eye is through the way in: from here the renderer draws the ship and the lane alone. No light shafts or
---star shadows: there is no system round it (and the frames it saves go to building the next one).
function LaneScene:enter()
    self.isIn, self.insideAt = true, self.time
    self:setDrawn(self.keep)
    RenderCoreSystem:setDustFields({})
    self.settings = {}
    for _, name in ipairs(LANE_OFF) do
        self.settings[name] = RenderCoreSystem.settings[name]
        RenderCoreSystem.settings[name] = false
    end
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

---Has the renderer draw the ship's plumes and the jump's moments too: each is a render entity its system makes anew
---once the old system's went.
function LaneScene:drawTravel()
    if not self.only then return end
    for _, name in ipairs(TRAVEL_DRAWN) do
        local drawer = require(name).drawer
        if drawer then self.only[drawer.id] = true end
    end
end

---The renderer's settings the lane turned off (`LANE_OFF`), as they were again.
function LaneScene:restoreSettings()
    for name, value in pairs(self.settings or {}) do RenderCoreSystem.settings[name] = value end
    self.settings = nil
end

---The ship is under way in the lane: the drive engages (the jump's moments start). The gas round it is the tunnel's:
---the drive's own would hide the way ahead.
---Called once the old system is gone, whose teardown clears the effects.
function LaneScene:depart()
    local ship = self.ship
    if not ship or not Registry:hasEntity(ship) then return end
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    JumpEvents:report("depart", ship, rb:getPos(), self.axis, false)
    TravelSheathSystem:forget(ship.id)
end

---The next system is built: the ship is set before the arrival gate, its nose through the gate's mouth
---(the lane turns with it: nothing seen changes), as far from it as the opening will be. The system is then
---warmed (`warmed`): its entities join the drawn scene a few a frame, behind the shell, so that what it takes to
---draw them the first time is spread over frames; `startApproach` then opens the end. From here on the ship moves
---with the opening (`update`).
---@param mouth Position The arrival gate's mouth
---@param radius number The radius of the ring round it (`GateManager:mouthOf`): the opening's rim lies on it
---@param inward Vec3f Unit length: through the mouth, into the system
---@param exit number How far past the mouth the approach ends
---@param speed number How fast the ship leaves the mouth (game units a second)
---@param star { position: Position, radius: number, color: Vec3f }|nil The system's star
function LaneScene:arrive(mouth, radius, inward, exit, speed, star)
    local ship = self.ship
    if not ship or not Registry:hasEntity(ship) then return end
    local rb = ship:get(Physics.RigidBody):getRigidBody()
    local rot = Quat.FromLookUp(inward, Vec3f(0, 1, 0))
    rb:setRot(rot)
    self.axis, self.up = rot:getForward(), rot:getUp()
    self.mouth, self.mouthRadius, self.exit, self.exitSpeed = mouth, radius, exit, speed
    self.realStar = star
    self.arrivedAt = self.time
    self:moveWithOpening()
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
    GateGuideSystem:showHorizons(0)
    Log.Info("Lane: at the arrival gate; warming %d entities of the new system", #queue)
end

---How far the light round the ship has gone over from the old sky's to the new one's (0..1), once it is at the arrival
---gate: the new one is the environment from the middle on.
---@return number
function LaneScene:skyTurn()
    return self.arrivedAt and Math.Clamp01((self.time - self.arrivedAt) / SKY_TURN_S) or 0
end

---Whether the new system has been drawn once, all of it (`arrive`), its sky lights the ship, and the end can open.
---@return boolean
function LaneScene:warmed()
    return self.warmQueue ~= nil and self.warmNext > #self.warmQueue and self.warmSettle <= 0 and self:skyTurn() >= 1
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

---Keeps the sky the ship came from as the scene's environment (what lights the ship and what shines on the
---lane's walls) while the new system is built, though the new system made its own (`newSky`): the new one takes
---its place at the arrival gate, before the end opens (`skyTurn`, `releaseEnvironment`).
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
        require("Shared.Generation.Skybox").Destroy(self.heldSky)
    end
    self.heldSky, self.newSky = nil, nil
end

---The tunnel's end opens onto the new system (after `arrive`): the opening is cut out of the shell, the mist in it
---goes, and what lies inside it is the system itself, the gate's ring its rim; the scene is drawn whole.
function LaneScene:open()
    if self.portalAt or not self.arrivedAt then return end
    self.portalAt = self.time
    RenderCoreSystem:setOnly(nil)
    Log.Info("Lane: the end opens onto the new system")
end

---How far the tunnel's end is in sight (0..1): not at all before the next system is there.
---@return number
function LaneScene:shown()
    return self.approachAt and smooth((self.time - self.approachAt) / SHOW_S) or 0
end

---How much of the mist is left in the opening (1..0).
---@return number
function LaneScene:mistLeft()
    return self.portalAt and 1 - smooth((self.time - self.portalAt) / CLEAR_S) or 1
end

---The renderer as the scene has it: everything drawn, its own fog and settings (the lane's lights are no longer
---set: the scene's systems light it).
function LaneScene:restoreScene()
    RenderCoreSystem:setOnly(nil)
    RenderCoreSystem.spaceHazeOverride = nil
    RenderCoreSystem:setAmbientScale(nil, nil)
    self:restoreSettings()
end

---The next system is ready (and the crossing has lasted long enough): the tunnel's end comes in sight, onto the system
---itself where it has been drawn once (`arrive`), comes up and passes the eye.
function LaneScene:startApproach()
    if self.approachAt then return end
    self.approachAt = self.time
    self:open()
end

---How far the approach is (0..1).
---@return number
function LaneScene:approach()
    return self.approachAt and Math.Clamp01((self.time - self.approachAt) / LaneScene.APPROACH_SECONDS) or 0
end

---Whether the approach is over, the ship out in the new system.
---@return boolean
function LaneScene:approached()
    return self:approach() >= 1
end

---How far the ship trails its eye along the lane, and the eye's way off the ship across it (game units).
---@return Position|nil eye
---@return number back
---@return number x
---@return number y
---@return number apart
function LaneScene:eyeOff()
    local eye = CameraManager:getEye()
    local p, a, u = self.ship:get(Physics.RigidBody):getRigidBody():getPos(), self.axis, self.up
    if not eye then return nil, 0, 0, 0, 0 end
    local ex, ey, ez = eye.x - p.x, eye.y - p.y, eye.z - p.z
    local rx, ry, rz = u.y * a.z - u.z * a.y, u.z * a.x - u.x * a.z, u.x * a.y - u.y * a.x
    local vx, vy, vz = a.y * rz - a.z * ry, a.z * rx - a.x * rz, a.x * ry - a.y * rx
    return eye, -(ex * a.x + ey * a.y + ez * a.z), ex * rx + ey * ry + ez * rz, ex * vx + ey * vy + ez * vz,
        math.sqrt(ex * ex + ey * ey + ez * ez)
end

---The way from the ship to its eye in the lane's frame (across, up, along), of any length; nil without an eye.
---@return number|nil x
---@return number|nil y
---@return number|nil z
function LaneScene:eyeWay()
    local eye, back, x, y, apart = self:eyeOff()
    if not eye or apart <= 0 then return nil end
    return x, y, -back
end

---How far ahead the opening is, or will be (tunnel radii). In the approach it comes nearer at first as fast as
---the walls stream by, and ends as far behind the eye as the ship ends past the mouth, at the ship's speed there.
---@param back number How far the eye is behind the ship (game units)
---@return number
function LaneScene:aheadNow(back)
    if not self.approachAt then return FAR end
    local t, T = self:approach(), LaneScene.APPROACH_SECONDS
    local r = self.mouthRadius or self.radius
    local to = (back - self:exitPast(back)) / r
    local inward, out = -FLOW * T, -(self.exitSpeed or 0) / r * T
    local t2, t3 = t * t, t * t * t
    return (2 * t3 - 3 * t2 + 1) * FAR + (t3 - 2 * t2 + t) * inward + (3 * t2 - 2 * t3) * to + (t3 - t2) * out
end

---How far past the mouth the ship ends (game units): the eye behind it is through too.
---@param back number
---@return number
function LaneScene:exitPast(back)
    local r = self.mouthRadius or self.radius
    return math.max(self.exit or 2 * r, back + 0.35 * r)
end

---Puts the ship at `to`; the camera, which placed itself on the ship this frame already, moves with it.
---@param to Position
function LaneScene:moveShip(to)
    local rb = self.ship:get(Physics.RigidBody):getRigidBody()
    local p = rb:getPos()
    local dx, dy, dz = to.x - p.x, to.y - p.y, to.z - p.z
    rb:setPos(to)
    local view = CameraManager.activeCameraTransform
    if view then
        local c = view:getPos()
        view:setPos(Position(c.x + dx, c.y + dy, c.z + dz))
    end
end

---The ship on its way in through a gate's ring: carried on along its own way, which bends into the gate's, its nose
---coming round, fast enough for the eye behind it to pass the ring in `inS`.
---@param dt number
function LaneScene:flyIn(dt)
    local rb = self.ship:get(Physics.RigidBody):getRigidBody()
    local k = smooth(self.time / self.inS)
    rb:setRot(self.turnFrom:slerp(self.turnTo, k))
    local _, back, _, _, apart = self:eyeOff()
    local a, v = self.axis, self.speedIn
    local own = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    local speed = math.max(own, (math.max(back, apart * 0.5) + 2 * self.shipRadius) / self.inS * 1.4)
    local p = rb:getPos()
    self:moveShip(Position(p.x + (v.x + (a.x * speed - v.x) * k) * dt, p.y + (v.y + (a.y * speed - v.y) * k) * dt,
        p.z + (v.z + (a.z * speed - v.z) * k) * dt))
end

---Once the ship is at the arrival gate, it is where the opening looks to be: the gate's ring as far ahead of the eye.
function LaneScene:moveWithOpening()
    local _, back = self:eyeOff()
    local a, m = self.axis, self.mouth
    local d = self:aheadNow(back) * self.mouthRadius - back
    self:moveShip(Position(m.x - a.x * d, m.y - a.y * d, m.z - a.z * d))
end

---Where the lane's rings and the star are from the eye, for its shaders (`view`).
---@param dt number
function LaneScene:look(dt)
    local v = self.view or { mouth = 0, mouthX = 0, mouthY = 0, starX = 0, starY = 0 }
    -- The tunnel is as wide as the ring it leads to.
    if self.mouthRadius then
        self.radius = self.radius + (self.mouthRadius - self.radius) * (1 - math.exp(-dt / 0.5))
    elseif self.isIn and self.wide ~= 1 then
        -- Behind its opening the tunnel widens.
        self.radius = self.radius + (self.wide * self.radiusIn - self.radius) * (1 - math.exp(-dt / WIDENS_S))
    end
    local eye, back, x, y, apart = self:eyeOff()
    if not eye then return end
    local r = self.radius
    local function limited(ox, oy)
        local l = math.sqrt(ox * ox + oy * oy)
        local f = l > MAX_OFF and MAX_OFF / l or 1
        return ox * f, oy * f
    end
    local offX, offY = limited(x / r, y / r)
    v.ahead = self:aheadNow(back)
    v.asideX, v.asideY = -offX, -offY
    if self.portalAt then
        -- The opening is the gate's ring itself, seen from the eye.
        v.asideX, v.asideY = -x / self.mouthRadius, -y / self.mouthRadius
    end
    v.shell = apart + SHELL_BEYOND * self.shipRadius
    if not self.isIn then self:widen(dt) end
    if self.mouth then v.shell = math.max(v.shell, v.ahead * self.mouthRadius * 0.6) end
    -- The way in.
    v.mouth = 0
    if not self.isIn then
        if self.mouthIn then
            local p = self.ship:get(Physics.RigidBody):getRigidBody():getPos()
            local a, u, m = self.axis, self.up, self.mouthIn
            local sx, sy, sz = p.x - m.x, p.y - m.y, p.z - m.z
            local rx, ry, rz = u.y * a.z - u.z * a.y, u.z * a.x - u.x * a.z, u.x * a.y - u.y * a.x
            local ux, uy, uz = a.y * rz - a.z * ry, a.z * rx - a.x * rz, a.x * ry - a.y * rx
            v.mouth = (back - (sx * a.x + sy * a.y + sz * a.z)) / r
            v.mouthX, v.mouthY = -(sx * rx + sy * ry + sz * rz + x) / r, -(sx * ux + sy * uy + sz * uz + y) / r
            -- The tunnel's middle is the gate's at first, then the ship's.
            self.shiftX, self.shiftY = -v.mouthX - x / r, -v.mouthY - y / r
        else
            v.mouth = IN_OPEN_FROM * (1 - Math.Clamp01(self.time / IN_OPEN_S)) ^ 3
            v.mouthX, v.mouthY = -offX, -offY
        end
        if v.mouth <= 0.01 or self.mouthIn and self.time >= IN_GATE_MOST * self.inS then
            v.mouth = 0
            self:enter()
        else
            -- In the ring's plane, behind the ship once it is through.
            v.ahead = v.ahead + v.mouth
            v.shell = math.max(v.shell, v.mouth * r)
        end
    end
    local fade = 1 - math.exp(-dt / 0.8)
    if self.isIn and self.shiftX then self.shiftX, self.shiftY = self.shiftX * (1 - fade), self.shiftY * (1 - fade) end
    v.offX, v.offY = limited(offX + (self.shiftX or 0), offY + (self.shiftY or 0))
    self:lookAtStar(dt, eye, v)
    self.view = v
end

---The star in the opening: in its middle, till the real one is known, whose place, size and colour it then takes.
---@param dt number
---@param eye Position
---@param v table
function LaneScene:lookAtStar(dt, eye, v)
    local tx, ty = v.asideX / math.max(v.ahead, 1), v.asideY / math.max(v.ahead, 1)
    local real, s = self.realStar, self.star
    if real then
        local a, u, q = self.axis, self.up, real.position
        local dx, dy, dz = q.x - eye.x, q.y - eye.y, q.z - eye.z
        local rx, ry, rz = u.y * a.z - u.z * a.y, u.z * a.x - u.x * a.z, u.x * a.y - u.y * a.x
        local ux, uy, uz = a.y * rz - a.z * ry, a.z * rx - a.x * rz, a.x * ry - a.y * rx
        local along = math.max(dx * a.x + dy * a.y + dz * a.z, 1e-6)
        tx, ty = (dx * rx + dy * ry + dz * rz) / along, (dx * ux + dy * uy + dz * uz) / along
        -- Eased onto it; exactly there by the time the mist clears.
        local k = self.portalAt and 1 or 1 - math.exp(-dt / 0.3)
        s.x, s.y, s.z = s.x + (real.color.x - s.x) * k, s.y + (real.color.y - s.y) * k, s.z + (real.color.z - s.z) * k
        s.angle = s.angle + (math.atan(real.radius / along) - s.angle) * k
        v.starX, v.starY = v.starX + (tx - v.starX) * k, v.starY + (ty - v.starY) * k
    else
        v.starX, v.starY = tx, ty
    end
end

---How much of the next system's star is seen (1..0), for what is drawn over the scene: as far as the end is in sight,
---through the gas in the tunnel's bends (the shaders' `tunnelClear` along the way to it, for its own light).
---@return number
function LaneScene:starSeen()
    local v = self.view
    if not v or v.ahead <= 0 then return 1 end
    return self:shown() * gasLeaves(self.way, v.ahead, v.offX, v.offY,
        v.starX * v.ahead - v.asideX, v.starY * v.ahead - v.asideY)
end

---The entities of the lane itself (its sky), which a jump's sweep keeps.
---@return table<integer, boolean>
function LaneScene:entities()
    local ids = {}
    if self.sky then ids[self.sky.id] = true end
    if self.heldSky then ids[self.heldSky.id] = true end
    return ids
end

---Moves the lane on: its clock, the ship's way, where its rings are, its light, and the drive's speed the effects
---read.
---@param dt number Real seconds
function LaneScene:update(dt)
    self.time = self.time + dt
    if not self.ship or not Registry:hasEntity(self.ship) then return end
    local t = self:approach()
    if self.mouth then self:moveWithOpening() elseif self.mouthIn and self.time < IN_GATE_MOST * self.inS then
        self:flyIn(dt)
    end
    -- The walls stream past once the ship is taken along, and in the approach with the opening, which is one place.
    local before = self.view and self.view.ahead
    self:look(dt)
    self.rush, self.stir = smooth(self.time / RUSH_S), self.stir + dt
    local flow = FLOW * self.rush * dt
    if self.approachAt and before then flow = math.max(before - self.view.ahead, 0) end
    self.mouthWay = self.mouthWay + flow
    self.way = self.mouthWay - (self.view and self.view.mouth or 0)
    if self.ownFov then
        local wide = APPROACH_FOV * math.sin(math.pi * t) ^ 2
        CameraManager:setFovOverride(CameraManager:verticalFov(Config.render.camera.fov + wide))
    end
    self:light(t)
    if not self.isIn and self.mouthIn then
        GateGuideSystem:showHorizons(1 - self.width, self.gateIn and self.gateIn.entity)
    end
    -- Walls and hull show no more of the old sky: the new one's turn.
    if self.heldSky and self:skyTurn() >= 0.5 then self:releaseEnvironment() end
    local drive = self.ship:get(Constructs.TravelDrive)
    if drive then
        drive:setState("active")
        drive:setCurrentMult(LANE_MULT)
        -- The effects read the ship's way and speed from its body; it is held where it is meanwhile.
        local a = self.axis
        velocity.x, velocity.y, velocity.z = a.x * LANE_SPEED, a.y * LANE_SPEED, a.z * LANE_SPEED
        self.ship:get(Physics.RigidBody):getRigidBody():setVelocity(velocity, ZERO)
    end
    self:drawTravel()
    self:warm()
end

---The light: a system's own as the ship leaves it and as it comes out (`share` 0), the lane's between (1): a violet
---fill from behind, one along the lane (the tunnel's own glow, then the next star's, brighter as the opening nears),
---and the key. The first light is the one the space fog scatters: the system's goes out before the lane's comes in, so
---its glow never swings round. As the end opens the system's own light is the first again and its haze is
---back, in their own colours: they grow as the opening nears, whole when the ship is out.
---@param t number How far the approach is (0..1)
function LaneScene:light(t)
    local inIt = self.insideAt and smooth((self.time - self.insideAt) / LIGHT_S) or 0
    local k = math.min(inIt, (LIGHT_OPEN + (1 - LIGHT_OPEN) * self:mistLeft()) * (1 - smooth(t / 0.95)))
    self.share = k
    -- What the scene's own systems set this frame (when they run): theirs, not the lane's list.
    if RenderCoreSystem.directionalLights ~= self.lights then self.sceneLights = RenderCoreSystem.directionalLights end
    if self.arrivedAt == nil and k >= 1 then self.sceneLights = nil end
    local own = tonumber(GameState.render.spaceHaze) or Config.render.spaceLight.haze
    -- How far the new system's own light is in, once the end opens.
    local opened = self.portalAt and self.sceneLights and smooth((self.time - self.portalAt) / (0.5 * SHOW_S)) or 0
    RenderCoreSystem.spaceHazeOverride = own * math.max(1 - k, opened)
    local scale, sky = Config.render.spaceLight.ambientScale, smooth(math.abs(1 - 2 * self:skyTurn()))
    RenderCoreSystem:setAmbientScale(scale.diffuse + (LANE_AMBIENT.diffuse * sky - scale.diffuse) * k,
        scale.reflection + (LANE_AMBIENT.reflection * sky - scale.reflection) * k)
    if k <= 0 then
        if self.sceneLights then RenderCoreSystem:setDirectionalLights(self.sceneLights) end
        return
    end
    if not self.portalAt then
        RenderCoreSystem:setNebulaBlobs({})
        RenderCoreSystem:setDustClouds(NO_CLOUDS)
    end
    local a, u, star = self.axis, self.up, self.star
    local lights = {}
    -- The fill comes from behind the ship and above it, where the camera looks from: the side of the ship
    -- that is seen is lit, and the glow the fog makes of it lies behind the eye.
    local lane, fill = smooth(2 * k - 1), self.fill
    local fx, fy, fz = a.x * 0.6 - u.x * 0.8, a.y * 0.6 - u.y * 0.8, a.z * 0.6 - u.z * 0.8
    local fl = math.max(math.sqrt(fx * fx + fy * fy + fz * fz), 1e-6)
    fill.dir.x, fill.dir.y, fill.dir.z = fx / fl, fy / fl, fz / fl
    fill.color.x, fill.color.y, fill.color.z = FILL[1] * lane, FILL[2] * lane, FILL[3] * lane
    local isSceneFirst = self.sceneLights ~= nil and (self.portalAt ~= nil or k < 0.5)
    local near = STAR_FAR + (1 - STAR_FAR) / (1 + (math.max(self.view.ahead, 0) / STAR_HALF) ^ 2)
    local scene = isSceneFirst and (self.portalAt and opened * near or smooth(1 - 2 * k)) or 0
    if isSceneFirst then
        for i, l in ipairs(self.sceneLights) do
            lights[i] = { dir = l.dir, color = l.color * scene, occluders = l.occluders,
                distance = l.distance, radius = l.radius }
        end
        if lights[1] then Renderer:setStarLight(lights[1].color) end
    else
        starDir.x, starDir.y, starDir.z = -fill.dir.x, -fill.dir.y, -fill.dir.z
        CameraManager:setStarDir(starDir)
        starLight.x, starLight.y, starLight.z = 0.6 * lane, 0.6 * lane, 0.9 * lane
        Renderer:setStarLight(starLight)
    end
    if lane > 0 or not isSceneFirst then lights[#lights + 1] = fill end
    local front, key = self.front, self.key
    -- The light down the lane, which rims the ship's edges: the tunnel's own glow, until the star's own light comes in
    -- through the opening (without a gate to arrive at, its colour stands for that).
    local strength = k * (1.2 + 40 / (1 + self.view.ahead * self.view.ahead * 0.15) * 0.1)
    if self.portalAt then strength = strength * (1 - scene) end
    front.dir.x, front.dir.y, front.dir.z = -a.x, -a.y, -a.z
    local shown = self:shown()
    front.color.x = (AHEAD[1] + (star.x - AHEAD[1]) * shown) * strength
    front.color.y = (AHEAD[2] + (star.y - AHEAD[2]) * shown) * strength
    front.color.z = (AHEAD[3] + (star.z - AHEAD[3]) * shown) * strength
    -- The key, travelling down, to the ship's left and back along the lane.
    local rx, ry, rz = a.y * u.z - a.z * u.y, a.z * u.x - a.x * u.z, a.x * u.y - a.y * u.x
    local kx, ky, kz = -0.7 * u.x - 0.55 * rx - 0.3 * a.x, -0.7 * u.y - 0.55 * ry - 0.3 * a.y,
        -0.7 * u.z - 0.55 * rz - 0.3 * a.z
    local kl = math.max(math.sqrt(kx * kx + ky * ky + kz * kz), 1e-6)
    key.dir.x, key.dir.y, key.dir.z = kx / kl, ky / kl, kz / kl
    key.color.x, key.color.y, key.color.z = KEY[1] * k, KEY[2] * k, KEY[3] * k
    lights[#lights + 1] = front
    lights[#lights + 1] = key
    self.lights = lights
    RenderCoreSystem:setDirectionalLights(lights)
end

---Ends the lane: the renderer draws everything again, the lane's own sky goes, the drive drops out where the ship is
---now (the arrival's streak and shockwave there).
function LaneScene:finish()
    self:restoreScene()
    GateGuideSystem:showHorizons(nil)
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
        -- Its drive's gas gave way to the tunnel's: none is left round it to break up.
        TravelSheathSystem:forget(ship.id)
    end
    if GameState.lane == self then GameState.lane = nil end
    Log.Info("Lane: the ship leaves the lane")
end

return LaneScene

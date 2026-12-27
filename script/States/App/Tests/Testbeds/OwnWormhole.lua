-- Own wormhole testbed: starts a Galaxy game, and in open space before the home system's gate a dreadnought opens a
-- wormhole of its own (`OwnWormholeSystem`). A camera of its own looks on, in three rounds (`ROUNDS`): the open
-- wormhole from in front, the side and behind, the dreadnought half through it, and the point of light it is from far
-- off; then a whole one with a small fleet: the gas gathering, the tear, the open wormhole from nearer and further
-- off, the fleet leaping in, the dreadnought gone, the rim falling shut and what is left of it; then a few of the
-- views on the lowest Volumetric Quality. What breaks, or takes too long, is logged and left for the next picture or
-- round. Checks each step and ends with a failure exit code when a check failed.
--
--   LTHEORY_WORMHOLE_SHOTS   a folder: screenshots of every phase
--   LTHEORY_WORMHOLE_KIND    the ship that opens it (default Dreadnought)
--   LTHEORY_WORMHOLE_ROUNDS  the rounds to play, by name with commas between (default all)
local Scenarios = require('Config.Scenarios')
local UserSettings = require('Shared.UserSettings')
local Registry = require('Core.ECS.Registry')
local Physics = require('Modules.Physics.Components')
local Travel = require('Modules.Travel')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local CameraEntity = require('Modules.Cameras.Entities').Camera
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local OwnWormhole = require('Modules.Travel.Managers.OwnWormhole')
local HullCut = require('Shared.Rendering.HullCut')
local Game = require('States.App.LTheoryRedux')

---@class OwnWormholeTestbed: LimitTheoryRedux
local Testbed = Subclass("OwnWormholeTestbed", Game)

local SHOTS = os.getenv('LTHEORY_WORMHOLE_SHOTS')
local KIND = os.getenv('LTHEORY_WORMHOLE_KIND') or "Dreadnought"
-- Frames the system settles before anything happens, and a view does before its picture.
local SETTLE_FRAMES, VIEW_FRAMES = 150, 20
-- The most seconds each step may take, and how long the gas gathers here.
local STEP_S, GATHER_S = 80, 20
-- The fleet, in the order it goes, and the seconds between two of a group and between two groups of three.
local FLEET = { "Fighter", "Fighter", "Corvette", "Fighter", "Corvette", "Frigate", "Destroyer" }
local APART_S, GROUP_S = 0.5, 1.2

-- Places the camera looks from and at, in the wormhole's frame: along its right, up and forward axes, in its radii.
-- `L`: in lengths of the ship that opens it, whose bow is one of them before it.
local VIEWS = {
    whole = { L = true, { 1.25, 0.42, 1.15 }, { 0, 0, 0.75 } },
    bow = { { 3.2, 1.1, 5.2 }, { 0, 0, 1.2 } },
    chase = { L = true, { 0.16, 0.32, 2.75 }, { 0, 0, 0.6 } },
    bridge = { L = true, { 0, 0.16, 1.30 }, { 0, 0.03, 0 } },
    front = { { 0.9, 0.35, 3.4 }, { 0, 0, 0 } },
    close = { { 0.75, 0.3, 1.15 }, { 0.9, 0.1, 0 } },
    side = { { 4.2, 0.4, 0.5 }, { 0, 0, 0.5 } },
    behind = { { 1.0, 0.5, -3.4 }, { 0, 0, 0 } },
    far = { { 20, 9, 39 }, { 0, 0, 0 } },
    farther = { { 50, 22, 98 }, { 0, 0, 0 } },
    farthest = { { 260, 110, 500 }, { 0, 0, 0 } },
}

-- What happens, in this order: the quality, whether it starts wide open, and what comes after it was looked at open.
local ROUNDS = {
    { name = "key", quality = "high", isOpen = true, after = "last" },
    { name = "full", quality = "high", after = "gathers" },
    { name = "low", quality = "low", after = "closing" },
}

local PLAYED = os.getenv('LTHEORY_WORMHOLE_ROUNDS')
if PLAYED then
    for i = #ROUNDS, 1, -1 do
        if not ("," .. PLAYED .. ","):find("," .. ROUNDS[i].name .. ",", 1, true) then table.remove(ROUNDS, i) end
    end
end

-- What is looked at while the wormhole is held at one moment: its phase, the seconds into it (or a share of the
-- gathering), the view and the picture's name. `key`: only in that round; `low`: on the lowest quality too.
local STILLS = {
    gather = {
        { share = 0.55, view = "whole", name = "01-gathering-whole", low = true },
        { share = 0.55, view = "bow", name = "02-gathering-bow" },
        { share = 0.98, view = "bow", name = "03-gathered-bow", low = true },
        { share = 0.98, view = "bridge", name = "04-gathered-bridge" },
    },
    tear = {
        { at = 0.9, view = "bow", name = "05-tears-early" },
        { at = 1.7, view = "bow", name = "06-tears-half", low = true },
        { at = 1.7, view = "front", name = "07-tears-front" },
    },
    open = {
        { view = "front", name = "open-front", key = true, low = true },
        { view = "side", name = "open-side", key = true, low = true },
        { view = "behind", name = "open-behind", key = true, low = true },
        { view = "farthest", name = "open-farthest", key = true },
        { view = "whole", name = "08-open-whole", low = true },
        { view = "chase", name = "09-open-chase", low = true },
        { view = "bridge", name = "10-open-bridge" },
        { view = "close", name = "12-open-rim", low = true },
        { view = "far", name = "15-open-far" },
        { view = "farther", name = "16-open-farther", low = true },
    },
    close = {
        { at = 1.4, view = "front", name = "24-closes", low = true },
        { at = 2.8, view = "front", name = "25-closes-late" },
        { at = 3.9, view = "front", name = "26-last-glow", low = true },
    },
    trace = {
        { at = 2.5, view = "front", name = "27-trace-fresh" },
        { at = 25, view = "front", name = "28-trace-half-a-minute", low = true },
        { at = 80, view = "front", name = "29-trace-old" },
    },
}

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
Testbed.autostartScenario = scenario
Testbed.autostartSeed = 7

function Testbed:onInit()
    Game.onInit(self)
    self.captureMode = SHOTS ~= nil
end

function Testbed:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("OwnWormhole: saved %s", path)
end

function Testbed:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("OwnWormhole: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("OwnWormhole: FAILED: " .. what, ...)
    end
    return ok
end

function Testbed:finish()
    Log.Info("OwnWormhole: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---A place in a frame, `scale` game units to each of `p`.
---@param frame GatePassageFrame
---@param p number[] Along its right, up and forward axes
---@param scale number
---@return Position
local function placeIn(frame, p, scale)
    local m, r, u, f = frame.mouth, frame.r, frame.u, frame.f
    local a, b, c = p[1] * scale, p[2] * scale, p[3] * scale
    return Position(m.x + r.x * a + u.x * b + f.x * c, m.y + r.y * a + u.y * b + f.y * c,
        m.z + r.z * a + u.z * b + f.z * c)
end

---Looks from one of `VIEWS`.
---@param name string
function Testbed:look(name)
    if not self.camera then
        self.camera = CameraEntity()
        CameraManager:registerCamera("OwnWormhole", self.camera)
    end
    local view, wormhole = VIEWS[name], self.wormhole
    local scale = view.L and 2 * wormhole.half or wormhole.frame.radius
    local from, to = placeIn(wormhole.frame, view[1], scale), placeIn(wormhole.frame, view[2], scale)
    local transform = self.camera:get(Physics.Transform)
    transform:setPos(from)
    transform:setRot(Quat.FromLookUp(Vec3f(to.x - from.x, to.y - from.y, to.z - from.z):normalize(), wormhole.frame.u))
    self:holdCamera()
end

---Keeps looking through the scene's own camera: the player's own keys and ship may take it away.
function Testbed:holdCamera()
    if self.camera and CameraManager:getActiveCameraEntity() ~= self.camera then
        CameraManager:setActiveCamera("OwnWormhole")
    end
end

---Has the volumes drawn on a quality.
---@param name string
function Testbed:setQuality(name)
    for i, quality in ipairs(UserSettings.volumeQualities) do
        if quality.quality == name then GameState.render.volumeQuality = i end
    end
end

---@param name string
function Testbed:take(name)
    if SHOTS then self.shot = string.format("%s/%s-%s.png", SHOTS, self.round.name, name) end
end

---Starts a step.
---@param step string
function Testbed:go(step)
    self.step, self.stepAt, self.frames, self.still, self.viewed = step, Engine:getTime(), 0, 1, 0
end

---Whether a still belongs to the round that runs.
---@param still table
---@return boolean
function Testbed:isWanted(still)
    local round = self.round.name
    if round == "low" then return still.low == true end
    return (still.key == true) == (round == "key")
end

---Goes through the stills of a phase, the wormhole held at each one's moment.
---@param phase string
---@return boolean done
function Testbed:stills(phase)
    local list, wormhole = STILLS[phase], self.wormhole
    while list[self.still] and not self:isWanted(list[self.still]) do self.still = self.still + 1 end
    local still = list[self.still]
    if not still then return true end
    if self.viewed == 0 then
        if wormhole.phase ~= phase then
            if not self:check(phase == "tear" or phase == "open" or phase == "trace", "it is in %s (%s)", phase,
                wormhole.phase) then return true end
            wormhole:go(phase)
        end
        self:look(still.view)
    end
    wormhole.at = still.share and still.share * wormhole.gatherS or still.at or 0
    self.viewed = self.viewed + 1
    if self.viewed < VIEW_FRAMES then return false end
    self:take(still.name)
    self.still, self.viewed = self.still + 1, 0
    return false
end

---Places a ship in a frame (its radii), its bow toward it.
---@param kind string
---@param p number[]
---@param frame GatePassageFrame|nil The wormhole's
---@return Entity
function Testbed:ship(kind, p, frame)
    frame = frame or self.wormhole.frame
    local ship = SpawnerSystem:spawnAgent({ kind = kind, position = placeIn(frame, p, frame.radius),
        owner = PlayerManager:getPlayer(), economy = false })
    local body = ship:get(Physics.RigidBody):getRigidBody()
    body:setRot(Quat.FromLookUp(Vec3f(-frame.f.x, -frame.f.y, -frame.f.z), frame.u))
    self.ships[#self.ships + 1] = ship
    return ship
end

---Goes on to the next round, or ends after the last one. What the round before left behind goes.
---@param why string|nil Why the one before could not go on
function Testbed:nextRound(why)
    if why then self:check(false, "round %s: %s", self.round and self.round.name or "none", why) end
    Travel.OwnWormholeSystem:clear()
    for _, ship in ipairs(self.ships or {}) do
        if Registry:hasEntity(ship) then
            local passage = Travel.PassageSystem.passages[ship.id]
            if passage then Travel.PassageSystem:finish(passage) end
            Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    self.ships, self.fleet, self.asked, self.wormhole = {}, {}, {}, nil
    self.leapt, self.sinks, self.gone, self.halfView, self.breaks = nil, nil, nil, 1, 0
    self.roundAt = (self.roundAt or 0) + 1
    self.round = ROUNDS[self.roundAt]
    if not self.round then return self:finish() end
    Log.Info("OwnWormhole: round %s", self.round.name)
    self:setQuality(self.round.quality)
    self.holder = self:ship(KIND, { 0, 0, 0 }, self.place)
    self:go("begin")
end

Testbed.steps = {}

function Testbed.steps:settle()
    if self.frames < SETTLE_FRAMES then return end
    local _, gate = next(self.gates or {})
    if not self:check(gate ~= nil, "the home system has a gate") then return self:finish() end
    self.hudHidden = true
    self:setQuality("high")
    local mouth, radius, f, r = Travel.GateManager:frameOf(gate)
    local place = Position(mouth.x + f.x * 260 * radius + r.x * 90 * radius, mouth.y + 40 * radius,
        mouth.z + f.z * 260 * radius + r.z * 90 * radius)
    self:placeShip(self.playerShip, Position(place.x + r.x * 40, place.y, place.z + r.z * 40), Vec3f(1, 0, 0), 0)
    -- Where the ship that opens it stands, its bow away from the gate.
    self.place = { mouth = place, radius = radius, f = Vec3f(-f.x, 0, -f.z):normalize(),
        r = Vec3f(-r.x, 0, -r.z):normalize(), u = Vec3f(0, 1, 0) }
    self:nextRound()
end

function Testbed.steps:begin()
    if self.frames < 30 then return end
    self.wormhole = Travel.OwnWormholeSystem:open(self.holder, { gatherS = GATHER_S, seed = 11 })
    if not self.wormhole then return self:nextRound("the ship opens no wormhole") end
    local w, metre = self.wormhole, 1e-4
    self:check(w.frame.radius * 0.85 >= w.side, "it is wide enough for it: %.0f m across for a ship %.0f m long",
        2 * w.frame.radius / metre, 2 * w.half / metre)
    if self.round.isOpen then
        w.gathered, w.torn = 1, 1
        w:go("open")
        return self:go("open")
    end
    self:go("gather")
end

function Testbed.steps:gather()
    if not self:stills("gather") then return end
    self:go("tear")
end

function Testbed.steps:tear()
    if not self:stills("tear") then return end
    self.wormhole.torn = 1
    self:go("open")
end

function Testbed.steps:open()
    if not self:stills("open") then return end
    self.sent, self.through, self.nextAt = 0, 0, 0
    self:look("whole")
    if self.round.after == "closing" then
        self:look("front")
        Travel.OwnWormholeSystem:close(self.wormhole)
    end
    self:go(self.round.after)
end

-- The fleet takes its places before the opening, a ship every other frame.
function Testbed.steps:gathers()
    local n = #self.fleet
    if n < #FLEET then
        if self.frames % 2 == 0 then
            local row = math.floor(n / 3)
            local side = n % 2 == 0 and 1 or -1
            self.fleet[n + 1] = self:ship(FLEET[n + 1],
                { side * (0.95 + 0.25 * (n % 3)), 0.25 * (n % 3) - 0.1, 2.4 + 1.1 * row })
        end
        return
    end
    if self.frames < 2 * #FLEET + 40 then return end
    if self.frames == 2 * #FLEET + 40 then return self:take("18-the-fleet-waits") end
    -- (The picture is saved after the step that asked for it: the camera moves on in the next one.)
    self:look("bow")
    self:go("fleet")
end

function Testbed.steps:fleet()
    local now = Travel.PassageSystem.time
    if self.sent < #FLEET and now >= self.nextAt then
        self.sent = self.sent + 1
        self.asked[self.sent] = true
        self.nextAt = now + (self.sent % 3 == 0 and GROUP_S or APART_S)
    end
    local flying, cut = 0, 0
    for i = 1, self.sent do
        local ship = self.fleet[i]
        if ship and Registry:hasEntity(ship) then
            local flies = Travel.OwnWormholeSystem:send(ship, self.wormhole, function()
                self.through = self.through + 1
                Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end)
            if flies then flying = flying + 1 end
            local plane = HullCut.of(ship.id)
            if plane and plane.gone > 0.1 and plane.gone < 0.8 then cut = cut + 1 end
        end
    end
    if not self.leapt and flying >= 2 and self.through == 0 then
        self.leapt = self.frames
    end
    if self.leapt and self.frames == self.leapt + 35 then self:take("19-the-fleet-leaps") end
    if cut > 0 and self.through >= 2 and not self.sinks then
        self.sinks = true
        self:take("20-the-fleet-goes-in")
    end
    if self.through < #FLEET then return end
    self:check(true, "all %d of the fleet are through after %.1f s", self.through, Engine:getTime() - self.stepAt)
    self:look("whole")
    self:go("last")
end

function Testbed.steps:last()
    local ship = self.holder
    if not Registry:hasEntity(ship) then
        self:check(Engine:getTime() - self.stepAt < 40, "the %s is through after %.1f s", KIND,
            Engine:getTime() - self.stepAt)
        -- (The next round shows how it closes.)
        if self.round.name == "key" then return self:nextRound() end
        self:look("front")
        return self:go("closing")
    end
    Travel.OwnWormholeSystem:send(ship, self.wormhole, function()
        Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
        Travel.OwnWormholeSystem:close(self.wormhole)
    end)
    local passage = Travel.PassageSystem.passages[ship.id]
    if not passage then return end
    if not self.gone and passage.at > 0.5 * passage.glide then
        self.gone = 1
        return self:take("21-the-dreadnought-goes")
    end
    if passage.at < passage.glide + 1.1 * passage.half / passage.speed then return end
    -- Held as far as the plane through its middle, and seen from three sides.
    local views = self.round.name == "key" and { "whole", "side", "behind", "chase" } or {}
    if self.halfView > #views then return end
    passage.at = passage.glide + 1.1 * passage.half / passage.speed
    if self.viewed == 0 then self:look(views[self.halfView]) end
    self.viewed = self.viewed + 1
    if self.viewed < VIEW_FRAMES then return end
    self:take("22-half-through-" .. views[self.halfView])
    self.halfView, self.viewed = self.halfView + 1, 0
end

function Testbed.steps:closing()
    if self.wormhole.phase ~= "close" then return end
    self:check(Engine:getTime() - self.stepAt < 5, "nothing holds it: it closes")
    self:go("close")
end

function Testbed.steps:close()
    if not self:stills("close") then return end
    self:go("trace")
end

function Testbed.steps:trace()
    if not self:stills("trace") then return end
    self.wormhole.at = OwnWormhole.TRACE_S
    self:go("over")
end

function Testbed.steps:over()
    if #Travel.OwnWormholeSystem.all > 0 then return end
    self:check(self.wormhole.lane == nil, "nothing is left of it")
    self:nextRound()
end

function Testbed:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    if not self.step then self:go("settle") end
    self.frames = self.frames + 1
    self:holdCamera()
    if self.shot then return end
    if Engine:getTime() - self.stepAt > STEP_S then
        local why = string.format("%s takes over %d s", self.step, STEP_S)
        if self.step ~= "settle" then return self:nextRound(why) end
        self:check(false, "%s", why)
        return self:finish()
    end
    local ok, err = pcall(Testbed.steps[self.step], self)
    if ok then return end
    if self.step == "settle" then
        self:check(false, "settle: %s", tostring(err))
        return self:finish()
    end
    -- One picture that breaks must not take the others with it.
    self.breaks = self.breaks + 1
    self:check(false, "%s, picture %d: %s", self.step, self.still, tostring(err))
    if STILLS[self.step] and self.breaks < 20 then
        self.still, self.viewed = self.still + 1, 0
    else
        self:nextRound()
    end
end

return Testbed

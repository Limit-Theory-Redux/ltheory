-- Travels between star systems in a running game (`LimitTheoryRedux:switchSystem`) and checks the
-- game survives it whole: starts the Galaxy scenario with its economy, runs it a while, jumps to a
-- linked system, runs there, and jumps back. After each jump: it ended well, the player is in the
-- system asked for, in the same ship, at rest at the system's edge on the side it came from; the old
-- system left nothing behind (`sweepSystem`: not its signals, and the player's missions are kept); no
-- frame of the jump took too long; the player knows the system they came to, and its signals are
-- placed. Back in the first system, the entities and the Lua heap are about where they were on the
-- first visit.
--
--   LTHEORY_SWITCH_FRAMES   frames to run in each system before jumping on (default 120)
--   LTHEORY_SWITCH_SHOTS    a folder: screenshots of the first jump's overlay (2.5 s and 6 s into it)
--   LTHEORY_SWITCH_CAMERA   the camera mode the jumps are flown in (an Enums.CameraMode number)
--   LTHEORY_SWITCH_ONE      1: quit after the first jump's arrival
--                           and of the arrival
local Scenarios = require('Config.Scenarios')
local Registry  = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local GateManager = require('Modules.Travel.Managers.GateManager')
local Discovery = require('Modules.Discovery')
local Level = require('Shared.Definitions.DiscoveryDefs').Level
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local Items = require('Shared.Registries.Items')
local Game      = require('States.App.LTheoryRedux')

---@class SystemSwitchTest: LimitTheoryRedux
local SystemSwitchTest = Subclass("SystemSwitchTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_SWITCH_FRAMES')) or 120
local SHOTS = os.getenv('LTHEORY_SWITCH_SHOTS')
-- Quit after the first jump's overlay shots (for working on the lane's look).
local LANE_ONLY = os.getenv('LTHEORY_SWITCH_LANE_ONLY') == '1'
-- Seconds into the first jump its overlay is shot.
local SHOT_TIMES = { 2.5, 6 }
-- The longest a frame of a jump may take, in milliseconds (as a new game's, `NewGameTest`).
local LONGEST_FRAME_MS = 500
-- How far the entities and the Lua heap may be off their first visit's, back in the first system.
local RETURN_TOLERANCE = 0.25

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
-- Discovery on: the jump leaves the old system's signals and finds the new one's.
scenario.knowledge = "home"
SystemSwitchTest.autostartScenario = scenario
SystemSwitchTest.autostartSeed = 7

--- The shots through the lane's portal (`LaneScene:portal`): as it opens, in the approach and in the
--- plunge: sets `shot` when one is due.
function SystemSwitchTest:portalShot()
    local lane, job = self.lane, self.jumpJob
    if not lane or not lane.portalAt then return end
    self.portalShots = self.portalShots or {}
    local due
    if not self.portalShots[1] and lane.time - lane.portalAt >= 0.3 then due = 1
    elseif not self.portalShots[2] and lane.approachAt and lane.time - lane.approachAt >= 1.5 then due = 2
    elseif not self.portalShots[3] and job.exitAt and Engine:getTime() - job.exitAt >= 0.35 then due = 3
    end
    if not due then return end
    self.portalShots[due] = true
    self.shot = format("%s/portal-%d.png", SHOTS, due)
end

function SystemSwitchTest:onInit()
    Game.onInit(self)
    -- Screenshots are saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then self.captureMode = true end
end

function SystemSwitchTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    -- The test's own capture (reading the frame back, writing it out) is not the jump's frame.
    self.lastFrame = Engine:getTime()
    -- Where the view is, for a shot that looks wrong: the eye's distance from the ship and the view's width.
    local CameraManager = require('Modules.Cameras.Managers.CameraManager')
    local eye, apart = CameraManager:getEye(), -1
    if eye and self.playerShip then
        local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        apart = math.sqrt((p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2)
    end
    Log.Info("SystemSwitchTest: saved %s (eye %.4f from the ship, fov %.1f, %s)", path, apart, CameraManager:getFov(),
        tostring(CameraManager:getActiveCameraName()))
end

function SystemSwitchTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SystemSwitchTest: FAILED: " .. what, ...)
    end
end

function SystemSwitchTest:finish()
    Log.Info("SystemSwitchTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function entityCount()
    local n = 0
    for _ in pairs(Registry.entities) do n = n + 1 end
    return n
end

local function heapKb()
    collectgarbage("collect")
    collectgarbage("collect")
    return collectgarbage("count")
end

---What a system looks like when the player is settled in it.
function SystemSwitchTest:measure()
    return { system = self.galaxySystem, entities = entityCount(), heap = heapKb(),
        stations = #SpawnerSystem:getStations() }
end

---Cargo taken on in the system (a stack younger than it): the ship carries it through the jump.
function SystemSwitchTest:loadCargo()
    local inventory = self.playerShip:get(Economy.Inventory)
    if not inventory then return end
    for id = 1, Items:getItemCount() do
        local def = Items:getDefinition(id)
        if def and def.group ~= "Virtual" and InventoryManager:getRoomFor(inventory, id) >= 3 then
            local before = InventoryManager:count(inventory, id)
            if InventoryManager:add(inventory, id, 3) then
                self.cargo = { id = id, count = before + 3 }
                return
            end
        end
    end
end

---The cargo loaded before the jump is still aboard and counts.
function SystemSwitchTest:checkCargo()
    if not self.cargo then return end
    local inventory = self.playerShip:get(Economy.Inventory)
    local ok, count = pcall(InventoryManager.count, InventoryManager, inventory, self.cargo.id)
    self:check(ok and count == self.cargo.count, "the cargo taken on before the jump is aboard (%s of %d)", tostring(count), self.cargo.count)
    local listed, cargo = pcall(PlayerManager.cargo, PlayerManager)
    self:check(listed and cargo[self.cargo.id] == self.cargo.count, "and the player's cargo lists it (%s)", tostring(listed and cargo[self.cargo.id] or cargo))
end

function SystemSwitchTest:jump(to)
    self.shipId = self.playerShip.id
    self:loadCargo()
    self.longest = 0
    -- The camera the jump is flown in (an `Enums.CameraMode`), when working on how each mode sees it.
    local mode = tonumber(os.getenv('LTHEORY_SWITCH_CAMERA'))
    if mode and self.player then self.player:setMode(mode) end
    local ok, why = self:switchSystem(to)
    self:check(ok, "the jump to system %d starts (%s)", to, tostring(why))
    if not ok then return self:finish() end
    -- The game forgets its job once it is done (`updateSaveJobs`): the test keeps it.
    self.jumpJob = self.loadJob
    self.jumpStart, self.shotsTaken = Engine:getTime(), 0
    -- The test's own measuring (full collections) is not the jump's frame.
    self.lastFrame = Engine:getTime()
    self.jumps = (self.jumps or 0) + 1
    self.phase, self.target, self.from = "jumping", to, self.galaxySystem
end

function SystemSwitchTest:checkArrival()
    local job = self.jumpJob
    self:check(job.ok == true, "the jump ended well (%s)", tostring(job.error))
    self:check(self.galaxySystem == self.target, "the player is in system %d (%s)", self.target, tostring(self.galaxySystem))
    self:check(self.playerShip ~= nil and self.playerShip.id == self.shipId and Registry:hasEntity(self.playerShip),
        "the player flies the same ship")
    self:check(self.lastSystemSweep == 0, "the old system left nothing behind (%s)", tostring(self.lastSystemSweep))
    self:checkCargo()
    self:check(self.longest < LONGEST_FRAME_MS, "no frame of the jump took %d ms or more (%.0f)", LONGEST_FRAME_MS, self.longest)
    local Knowledge = Discovery.Knowledge
    self:check(Knowledge:levelOf("system", self.target) >= Level.Located, "the player knows system %d", self.target)
    self:check(Knowledge.signalsPlaced, "its signals are placed")
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local pos = body:getPos()
    local gate = self.gates and self.gates[self.from]
    local radius
    if gate then
        -- Out of the mouth of the gate back to where it came from, in front of it.
        local mouth, mouthR = GateManager:mouthOf(gate)
        local off = math.sqrt((pos.x - mouth.x) ^ 2 + (pos.y - mouth.y) ^ 2 + (pos.z - mouth.z) ^ 2)
        radius = math.sqrt(mouth.x ^ 2 + mouth.y ^ 2 + mouth.z ^ 2)
        self:check(off < mouthR * 3, "the ship came out of the gate to system %d (%.0f from its mouth, %.0f across)",
            self.from, off, mouthR)
    else
        local edge = self:systemEdgeToward(self.from)
        local off = math.sqrt((pos.x - edge.x) ^ 2 + (pos.y - edge.y) ^ 2 + (pos.z - edge.z) ^ 2)
        radius = math.sqrt(edge.x ^ 2 + edge.y ^ 2 + edge.z ^ 2)
        self:check(off < 1e-3 * math.max(1, radius), "the ship came out at the edge toward system %d (%.0f off)", self.from, off)
    end
    local gates = 0
    for _ in pairs(self.gates or {}) do gates = gates + 1 end
    Log.Info("SystemSwitchTest: %d gates in system %d (%s back to %d)", gates, self.galaxySystem,
        gate and "one" or "none", self.from)
    local v = Vec3f()
    body:getVelocity(v)
    local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    Log.Info("SystemSwitchTest: in system %d after %.0f ms frames at most; %d stations, %d entities, ship %.0f from the centre, speed %.2f",
        self.galaxySystem, self.longest, #SpawnerSystem:getStations(), entityCount(), radius, speed)
end

function SystemSwitchTest:onInput(data)
    local now = Engine:getTime()
    local frameMs = self.lastFrame and (now - self.lastFrame) * 1000 or 0
    self.lastFrame = now
    Game.onInput(self, data)

    if self.phase == "jumping" then
        self.longest = math.max(self.longest, frameMs)
        if frameMs >= 250 then
            Log.Info("SystemSwitchTest: a frame of %.0f ms after '%s'", frameMs, tostring(self.lastLabel))
        end
        self.lastLabel = self.jumpJob.label
        local into = now - self.jumpStart
        -- A probe of the lane's look: before the last shot, the drive's effects off.
        if LANE_ONLY and os.getenv('LTHEORY_SWITCH_PROBE') == '1' and into >= 5 and not self.probed then
            self.probed = true
            require('Modules.Rendering.Systems.SpeedFeelSystem'):disable()
            local drive = self.playerShip:get(require('Modules.Constructs.Components').TravelDrive)
            if drive then drive:setState("idle") end
            if self.lane then self.lane.update = function() end end
            Log.Info("SystemSwitchTest: probe: the drive's effects off")
        end
        if SHOTS and self.jumps == 1 and SHOT_TIMES[self.shotsTaken + 1] and into >= SHOT_TIMES[self.shotsTaken + 1] then
            self.shotsTaken = self.shotsTaken + 1
            self.shot = format("%s/transit-%d.png", SHOTS, self.shotsTaken)
            -- The lane's buffers in the last shot, when working on its look.
            if LANE_ONLY and not SHOT_TIMES[self.shotsTaken + 1] and os.getenv('LTHEORY_SWITCH_BUFFERS') == '1' then
                require('Modules.Rendering.Systems.RenderCoreSystem').settings.showBuffers = true
            end
        elseif SHOTS and LANE_ONLY and not SHOT_TIMES[self.shotsTaken + 1] and not self.shot then
            return self:quit(Core.ExitCode.Success)
        end
        if SHOTS and self.jumps == 1 and not self.shot then self:portalShot() end
        if self.jumpJob.done then
            self:checkArrival()
            self.phase, self.frames = self.target == self.home and "back" or "away", 0
        end
        return
    end
    if not self.playerShip or self.historyTimelapse or (self.loadJob and not self.loadJob.done) then return end
    self.frames = (self.frames or 0) + 1
    if SHOTS and self.phase == "away" and self.frames == 15 then self.shot = SHOTS .. "/arrival-1.png" end
    if SHOTS and self.phase == "away" and self.frames == 90 then self.shot = SHOTS .. "/arrival-2.png" end
    -- Only the first jump, when working on how it looks.
    if os.getenv('LTHEORY_SWITCH_ONE') == '1' and self.phase == "away" and self.frames == 100 then
        return self:quit(Core.ExitCode.Success)
    end
    if self.frames < FRAMES then return end

    if not self.phase then
        self.home = self.galaxySystem
        self.first = self:measure()
        local links = self.galaxy.systems[self.home].links
        Log.Info("SystemSwitchTest: home system %d: %d stations, %d entities, %.0f kB of Lua; %d links",
            self.home, self.first.stations, self.first.entities, self.first.heap, #links)
        self:check(#links > 0, "the home system has links")
        if #links == 0 then return self:finish() end
        self:jump(links[1])
    elseif self.phase == "away" then
        self:jump(self.home)
    elseif self.phase == "back" then
        local again = self:measure()
        Log.Info("SystemSwitchTest: back home: %d stations, %d entities (%d the first time), %.0f kB of Lua (%.0f)",
            again.stations, again.entities, self.first.entities, again.heap, self.first.heap)
        self:check(math.abs(again.entities - self.first.entities) <= RETURN_TOLERANCE * self.first.entities,
            "back home, about as many entities as the first time (%d, %d)", again.entities, self.first.entities)
        self:check(again.heap <= (1 + RETURN_TOLERANCE) * self.first.heap,
            "back home, the Lua heap is about as large as the first time (%.0f kB, %.0f kB)", again.heap, self.first.heap)
        self:finish()
    end
end

return SystemSwitchTest

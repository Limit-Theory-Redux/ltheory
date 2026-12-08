-- Travels between star systems in a running game (`LimitTheoryRedux:switchSystem`) and checks the
-- game survives it whole: starts the Galaxy scenario with its economy, runs it a while, jumps to a
-- linked system, runs there, and jumps back. After each jump: it ended well, the player is in the
-- system asked for, in the same ship, at rest at the system's edge on the side it came from; the old
-- system left nothing behind (`sweepSystem`); no frame of the jump took too long. Back in the first
-- system, the entities and the Lua heap are about where they were on the first visit.
--
--   LTHEORY_SWITCH_FRAMES   frames to run in each system before jumping on (default 120)
--   LTHEORY_SWITCH_SHOTS    a folder: screenshots of the first jump's overlay (2.5 s and 6 s into it)
--                           and of the arrival
local Scenarios = require('Config.Scenarios')
local Registry  = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local Game      = require('States.App.LTheoryRedux')

---@class SystemSwitchTest: LimitTheoryRedux
local SystemSwitchTest = Subclass("SystemSwitchTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_SWITCH_FRAMES')) or 120
local SHOTS = os.getenv('LTHEORY_SWITCH_SHOTS')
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
SystemSwitchTest.autostartScenario = scenario
SystemSwitchTest.autostartSeed = 7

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
    Log.Info("SystemSwitchTest: saved %s", path)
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

function SystemSwitchTest:jump(to)
    self.shipId = self.playerShip.id
    self.longest = 0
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
    self:check(self.longest < LONGEST_FRAME_MS, "no frame of the jump took %d ms or more (%.0f)", LONGEST_FRAME_MS, self.longest)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local edge = self:systemEdgeToward(self.from)
    local pos = body:getPos()
    local off = math.sqrt((pos.x - edge.x) ^ 2 + (pos.y - edge.y) ^ 2 + (pos.z - edge.z) ^ 2)
    local radius = math.sqrt(edge.x ^ 2 + edge.y ^ 2 + edge.z ^ 2)
    self:check(off < 1e-3 * math.max(1, radius), "the ship came out at the edge toward system %d (%.0f off)", self.from, off)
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
        if SHOTS and self.jumps == 1 and SHOT_TIMES[self.shotsTaken + 1] and into >= SHOT_TIMES[self.shotsTaken + 1] then
            self.shotsTaken = self.shotsTaken + 1
            self.shot = format("%s/transit-%d.png", SHOTS, self.shotsTaken)
        end
        if self.jumpJob.done then
            self:checkArrival()
            self.phase, self.frames = self.target == self.home and "back" or "away", 0
        end
        return
    end
    if not self.playerShip or self.historyTimelapse or (self.loadJob and not self.loadJob.done) then return end
    self.frames = (self.frames or 0) + 1
    if SHOTS and self.phase == "away" and self.frames == 30 then self.shot = SHOTS .. "/arrival.png" end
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

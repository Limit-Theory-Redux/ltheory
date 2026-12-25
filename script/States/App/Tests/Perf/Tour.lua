-- A benchmark: a tour of the game's heaviest places, run hands-off in about ten minutes, with a
-- report of how smoothly each leg ran and what it used. It starts a New Game from the main menu (its
-- loading is the first leg); then the ship is put at the start of each leg in turn and flies it:
-- along an asteroid belt's band into a rubble pocket, through a nebula cloud, through a battle whose
-- ships blow up as the ship passes, in to a station crowded with ships, and through a gate (the
-- autopilot flies to it) into the next star system, where it flies through an ion storm and past a
-- planet (from far out, from mid height and low over its ground or sea); the game is saved and
-- loaded, the galaxy map opened, and the tour ends with the autopilot docking at a shipyard, going
-- through its screens. A leg that can't run in the system it is in (no belt there,
-- say) is skipped and the report says why; a leg that takes too long is cut short. `Perf/Showcase`
-- flies the same places as one continuous journey, the autopilot taking the ship from each to the next.
--
--   ltr Perf/Tour
--
-- The report (`Perf/Tour/Report`) gives each leg's frame times (median, 95th and 99th percentile,
-- worst), the render thread's and the GPU's times, its hitches and what caused them (the hitch
-- recorder), the memory at its start and end (the process's, the Lua heap's, entities, textures) and
-- the world at its end; it goes to tour/ in the game's files folder, and its summary to the log.
--
-- Partway through a leg that stays in one place, a cost capture (`CostCapture`) lists what its frames go
-- to: each system on the main thread, each render pass and material on the GPU. The simulation is held
-- and the frames are slow while the GPU's passes are timed one by one; those frames are left out of the
-- leg's times and hitches.
--
-- The galaxy is the same in every run (its seed, and New Game's settings as the game ships them), and
-- the game's seed seeds the systems' generators (`SimRandom`). The simulation runs on the frames' own
-- times, as in play, so the ship flies at the same speed at any frame rate and a leg's simulated
-- seconds take as long on any machine. With LTHEORY_TOUR_FIXED_STEP=1 it runs at a fixed step instead
-- (`Application.fixedSimStepS`: a slow machine runs the tour slower, not differently), and the report
-- lists a checksum of the bodies' state each second of simulated time; given an earlier report of
-- such a run, it names the first checksum the two runs differ at, where they stopped being the same.
--
-- Environment (all optional):
--   LTHEORY_TOUR_SEED=<n>        the galaxy's seed (default 7)
--   LTHEORY_TOUR_LEGS=a,b,...    only these legs (the report's names; the start always runs; in the
--                                showcase, each with its trip)
--   LTHEORY_TOUR_SHIPS=<n>       fighters a side in the battle (default 40)
--   LTHEORY_TOUR_CROWD=<n>       ships added round the crowded station (default 300)
--   LTHEORY_TOUR_COSTS=0         no cost captures (below)
--   LTHEORY_TOUR_REPORT=<path>   the report's file (default tour/tour-<seed>-<time>.md in the files folder)
--   LTHEORY_TOUR_FIXED_STEP=1    a fixed step of 1/60 s, with checksums to compare runs by
--   LTHEORY_TOUR_COMPARE=<path>  an earlier fixed-step report to compare the checksums with
--   LTHEORY_TOUR_DIGEST=1|<path> also the run condensed into JSON (`Perf/Tour/Digest`): beside the
--                                report with 1, else at the path given
--   LTHEORY_TOUR_LABEL=<text>    the digest's label for the run (what changed, say)
local HitchRecorder     = require("Shared.Tools.HitchRecorder")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
-- The hitch recorder names each hitch's cause in the report; it goes on as early as the tour can
-- turn it on, before the game's systems this file loads.
if not HitchRecorder.enabled then
    HitchRecorder:enable()
    SubscriberProfile:refresh()
end
local Scenarios    = require("Config.Scenarios")
local Flights      = require("States.App.Tests.Perf.Tour.Flights")
local Stops        = require("States.App.Tests.Perf.Tour.Stops")
local PlanetFlight = require("States.App.Tests.Perf.Tour.PlanetFlight")
local Trip         = require("States.App.Tests.Perf.Tour.Trip")
local Progress     = require("States.App.Tests.Perf.Tour.Progress")
local PerfPanel    = require("Shared.Tools.PerfPanel")
local CostCapture  = require("Shared.Tools.CostCapture")
local Report       = require("States.App.Tests.Perf.Tour.Report")
local Digest       = require("States.App.Tests.Perf.Tour.Digest")
local RunInfo      = require("States.App.Tests.Perf.Tour.RunInfo")
local Game         = require("States.App.LTheoryRedux")

---@class BenchmarkTour: LimitTheoryRedux
local Tour = Subclass("BenchmarkTour", Game)

local SEED = tonumber(os.getenv("LTHEORY_TOUR_SEED")) or 7
local FIXED_STEP = os.getenv("LTHEORY_TOUR_FIXED_STEP") == "1"
local COSTS = os.getenv("LTHEORY_TOUR_COSTS") ~= "0"
-- Where in a leg of a set length its cost capture is taken, as a share of its simulated seconds.
local COSTS_SHARE = 0.5
-- Simulation steps between two checksums: a second of simulated time at the fixed step.
local SAMPLE_EVERY = 60
-- A leg that takes this long (s) to set up says so in the report.
local SETUP_NOTE_S = 0.1

local LEGS = { Stops.start, Flights.belt, Flights.cloud, Flights.battle, Flights.crowd, Stops.jump, Flights.storm,
    PlanetFlight.leg, Stops.saveload, Stops.map, Stops.shipyard }

-- What the run is called (the report's title, its file's name and the progress on screen), and
-- whether the autopilot flies the ship from one place to the next (`Perf/Showcase`) or it is put there.
Tour.tourKind = { title = "Benchmark tour", label = "Benchmark", file = "tour", continuous = false }

if FIXED_STEP then
    Tour.fixedSimStepS = 1 / 60
    Tour.simStepsPerFrame = 1
end

---Calls a leg's hook (`start`, `sim`, `frame`, `finish`): an error in it fails the leg, with the
---error, instead of ending the tour without a report.
---@return boolean ok
---@return any, any What the hook returned, or the error
local function call(hook, ...)
    if not hook then return true end
    local ok, a, b = xpcall(hook, debug.traceback, ...)
    if not ok then Log.Warn("Tour: %s", tostring(a)) end
    return ok, a, b
end

---The route: the legs, each one that starts somewhere else after the trip there.
---@param legs table[]
---@return table[]
local function withTrips(legs)
    local route = {}
    for _, leg in ipairs(legs) do
        if leg.entry then route[#route + 1] = Trip.to(leg) end
        route[#route + 1] = leg
    end
    return route
end

---The legs to run: all of them, or LTHEORY_TOUR_LEGS's (with the start); with the trips between
---them when the run is `continuous`.
---@param continuous boolean
---@return table[]
local function chosenLegs(continuous)
    local only, legs = os.getenv("LTHEORY_TOUR_LEGS"), LEGS
    if only and only ~= "" then
        local wanted = { start = true }
        for name in only:gmatch("[%w_]+") do wanted[name] = true end
        legs = {}
        for _, leg in ipairs(LEGS) do
            if wanted[leg.name] then legs[#legs + 1] = leg end
        end
    end
    return continuous and withTrips(legs) or legs
end

---The report's file: LTHEORY_TOUR_REPORT, else a new one in tour/ in the game's files folder.
---@param name string The run's kind (`tourKind.file`)
---@return string
local function reportPath(name)
    local path = os.getenv("LTHEORY_TOUR_REPORT")
    if path and path ~= "" then return path end
    local dir = Config.paths.files .. "tour/"
    Directory.Create(dir)
    return string.format("%s%s-%d-%s.md", dir, name, SEED, os.date("%Y%m%d-%H%M%S"))
end

---The digest's file, when LTHEORY_TOUR_DIGEST asks for one: beside the report (`.json` for its `.md`)
---with 1, else the path it gives.
---@param report string The report's file
---@return string|nil
local function digestPath(report)
    local asked = os.getenv("LTHEORY_TOUR_DIGEST")
    if not asked or asked == "" or asked == "0" then return nil end
    if asked ~= "1" then return asked end
    return (report:gsub("%.md$", "")) .. ".json"
end

function Tour:onInit()
    self.tourSeed, self.tourScenario = SEED, Scenarios.find("Galaxy")
    local kind = self.tourKind
    self.legs, self.legIndex, self.failures = chosenLegs(kind.continuous), 0, 0
    self.progress = Progress.new(kind.label, kind.file, SEED, self.legs)
    -- The performance panel shows the run's figures, a section a leg, whatever the settings.
    PerfPanel:force(true)
    self.simStep, self.simTime = 0, 0
    self.report = Report({})
    HitchRecorder:listen(function(p) self.report:hitch(p) end)
    -- A run nobody plays: the player's settings stay as they were (no user.ini written), no autosaves.
    self.testRun, self.autosaveOff = true, true
    Game.onInit(self)
end

---From the main menu, as a player's game starts: the tour begins there.
function Tour:initMainMenu(isAppInit)
    Game.initMainMenu(self, isAppInit)
    if isAppInit then self:nextLeg() end
end

---Times each frame for the leg that ran it: from one frame's start to the next's, the wait for the
---render thread included. A leg starts between two frames (`startLeg`): its setting up (ships spawned,
---the ship put at its start) is the tour's, outside every frame's time.
function Tour:eventLoop()
    local now = Engine:getTime()
    if self.lastFrameAt then
        local ms = (now - self.lastFrameAt) * 1000
        self.report:frameTimed(ms, now)
    end
    if self.starting then
        self:startLeg()
        now = Engine:getTime()
    end
    self.lastFrameAt = now
    Game.eventLoop(self)
    self.report:frameDone()
end

---Each frame drawn: the game's, then the tour's progress over it (the figures are the performance
---panel's, `PerfPanel`, drawn by the application).
function Tour:onRender(data)
    Game.onRender(self, data)
    self:immediateUI(function()
        local leg, s = self.leg, self.legState
        self.progress:draw(self.legIndex, leg and self.legStartedAt, leg and leg.detail and s and leg.detail(s))
    end)
end

---Begins the next leg's record (the memory at its start: the tour's measuring, in a frame the report
---leaves out); the leg starts before the next frame (`startLeg`), whose time, the new place first
---drawn, counts as the leg's. Ends the tour after the last.
function Tour:nextLeg()
    if self.finished then return end
    self.legIndex = self.legIndex + 1
    local leg = self.legs[self.legIndex]
    if not leg then return self:finishTour() end
    self.report:beginLeg(leg)
    self.starting = leg
end

---Starts the leg begun the frame before; or skips it (with the leg a trip leads to) when it can't run
---here, and begins the next. Its first frame step comes the frame after its first frame.
function Tour:startLeg()
    local leg = self.starting
    self.starting = nil
    local s = { leg = leg, report = self.report, simS = 0, fresh = true }
    local t = Engine:getTime()
    local ok, why = true, nil
    if leg.entry then ok, why = call(Trip.arrive, self, s, leg) end
    if ok and not why then ok, why = call(leg.start, self, s) end
    if not ok or not why then
        local setupS = Engine:getTime() - t
        if setupS >= SETUP_NOTE_S then self.report:note("set up in %.2f s (the tour's, left out)", setupS) end
        self.leg, self.legState, self.legStartedAt = leg, s, Engine:getTime()
        PerfPanel:startSection("this leg", self.legStartedAt)
        if not ok then self:endLeg("failed", why) end
        return
    end
    self.report:skipLeg(why)
    self.progress:legEnded(leg, 0)
    -- A trip that can't start: nor can the leg it leads to.
    if leg.leadsTo and self.legs[self.legIndex + 1] == leg.leadsTo then
        self.legIndex = self.legIndex + 1
        self.report:beginLeg(leg.leadsTo)
        self.report:skipLeg(why)
        self.progress:legEnded(leg.leadsTo, 0)
    end
    self:nextLeg()
end

---Ends the running leg ("done", "cut" or "failed") and starts the next.
---@param result string
---@param why string|nil
function Tour:endLeg(result, why)
    local leg, s = self.leg, self.legState
    self.leg, self.legState = nil, nil
    call(leg.finish, self, s)
    local status = result == "done" and "ran" or result == "cut" and "cut short" or result
    if result ~= "done" then self.failures = self.failures + 1 end
    self.report:endLeg(self, status, why, s.simS)
    self.progress:legEnded(leg, Engine:getTime() - self.legStartedAt)
    -- Without a game there is nothing to tour.
    if leg == Stops.start and result ~= "done" then return self:finishTour() end
    self:nextLeg()
end

---Writes the report and quits: a failure when a leg failed or was cut short.
function Tour:finishTour()
    if self.finished then return end
    self.finished = true
    self.report.info.title, self.report.info.heading = self.tourKind.title, RunInfo.heading(SEED, FIXED_STEP)
    local compare = os.getenv("LTHEORY_TOUR_COMPARE")
    if compare and not FIXED_STEP then
        Log.Info("Tour: checksums are taken and compared only with LTHEORY_TOUR_FIXED_STEP=1")
        compare = nil
    end
    local path = reportPath(self.tourKind.file)
    self.report:write(path, compare)
    local digest = digestPath(path)
    if digest then Digest.write(self.report, RunInfo.of(self.tourKind, self.legs, SEED, FIXED_STEP), digest) end
    self.progress:save()
    self:quit(self.failures == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Each simulation step: at the fixed step, the checksum every `SAMPLE_EVERY` steps (of the state the
---last step left); then the running leg's step.
function Tour:onPreSim(data)
    local running = self.playerShip ~= nil and not self.historyTimelapse
    if running then
        self.simStep = self.simStep + 1
        if FIXED_STEP and self.simStep % SAMPLE_EVERY == 0 then self.report:sample(self.simStep, self.simTime) end
    end
    Game.onPreSim(self, data)
    local leg, s = self.leg, self.legState
    if not running or not leg or s.result then return end
    local dt = data:deltaTime()
    self.simTime, s.simS = self.simTime + dt, s.simS + dt
    local ok, result, why = call(leg.sim, self, s, dt)
    if ok then s.result, s.why = result, why else s.result, s.why = "failed", result end
end

---Each frame, the simulation held or not (a jump, a load): the leg's frame step and its end.
function Tour:onInput(data)
    Game.onInput(self, data)
    -- Hands off: the tour flies the ship.
    if self.player then self.player:setInputBlocked(true) end
    local leg, s = self.leg, self.legState
    if not leg then return end
    if s.fresh then
        s.fresh = nil
        return
    end
    -- A leg waits for its cost capture to end.
    if CostCapture.stage then return end
    local costsAt = COSTS and (leg.costsAt or (leg.simS and leg.simS * COSTS_SHARE))
    if costsAt and not s.costsTaken and s.simS >= costsAt and not s.result then
        s.costsTaken = true
        CostCapture:start(function(r) self.report:costs(r) end)
        return
    end
    local result, why = s.result, s.why
    if not result then
        local ok, a, b = call(leg.frame, self, s)
        if ok then result, why = a, b else result, why = "failed", a end
    end
    if not result and leg.simS and s.simS >= leg.simS then result = "done" end
    if not result and Engine:getTime() - self.legStartedAt > leg.limitS then
        result, why = "cut", string.format("still running after %d s", leg.limitS)
    end
    if result then self:endLeg(result, why) end
end

return Tour

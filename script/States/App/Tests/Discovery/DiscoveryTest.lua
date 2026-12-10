-- Checks discovery (doc/script/discovery.md) in a game with an economy that starts knowing its home:
-- what is known at the start, a level that only rises and reports `Discovered`, the names a label
-- shows, passive detection near a body, the system scan's sweep and counts, resolving a detected
-- thing the ship points at, surveying and mapping a signal (which gives what it holds), and the
-- knowledge and signals coming back the same from a save. Logs each failed check and ends with a
-- failure exit code.
--
--   LTHEORY_DISCOVERY_SEED   the universe seed (default 7)

local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local GameSave          = require('States.GameSave')
local WorldEvents       = require('Shared.Helpers.WorldEvents')
local QueryKinds        = require('Shared.Query.QueryKinds')
local DiscoveryDefs     = require('Shared.Definitions.DiscoveryDefs')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PhysicsComponents = require('Modules.Physics.Components')
local Discovery         = require('Modules.Discovery')
local SimPacing         = require('States.App.Tests.Support.SimPacing')
local Weather           = require('Modules.Weather')

local Level, Knowledge, Things = DiscoveryDefs.Level, Discovery.Knowledge, Discovery.Things

---@class DiscoveryTest: LimitTheoryRedux
local DiscoveryTest = Subclass("DiscoveryTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "home"
DiscoveryTest.autostartScenario = scenario
DiscoveryTest.autostartSeed = tonumber(os.getenv('LTHEORY_DISCOVERY_SEED')) or 7

local TIME_SCALE = 4
-- Simulated seconds each phase may take.
local PHASE_S = 30
local SLOT = "test-discovery"

function DiscoveryTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("DiscoveryTest: FAILED: " .. what, ...)
    end
end

function DiscoveryTest:finish()
    Log.Info("DiscoveryTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function DiscoveryTest:onInit()
    self.passed, self.failed = 0, 0
    WorldEvents.checking = true
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    self.phase = "start"
end

function DiscoveryTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

-- What a load brings back: everything but the storms, which the weather does not save.
local function levelsKept()
    local levels = {}
    for _, thing in ipairs(Discovery.System.things) do
        local l = Knowledge:levelOf(thing.space, thing.key)
        local storm = thing.entity and thing.entity:get(Weather.Components.Storm)
        if l > Level.Unknown and not storm then levels[#levels + 1] = string.format("%s %d", thing.what, l) end
    end
    table.sort(levels)
    return levels
end

local function now()
    return require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---The first thing of the live system that is `what` and at `level` (or below with `below`).
local function thingAt(what, level, below)
    for _, thing in ipairs(Discovery.System.things) do
        local l = Knowledge:levelOf(thing.space, thing.key)
        if thing.what == what and (below and l < level or l == level) then return thing end
    end
    return nil
end

---Puts the player's ship `distance` from `pos`, still.
local function moveShipTo(pos, distance)
    local body = bodyOf(PlayerManager:getShip())
    body:setPos(Position(pos.x + distance, pos.y, pos.z))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function DiscoveryTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if not PlayerManager:getShip() or self.loadJob then return end
    local phase = self.phase
    if phase == "start" then
        self:checkStart()
    elseif phase == "passive" then
        self:checkPassive()
    elseif phase == "scan" then
        self:checkScan()
    elseif phase == "resolve" then
        self:checkResolve()
    elseif phase == "survey" then
        self:checkSurvey()
    elseif phase == "loading" then
        self:checkLoaded()
    end
end

function DiscoveryTest:next(phase)
    self.phase, self.since = phase, now()
end

function DiscoveryTest:late()
    return now() - self.since > PHASE_S
end

---What is known at the start, the rules of a level, and the names a label shows.
function DiscoveryTest:checkStart()
    self:check(Knowledge:enabled() and Knowledge.mode == "home", "discovery is on in the home mode (%s)", Knowledge.mode)
    local home = Things.home(PlayerManager:getShip(), self.galaxySystem, nil)
    self:check(home.planet ~= nil and Knowledge:entityLevel(home.planet) == Level.Surveyed, "the home planet is surveyed")
    self:check(home.star ~= nil and Knowledge:entityLevel(home.star) == Level.Surveyed, "the star is surveyed")
    for _, station in ipairs(home.stations) do
        self:check(Knowledge:entityLevel(station) == Level.Surveyed, "a home station is surveyed")
    end
    local unknown = thingAt("planet", Level.Detected, true) or thingAt("moon", Level.Detected, true)
    self:check(unknown ~= nil, "a body away from home is unknown")
    local signals = 0
    for _ in Registry:view(Discovery.Components.Signal) do signals = signals + 1 end
    self:check(signals >= 1, "the system's signals were placed (%d)", signals)
    self:check(Knowledge.signalsPlaced, "and noted as placed")
    if not unknown then return self:finish() end

    -- A level rises, never falls, and reports its rise.
    local heard = {}
    local off = WorldEvents:subscribe("Discovered", function(e) heard[#heard + 1] = e end)
    local entity = unknown.entity
    self:check(Things.shownName(entity, "Name") == nil, "an unknown body shows no label")
    self:check(Knowledge:learn("entity", entity.id, Level.Detected, "told", unknown.what, { fuzz = { x = 0, y = 0, z = 0, r = 1 } }),
        "learning a level that is higher raises it")
    self:check(Things.shownName(entity, "Name") == nil, "a detected body shows no label")
    self:check(not Knowledge:learn("entity", entity.id, Level.Detected, "told", unknown.what), "the same level again does not")
    self:check(#heard == 1 and heard[1].level == Level.Detected and heard[1].entity == entity, "the rise was reported once")
    Knowledge:learn("entity", entity.id, Level.Located, "told", unknown.what)
    self:check(Things.shownName(entity, "Name") == Things.kindName(unknown.what), "a located body shows its kind")
    self:check(not Knowledge:learn("entity", entity.id, Level.Detected, "told", unknown.what), "a lower level does not lower it")
    off()
    Knowledge:forget("entity", entity.id)

    -- Passive detection: the ship near a body it does not know.
    self.target = unknown
    local pos = Things.positionOf(unknown)
    local _, locate = Discovery.System:rangesOf(unknown)
    moveShipTo(pos, unknown.radius + locate * 0.5)
    self:next("passive")
end

function DiscoveryTest:checkPassive()
    local level = Knowledge:levelOf(self.target.space, self.target.key)
    if level < Level.Located and not self:late() then return end
    self:check(level >= Level.Located, "a body near the ship is located (level %d)", level)
    local record = Knowledge:recordOf(self.target.space, self.target.key)
    self:check(record and record.how == "passive", "passively (%s)", record and record.how)
    -- The scan, from the star.
    local star = thingAt("star", Level.Surveyed)
    moveShipTo(Things.positionOf(star), star.radius * 5)
    self.scanHeard = nil
    self.offScan = WorldEvents:subscribe("SystemScanned", function(e) self.scanHeard = e end)
    self:check(Discovery.System:startScan(), "the system scan starts")
    self:check(not Discovery.System:startScan(), "not again while it charges")
    self:next("scan")
end

function DiscoveryTest:checkScan()
    if not self.scanHeard and not self:late() then return end
    self.offScan()
    self:check(self.scanHeard ~= nil, "the scan sweeps and reports")
    self:check(Knowledge.scan ~= nil and (Knowledge.scan.counts.planet or 0) >= 1, "it counts the system's planets")
    local detected = thingAt("signal", Level.Detected) or thingAt("planet", Level.Detected) or thingAt("moon", Level.Detected)
    self:check(detected ~= nil, "it detects something it did not know")
    local record = detected and Knowledge:recordOf(detected.space, detected.key)
    self:check(record and record.fuzz and record.fuzz.r > 0, "a detection has an uncertainty")
    self:check(not Discovery.System:startScan(), "the scan cools down")
    if not detected then return self:finish() end
    -- Resolving: the ship points at it from inside the resolve range.
    self.target = detected
    local pos = Things.positionOf(detected)
    moveShipTo(pos, math.min(detected.radius * 60, Discovery.System.reach * DiscoveryDefs.Resolve.range * 0.5))
    self:next("resolve")
end

function DiscoveryTest:checkResolve()
    local ship = PlayerManager:getShip()
    local body = bodyOf(ship)
    local record = Knowledge:recordOf(self.target.space, self.target.key)
    local pos = Things.positionOf(self.target)
    if record and record.fuzz then pos = Position(pos.x + record.fuzz.x, pos.y + record.fuzz.y, pos.z + record.fuzz.z) end
    local here = body:getPos()
    local look = Vec3f(pos.x - here.x, pos.y - here.y, pos.z - here.z):normalize()
    body:setRot(Quat.FromLookUp(look, Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    local level = Knowledge:levelOf(self.target.space, self.target.key)
    if level < Level.Located and not self:late() then return end
    self:check(level >= Level.Located, "pointing at a detected thing resolves it (level %d)", level)
    record = Knowledge:recordOf(self.target.space, self.target.key)
    self:check(record and record.how == "resolve" and record.fuzz == nil, "it is located by resolving (%s)", record and record.how)
    -- Surveying a signal: the ship stays close until it is mapped.
    local signal = thingAt("signal", Level.Mapped, true)
    self.target = signal
    if not signal then return self:finish() end
    Knowledge:learn(signal.space, signal.key, Level.Located, "told", "signal")
    self.creditsBefore = PlayerManager:credits()
    self.examined = nil
    self.offExamined = WorldEvents:subscribe("Examined", function(e) if e.entity == signal.entity then self.examined = e end end)
    moveShipTo(Things.positionOf(signal), signal.radius * 2)
    self:next("survey")
end

function DiscoveryTest:checkSurvey()
    local level = Knowledge:levelOf(self.target.space, self.target.key)
    if level < Level.Mapped and not self:late() then
        moveShipTo(Things.positionOf(self.target), self.target.radius * 2)
        return
    end
    self.offExamined()
    self:check(level == Level.Mapped, "staying near a signal surveys and maps it (level %d)", level)
    local record = Knowledge:recordOf(self.target.space, self.target.key)
    self:check(record and record.first, "a signal's data is a first discovery")
    local signal = self.target.entity:get(Discovery.Components.Signal)
    self:check(signal.examined and self.examined ~= nil, "a mapped signal is examined, and that is reported")
    local credits = signal.holds.credits or 0
    self:check(PlayerManager:credits() >= self.creditsBefore + credits - 0.5, "what it holds is paid (%d)", credits)
    -- Saved and loaded the way the menus do.
    self.before = { mode = Knowledge.mode, signals = {}, levels = {} }
    for _, s in Registry:view(Discovery.Components.Signal) do
        self.before.signals[#self.before.signals + 1] = string.format("%s %.0f %.0f %s", s.kind, s.x, s.z, tostring(s.examined))
    end
    table.sort(self.before.signals)
    self.before.levels = levelsKept()
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self.phase = "loading"
end

function DiscoveryTest:checkLoaded()
    self.phase = "done"
    self:check(Knowledge.mode == self.before.mode and Knowledge.loaded, "the mode comes back (%s)", Knowledge.mode)
    local signals = {}
    for _, s in Registry:view(Discovery.Components.Signal) do
        signals[#signals + 1] = string.format("%s %.0f %.0f %s", s.kind, s.x, s.z, tostring(s.examined))
    end
    table.sort(signals)
    self:check(table.concat(signals, "|") == table.concat(self.before.signals, "|"), "the signals come back (%d of %d)",
        #signals, #self.before.signals)
    local levels = levelsKept()
    self:check(table.concat(levels, "|") == table.concat(self.before.levels, "|"), "what was known comes back (%d of %d): %s / %s",
        #levels, #self.before.levels, table.concat(levels, ","), table.concat(self.before.levels, ","))
    self:finish()
end

return DiscoveryTest

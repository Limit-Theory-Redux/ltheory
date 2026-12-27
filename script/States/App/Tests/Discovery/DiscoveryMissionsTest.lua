-- Checks the missions discovery makes (doc/script/discovery.md) in a game with an economy that starts
-- knowing its home: the query's `known` gate and the `signal` kind; the first find offering to chart
-- the system; a heard signal offering to investigate it, whose survey steps are done as the player
-- comes to know it; an untaken offer lapsing quietly once its signal stays out of range; and a
-- distress call's mission going cold when the call ends. A survey mission whose body is gone keeps the
-- body's name in its title and its end notice, also when it was saved and loaded in between. Logs each
-- failed check and ends with a failure exit code.
--
--   LTHEORY_DISCOVERY_SEED   the universe seed (default 7)

local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local GameSave          = require('States.GameSave')
local Query             = require('Shared.Query.Query')
local QueryKinds        = require('Shared.Query.QueryKinds')
local WorldEvents       = require('Shared.Helpers.WorldEvents')
local DiscoveryDefs     = require('Shared.Definitions.DiscoveryDefs')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PhysicsComponents = require('Modules.Physics.Components')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local Discovery         = require('Modules.Discovery')
local Missions          = require('Modules.Missions')
local SimPacing         = require('States.App.Tests.Support.SimPacing')

local Level, Knowledge, Things = DiscoveryDefs.Level, Discovery.Knowledge, Discovery.Things
local MissionManager, MissionSystem, MissionSources = Missions.Manager, Missions.System, Missions.Sources

---@class DiscoveryMissionsTest: LimitTheoryRedux
local DiscoveryMissionsTest = Subclass("DiscoveryMissionsTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "home"
DiscoveryMissionsTest.autostartScenario = scenario
DiscoveryMissionsTest.autostartSeed = tonumber(os.getenv('LTHEORY_DISCOVERY_SEED')) or 7

local TIME_SCALE = 8
local PHASE_S = 240
local SLOT = "test-discovery-missions"

function DiscoveryMissionsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("DiscoveryMissionsTest: FAILED: " .. what, ...)
    end
end

function DiscoveryMissionsTest:finish()
    self.phase = "done"
    os.remove(GameSave.path(SLOT))
    Log.Info("DiscoveryMissionsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function now()
    return require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

function DiscoveryMissionsTest:onInit()
    self.passed, self.failed = 0, 0
    WorldEvents.checking = true
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    -- The end notices made, by mission: a lapsed offer makes none.
    self.ends = {}
    -- The titles they had.
    self.endTitles = {}
    local notify = MissionSystem.notify
    MissionSystem.notify = function(system, kind, view, text, outcome)
        notify(system, kind, view, text, outcome)
        if kind == "end" then
            self.ends[view.entity.id] = outcome
            self.endTitles[system.notices[#system.notices].title] = outcome
        end
    end
    Game.onInit(self)
    self.phase = "start"
end

function DiscoveryMissionsTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function DiscoveryMissionsTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if not PlayerManager:getShip() then return end
    if self.phase == "start" then
        self:checkGate()
    elseif self.phase == "lapse" then
        self:checkLapse()
    elseif self.phase == "distress" then
        self:checkDistress()
    elseif self.phase == "gone" then
        self:checkGone()
    elseif self.phase == "loading" and not self.loadJob then
        self:checkLoaded()
    elseif self.phase == "goneLoaded" then
        self:checkEndTitle("after a load", "Survey Test Moon B", self.finish)
    end
end

---The mission of `kind` made from `key` (an entity), or nil.
local function missionOf(kind, key)
    for _, mission in ipairs(MissionManager:all()) do
        local data = MissionManager:dataOf(mission)
        if data.kind == kind and (not key or data.keyId == key.id) then return mission, data end
    end
    return nil
end

local function signals()
    local out = {}
    for entity in Registry:view(Discovery.Components.Signal) do out[#out + 1] = entity end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

local function moveShipTo(pos, distance)
    local body = PlayerManager:getShip():get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(Position(pos.x + distance, pos.y, pos.z))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---The gate, the signal kind, and the offers a find makes.
function DiscoveryMissionsTest:checkGate()
    local ctx = Query.context({ player = PlayerManager:getShip() })
    local all = Query.select({ kind = "station", pick = 1000 }, ctx)
    -- A station the player forgets drops out; the rest pass.
    local forgotten = all[1]
    local record = forgotten and Knowledge:recordOf("entity", forgotten.id)
    if forgotten then Knowledge:forget("entity", forgotten.id) end
    local known = Query.select({ kind = "station", known = "surveyed", pick = 1000 }, ctx)
    local passed = false
    for _, station in ipairs(known) do passed = passed or (forgotten ~= nil and station.id == forgotten.id) end
    self:check(#all >= 2 and not passed and #known >= 1, "the gate keeps the stations the player knows (%d of %d)", #known, #all)
    if record then Knowledge.records.entity[forgotten.id] = record; Knowledge.version = Knowledge.version + 1 end
    for _, station in ipairs(known) do
        self:check(Knowledge:entityLevel(station) >= Level.Surveyed, "a station passed the gate is known")
    end
    self:check(Query.check({ { name = "x", select = { kind = "station", known = "bogus" } } }) ~= nil, "a gate of no level is refused")
    local list = signals()
    self:check(#list >= 2, "the live system has signals (%d)", #list)
    if #list < 2 then return self:finish() end
    self:check(#Query.select({ kind = "signal", known = "detected", pick = 1000 }, ctx) == 0, "no signal is known at the start")
    local name = QueryKinds.get("signal").props.name.get(list[1], ctx)
    self:check(name == "an unknown signal", "an unknown signal is named so (%s)", name)

    -- A heard signal: the first find offers to chart the system, the signal to investigate it.
    local a, b = list[1], list[2]
    Knowledge:learn("entity", a.id, Level.Detected, "scan", "signal", { fuzz = { x = 0, y = 0, z = 0, r = 1 } })
    local chart = missionOf("ChartSystem")
    local investigate = missionOf("InvestigateSignal", a)
    self:check(chart ~= nil, "the first find offers to chart the system")
    self:check(investigate ~= nil, "a heard signal offers to investigate it")
    if not investigate then return self:finish() end
    local data = MissionManager:dataOf(investigate)
    self:check(MissionManager:title(MissionManager:viewOf(investigate)) == "Investigate an unknown signal",
        "its title names what is known (%s)", MissionManager:title(MissionManager:viewOf(investigate)))
    Knowledge:learn("entity", a.id, Level.Located, "resolve", "signal")
    self:check(data.current == 2, "pinpointing it does its first step (%d)", data.current)
    Knowledge:learn("entity", a.id, Level.Mapped, "survey", "signal")
    self:check(data.status == "complete", "surveying it completes it (%s)", data.status)

    -- An offer left untaken, far from its signal, lapses.
    self.far = b
    Knowledge:learn("entity", b.id, Level.Detected, "scan", "signal", { fuzz = { x = 0, y = 0, z = 0, r = 1 } })
    self.lapsing = missionOf("InvestigateSignal", b)
    self:check(self.lapsing ~= nil, "another heard signal is offered")
    if not self.lapsing then return self:finish() end
    if MissionSystem.trackedId == self.lapsing.id then MissionSystem:track(chart) end
    local reach = Discovery.System.reach
    local p = Things.positionOf({ what = "signal", entity = b })
    moveShipTo(p, reach * 0.9)
    self.phase, self.since = "lapse", now()
end

function DiscoveryMissionsTest:checkLapse()
    local data = MissionManager:dataOf(self.lapsing)
    if data:isActive() and now() - self.since < PHASE_S then return end
    local here = QueryKinds.positionOf(PlayerManager:getShip())
    local at = Things.positionOf({ what = "signal", entity = self.far })
    self:check(data.status == "lapsed", "an untaken offer out of range lapses (%s; taken %s, %.0f of %.0f m, far %s s)",
        data.status, tostring(MissionSystem:taken(MissionManager:viewOf(self.lapsing))), here:distance(at),
        Discovery.System.reach, tostring(data.farS))
    self:check(self.ends[self.lapsing.id] == nil, "quietly, without a card")

    -- A distress call: offered, then cold when the call ends.
    local victim = SpawnerSystem:getAgents()[1]
    if not victim then return self:finish() end
    Discovery.Signals:onShipLost({ ship = victim.entity, record = { name = "Test Ship" } })
    local distress
    for _, s in ipairs(signals()) do
        if s:get(Discovery.Components.Signal).kind == "distress" then distress = s end
    end
    self:check(distress ~= nil, "a ship lost calls for help")
    if not distress then return self:finish() end
    Knowledge:learn("entity", distress.id, Level.Detected, "passive", "signal", { fuzz = { x = 0, y = 0, z = 0, r = 1 } })
    self.distress = missionOf("AnswerDistress", distress)
    self:check(self.distress ~= nil, "a heard distress call offers to answer it")
    if not self.distress then return self:finish() end
    MissionSystem:track(self.distress)
    distress:get(Discovery.Components.Signal).endsAt = now()
    self.phase, self.since = "distress", now()
end

function DiscoveryMissionsTest:checkDistress()
    local data = MissionManager:dataOf(self.distress)
    if data:isActive() and now() - self.since < 60 then return end
    self:check(data.status == "cold", "a distress call that ends goes cold (%s)", data.status)
    self:loseBody("Test Moon A")
    self.phase, self.since = "gone", now()
end

---Offers a survey of a thing by the player's ship that stands in for a body, and takes the thing away.
function DiscoveryMissionsTest:loseBody(name)
    local at = QueryKinds.positionOf(PlayerManager:getShip())
    local reach = Discovery.System.reach
    local body = Discovery.Signals:make(name, {
        kind = "beacon", x = at.x + reach * 0.01, y = at.y, z = at.z, radius = reach * 0.001, strength = 1,
    })
    Knowledge:learn("entity", body.id, Level.Surveyed, "start", "signal")
    local mission = MissionSources:offer("Test", { kind = "SurveyBody", key = body, given = { body = body } })
    self:check(mission ~= nil, "a survey of %s is offered", name)
    if not mission then return end
    local view = MissionManager:viewOf(mission)
    self:check(MissionManager:title(view) == "Survey " .. name, "its title names it (%s)", MissionManager:title(view))
    Discovery.Signals:remove({ body })
    self:check(not Registry:hasEntity(body), "%s is gone", name)
    self:check(MissionManager:title(view) == "Survey " .. name, "the title still names it (%s)",
        MissionManager:title(view))
    -- One saved before titles were kept.
    local kept = view.data.title
    view.data.title = nil
    self:check(MissionManager:title(view) == "Survey body", "a title never kept has the plain word (%s)",
        MissionManager:title(view))
    view.data.title = kept
end

---Waits for the end notice of `title`, then goes on with `after`.
function DiscoveryMissionsTest:checkEndTitle(when, title, after)
    if not self.endTitles[title] and now() - self.since < 60 then return end
    local titles = {}
    for t in pairs(self.endTitles) do titles[#titles + 1] = t end
    table.sort(titles)
    local all = table.concat(titles, " | ")
    self:check(self.endTitles[title] == "cold", "%s, the end notice names what is gone (%s)", when, all)
    self:check(not all:find("{", 1, true), "%s, no notice shows a placeholder (%s)", when, all)
    after(self)
end

function DiscoveryMissionsTest:checkGone()
    self:checkEndTitle("in play", "Survey Test Moon A", function()
        -- Saved while its body is gone and it still runs.
        self:loseBody("Test Moon B")
        self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves")
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
        self.phase = "loading"
    end)
end

function DiscoveryMissionsTest:checkLoaded()
    local found
    for _, mission in ipairs(MissionManager:all(true)) do
        local view = MissionManager:viewOf(mission)
        local title = view and MissionManager:title(view)
        if title == "Survey Test Moon B" then found = view end
    end
    self:check(found ~= nil or self.endTitles["Survey Test Moon B"] ~= nil, "after a load, its title still names it")
    self:check(found == nil or found.ctx.roles.body == nil, "and its body is gone")
    self.phase, self.since = "goneLoaded", now()
end

return DiscoveryMissionsTest

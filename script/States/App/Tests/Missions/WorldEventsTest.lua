-- Checks the world events (`WorldEvents`). First the helper's own rules: listeners are called in the
-- order they subscribed, one may unsubscribe while it is called, and a report is checked against its
-- kind's fields. Then a game with an economy, every report checked as it is made: as the economy
-- runs, markets trade, ships dock and leave and projects end; a ship that is hit and destroyed
-- reports its loss and leaves a wreck whose log names it, its job, its cargo and who hit it last; and
-- the log comes back the same from a save. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_EVENTS_SEED   the universe seed (default 7)

local Registry          = require('Core.ECS.Registry')
local Entity            = require('Core.ECS.Entity')
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local GameSave          = require('States.GameSave')
local WorldEvents       = require('Shared.Helpers.WorldEvents')
local DamageEvents      = require('Shared.Helpers.DamageEvents')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local Economy           = require('Modules.Economy.Components')
local CoreComponents    = require('Modules.Core.Components')
local Salvage           = require('Modules.Salvage.Components')
local Factions          = require('Modules.Factions.Components')
local SimPacing         = require('States.App.Tests.Support.SimPacing')

---@param faction Entity|nil
---@return string|nil
local function factionName(faction)
    local data = faction and Registry:hasEntity(faction) and faction:get(Factions.Faction)
    return data and data:getName() or nil
end

---@class WorldEventsTest: LimitTheoryRedux
local WorldEventsTest = Subclass("WorldEventsTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
WorldEventsTest.autostartScenario = scenario
WorldEventsTest.autostartSeed = tonumber(os.getenv('LTHEORY_EVENTS_SEED')) or 7

-- Simulated seconds per second of the clock, at most (the player's time acceleration).
local TIME_SCALE = 4
-- How long the economy may take to show each event, and a loss to be reported, in simulated seconds.
local ECONOMY_S, LOSS_S = 1200, 120
local SLOT = "test-world-events"
-- What the running economy must report.
local ECONOMY_EVENTS = { "Traded", "Docked", "Undocked", "ProjectEnded" }

function WorldEventsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("WorldEventsTest: FAILED: " .. what, ...)
    end
end

function WorldEventsTest:finish()
    Log.Info("WorldEventsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The helper's rules, on reports of a kind nothing else listens to yet.
function WorldEventsTest:checkHelper()
    local calls = {}
    self:check(not WorldEvents:heard("WreckGone"), "nothing listens to WreckGone yet")
    local unsubscribeFirst
    unsubscribeFirst = WorldEvents:subscribe("WreckGone", function()
        calls[#calls + 1] = "first"
        unsubscribeFirst()
    end)
    local unsubscribeSecond = WorldEvents:subscribe("WreckGone", function(event)
        calls[#calls + 1] = "second:" .. event.why .. ":" .. event.kind
    end)
    self:check(WorldEvents:heard("WreckGone"), "heard says who listens")
    local wreck = Entity(1)
    WorldEvents:report("WreckGone", { wreck = wreck, why = "aged" })
    WorldEvents:report("WreckGone", { wreck = wreck, why = "broken" })
    unsubscribeSecond()
    WorldEvents:report("WreckGone", { wreck = wreck, why = "emptied" })
    local got = table.concat(calls, " ")
    self:check(got == "first second:aged:WreckGone second:broken:WreckGone",
        "listeners run in order, one may unsubscribe while called, and none after (%s)", got)
    self:check(not WorldEvents:heard("WreckGone"), "no listener is left")

    local good = { ship = wreck, station = wreck }
    self:check(WorldEvents:check("Docked", good) == nil, "a good payload passes")
    self:check(WorldEvents:check("Docked", { ship = wreck }) ~= nil, "a missing field is a problem")
    self:check(WorldEvents:check("Docked", { ship = wreck, station = 3 }) ~= nil, "a field of the wrong type is a problem")
    self:check(WorldEvents:check("Docked", { ship = wreck, station = wreck, extra = 1 }) ~= nil,
        "a field the kind doesn't have is a problem")
    self:check(WorldEvents:check("Undocked", { ship = wreck }) == nil, "an optional field may be left out")
    self:check(WorldEvents:check("NoSuchKind", good) ~= nil, "an unknown kind is a problem")
end

---Counts every report of every kind from now on, each checked against its kind, and keeps the loss
---and the wreck of the ship this test loses (other ships may be lost in the economy meanwhile).
function WorldEventsTest:listen()
    WorldEvents.checking = true
    self.seen, self.last = {}, {}
    for kind in pairs(WorldEvents.Kinds) do
        WorldEvents:subscribe(kind, function(event)
            self.seen[kind] = (self.seen[kind] or 0) + 1
            self.last[kind] = event
            local victim = self.victim and self.victim.ship.name
            if (kind == "ShipLost" or kind == "WreckMade") and victim and event.record and event.record.name == victim then
                self.victimEvents[kind] = event
            end
        end)
    end
end

function WorldEventsTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkHelper()
    self:listen()
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    self.phase, self.since = "economy", MarketplaceSystem:now()
end

function WorldEventsTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

---A working ship to lose (one with a job, a laden one if there is one) and another ship to have hit it.
---@return table|nil victim { ship: SpawnedShip, laden: boolean, job: string }, SpawnedShip|nil attacker
local function pickLoss()
    local alive = {}
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local health = Registry:hasEntity(ship.entity) and ship.entity:get(CoreComponents.Health)
        if health and not health:isDestroyed() then alive[#alive + 1] = ship end
    end
    local victim
    for _, ship in ipairs(alive) do
        local agent = PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
        local inventory = ship.entity:get(Economy.Inventory)
        local laden = inventory ~= nil and next(inventory:getInventory()) ~= nil
        if agent and agent.job and (not victim or (laden and not victim.laden)) then
            victim = { ship = ship, laden = laden, job = agent.job.kind }
        end
    end
    if not victim then return nil, nil end
    for _, ship in ipairs(alive) do
        if ship ~= victim.ship then return victim, ship end
    end
    return victim, nil
end

function WorldEventsTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.phase == "economy" then
        local missing = {}
        for _, kind in ipairs(ECONOMY_EVENTS) do
            if not self.seen[kind] then missing[#missing + 1] = kind end
        end
        if #missing == 0 or MarketplaceSystem:now() - self.since > ECONOMY_S then
            for _, kind in ipairs(ECONOMY_EVENTS) do
                self:check(self.seen[kind] ~= nil, "the economy reports %s (%d seen)", kind, self.seen[kind] or 0)
            end
            Log.Info("WorldEventsTest: after %.0f s: %d trades, %d dockings, %d undockings, %d projects ended",
                MarketplaceSystem:now() - self.since, self.seen.Traded or 0, self.seen.Docked or 0,
                self.seen.Undocked or 0, self.seen.ProjectEnded or 0)
            self:loseAShip()
        end
    elseif self.phase == "loss" then
        if self.victimEvents.ShipLost or MarketplaceSystem:now() - self.since > LOSS_S then self:checkLoss() end
    elseif self.phase == "loading" and not self.loadJob then
        self:checkLoadedLog()
    end
end

---Hits a working ship from another and destroys its hull: the spawner takes it out the way it does a
---ship lost in a fight.
function WorldEventsTest:loseAShip()
    local victim, attacker = pickLoss()
    self:check(victim ~= nil and attacker ~= nil, "the economy has a working ship to lose and another to hit it")
    if not (victim and attacker) then return self:finish() end
    self.victim, self.attacker = victim, attacker
    self.victimEvents = {}
    local entity = victim.ship.entity
    Log.Info("WorldEventsTest: %s (on a %s job%s) is hit by %s", victim.ship.name, victim.job,
        victim.laden and ", laden" or "", attacker.name)
    self.attackerEntity = attacker.entity
    DamageEvents:report(entity.id, self.attackerEntity, 1)
    entity:get(CoreComponents.Health):setCurrentHealth(0)
    self.phase, self.since = "loss", MarketplaceSystem:now()
end

function WorldEventsTest:checkLoss()
    self:check(self.victimEvents.ShipLost ~= nil, "a destroyed ship reports ShipLost")
    self:check(self.victimEvents.WreckMade ~= nil, "its wreck reports WreckMade")
    local lost = self.victimEvents.ShipLost
    if not lost then return self:finish() end
    local record, name = lost.record, self.victim.ship.name
    self:check(record.name == name, "the loss record names the ship (%s, %s)", tostring(record.name), name)
    self:check(record.kind == self.victim.ship.kind, "it has the ship's kind")
    self:check(record.killer == self.attackerEntity, "it names the ship that hit it last")
    self:check(record.killerFaction == FactionManager:factionOf(self.attackerEntity), "and that ship's faction")
    self:check(record.jobKind ~= nil, "it has the job the ship was on (noted %s, recorded %s)", self.victim.job,
        tostring(record.jobKind))
    self:check(type(record.cargo) == "table" and (not self.victim.laden or next(record.cargo) ~= nil),
        "it has what the ship carried")
    local made = self.victimEvents.WreckMade
    local log = made and Registry:hasEntity(made.wreck) and made.wreck:get(Salvage.WreckLog)
    self:check(log ~= nil and log.name == name, "the wreck keeps the record as its log")
    if not log then return self:finish() end
    self.logBefore = {
        name = log.name, kind = log.kind, jobKind = log.jobKind, killerName = log.killerName, lostAt = log.lostAt,
        faction = factionName(log.faction), cargo = log.cargo,
    }
    -- Saved and loaded the way the menus do: the log comes back with its wreck.
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self.phase = "loading"
end

function WorldEventsTest:checkLoadedLog()
    self.phase = "done"
    local before, found = self.logBefore, nil
    for _, log in Registry:view(Salvage.WreckLog) do
        if log.name == before.name then found = log end
    end
    self:check(found ~= nil, "the wreck's log is there after the load")
    if found then
        local same = found.kind == before.kind and found.jobKind == before.jobKind
            and found.killerName == before.killerName and found.lostAt == before.lostAt
            and factionName(found.faction) == before.faction
        for itemId, units in pairs(before.cargo) do same = same and found.cargo[itemId] == units end
        for itemId in pairs(found.cargo) do same = same and before.cargo[itemId] ~= nil end
        self:check(same, "the log comes back the same (job %s, killer %s)", tostring(found.jobKind),
            tostring(found.killerName))
    end
    self:finish()
end

return WorldEventsTest

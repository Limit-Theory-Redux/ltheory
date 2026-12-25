-- The history's order and piracy in the live game and back (#884 step L8; `Seeder`, `LawlessnessSystem`,
-- `Mind`, doc/script/law.md): starts the Galaxy scenario with a history, makes the system behind a gate
-- lawless and the start system orderly in it, and jumps between them. Checks that:
-- - the lawless system starts with more marauders and danger hotspots than the orderly one, its stations'
--   levels and the map's security tell them apart, and each faction's defense budget is the history's;
-- - a pirate haven that fell there in the history left a den to find (a signal);
-- - raids and crimes played there lower its order and raise its piracy once the player has left;
-- - marauders and their den destroyed there do the reverse;
-- - a save and a load keep both, and seed no new danger;
-- - its lawless eras are told in words.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Strategy/LawlessnessHandoffTest
local Scenarios = require('Config.Scenarios')
local LawlessnessConfig = require('Config.Economy.LawlessnessConfig')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local Economy = require('Modules.Economy.Components')
local Discovery = require('Modules.Discovery.Components')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local ThreatSystem = require('Modules.Factions.Systems.ThreatSystem')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local LawlessnessSystem = require('Modules.Factions.Systems.LawlessnessSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local MapData = require('Modules.Map.MapData')
local Order = require('Shared.History.Civ.OrderProcess')
local Chronicle = require('Shared.History.Chronicle')
local Narrator = require('Shared.History.Narrator')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local GameSave = require('States.GameSave')
local JumpWatch = require('States.App.Tests.Support.JumpWatch')
local Game = require('States.App.LTheoryRedux')

---@class LawlessnessHandoffTest: LimitTheoryRedux
local LawlessnessHandoffTest = Subclass("LawlessnessHandoffTest", Game)

-- Economy seconds a step may take.
local STEP_S = 90
local SLOT = "test-lawlessness"
-- The two systems' order and piracy in the history.
local WILD, CALM = { order = 0.2, piracy = 0.9 }, { order = 0.9, piracy = 0.02 }
local RAIDS = 10

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
LawlessnessHandoffTest.autostartScenario = scenario
LawlessnessHandoffTest.autostartSeed = 7

function LawlessnessHandoffTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("LawlessnessHandoffTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("LawlessnessHandoffTest: FAILED: " .. what, ...)
    end
    return ok
end

function LawlessnessHandoffTest:finish()
    self.done = true
    Log.Info("LawlessnessHandoffTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function LawlessnessHandoffTest:go(step)
    Log.Info("LawlessnessHandoffTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function LawlessnessHandoffTest:elapsed()
    local now = MarketplaceSystem:now()
    return now - (self.stepStart or now)
end

---Jumps to a system and goes on at `step` once there.
function LawlessnessHandoffTest:jump(to, step)
    local ok, why = self:switchSystem(to, true)
    if not self:check(ok, "the player jumps to %d (%s)", to, tostring(why)) then return self:finish() end
    self.heading = to
    self:go(step)
end

---The live marauders' ships and stations.
local function marauders()
    local ships, stations = {}, {}
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if Registry:hasEntity(entry.entity) and FactionManager:isMarauders(FactionManager:factionOf(entry.entity)) then
            ships[#ships + 1] = entry.entity
        end
    end
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if Registry:hasEntity(entry.entity) and FactionManager:isMarauders(FactionManager:factionOf(entry.entity)) then
            stations[#stations + 1] = entry.entity
        end
    end
    return ships, stations
end

---A hauler of a faction the history knows, or nil.
local function hauler()
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local ship = entry.entity
        if entry.kind == "Hauler" and Registry:hasEntity(ship) and LiveHistory:historyFaction(ship) > 0 then
            return ship
        end
    end
end

---Destroys a ship or a station as a hit from `attacker` would.
local function kill(victim, attacker)
    DamageEvents:report(victim.id, attacker, 5)
    victim:get(CoreComponents.Health):setCurrentHealth(0)
end

---What the live system holds of its lawlessness now.
function LawlessnessHandoffTest:measure()
    LawlessnessSystem:pass()
    local ships, stations = marauders()
    local map = MapData(self.galaxy, LiveHistory:model(), self.galaxySystem)
    local level, count = 0, 0
    for station in Registry:view(Economy.Marketplace) do
        level, count = level + LawlessnessSystem:levelOf(station), count + 1
    end
    return { ships = #ships, dens = #stations, hotspots = #ThreatSystem:getHotspots(),
        level = count > 0 and level / count or 0, security = map.security[self.galaxySystem] }
end

function LawlessnessHandoffTest:onInput(data)
    Game.onInput(self, data)
    self.jumpWatch = self.jumpWatch or JumpWatch()
    self.jumpWatch:look(self.loadJob)
    if self.done or self.step ~= "save" then return end
    if not self.saveStarted then
        self.saveStarted = true
        self:check(self:saveGame(SLOT, { name = "LawlessnessHandoffTest", quiet = true }), "the game starts saving")
    elseif not self.saveJob and not self.loadStarted then
        self.loadStarted = true
        self:check(self:loadGame(GameSave.path(SLOT)), "the save starts loading")
        self.load = self.loadJob
    elseif self.loadStarted and self.load and self.load.done and not self.loadJob then
        self:check(self.load.ok == true, "the save loaded (%s)", tostring(self.loadError))
        if not self.load.ok then return self:finish() end
        self:go("loaded")
    end
end

---The step at the start: the history made what the test needs.
function LawlessnessHandoffTest:prepare()
    local model = LiveHistory:model()
    self.home = self.galaxySystem
    for toward in pairs(self.gates or {}) do
        local owner = model.systems[toward].owner
        if owner and not Order.isFreehold(model.factions[owner]) and self:canSwitchSystem(toward)
            and (not self.wild or toward < self.wild) then
            self.wild = toward
        end
    end
    if not self:check(self.wild ~= nil, "a held system lies behind a gate (%s)", tostring(self.wild)) then
        return self:finish()
    end
    local wild, home = model.systems[self.wild], model.systems[self.home]
    -- A haven there falls to its holder, and later it is lawless again.
    wild.haven, wild.piracy = model.year - 40, 0.05
    model:process("order"):events(model, wild, model.factions[wild.owner], 1)
    self:check(wild.haven == nil, "the haven at %s fell", tostring(wild.name))
    wild.order, wild.piracy, home.order, home.piracy = WILD.order, WILD.piracy, CALM.order, CALM.piracy
    model:record(model.Kind.Lawless, { actors = {}, place = wild.id, magnitude = 1 })
    model:record(model.Kind.Cleared, { actors = { wild.owner }, place = wild.id, outcome = "12" })
    local eras = Chronicle.lawlessEras(model, wild.id, 1)
    local text = eras[1] and Narrator.era(model, eras[1]) or ""
    self:check(text:find("^Fell to raiders in %d+, cleared by .+ in %d+$") ~= nil, "its lawless era is told (%s)", text)
    self:jump(self.wild, "wild")
end

function LawlessnessHandoffTest:checkWild()
    self.inWild = self:measure()
    local m = self.inWild
    self:check(m.ships >= LawlessnessConfig.piratesLeast and m.dens >= 1, "marauders and their den are there (%d, %d)",
        m.ships, m.dens)
    self:check(m.hotspots > 0, "danger lies on its lanes (%d hotspots)", m.hotspots)
    local dens = 0
    for _, signal in Registry:view(Discovery.Signal) do
        if signal.kind == "haven" then dens = dens + 1 end
    end
    self:check(dens > 0, "the fallen haven left a den to find (%d)", dens)
    local shares, budgets = true, 0
    for _, entry in pairs(LiveHistory.liveOf) do
        budgets = budgets + 1
        shares = shares and entry.defenseShare ~= nil and entry.defenseShare >= LawlessnessConfig.defenseFloor
            and entry.defenseShare <= LawlessnessConfig.defenseCap
    end
    self:check(shares and budgets > 0, "its %d factions' defense budgets are the history's", budgets)
    -- Raids and crimes, as a raider's and the player's come in.
    local victim, raider = hauler(), marauders()[1]
    if not self:check(victim ~= nil and raider ~= nil, "a hauler and a raider are there") then return self:finish() end
    for _ = 1, RAIDS do LawSystem:onRaid(victim, raider) end
    local s = LiveHistory:model().systems[self.wild]
    self.before = { order = s.order, piracy = s.piracy }
    self:jump(self.home, "home")
end

function LawlessnessHandoffTest:checkHome()
    local s = LiveHistory:model().systems[self.wild]
    self:check(s.order < self.before.order and s.piracy > self.before.piracy,
        "the raids lowered its order after the player left (%.3f -> %.3f, piracy %.3f -> %.3f)", self.before.order,
        s.order, self.before.piracy, s.piracy)
    local m, w = self:measure(), self.inWild
    self:check(m.ships < w.ships, "the orderly system has fewer marauders (%d against %d)", m.ships, w.ships)
    self:check(m.hotspots < w.hotspots, "and fewer hotspots (%d against %d)", m.hotspots, w.hotspots)
    self:check(m.level < w.level, "its stations are safer (%.2f against %.2f)", m.level, w.level)
    self:check(m.security > w.security, "and the map tells it (security %.2f against %.2f)", m.security, w.security)
    self:jump(self.wild, "clear")
end

function LawlessnessHandoffTest:clear()
    local s = LiveHistory:model().systems[self.wild]
    self.before = { order = s.order, piracy = s.piracy }
    local ships, stations = marauders()
    for _, ship in ipairs(ships) do kill(ship, self.playerShip) end
    for _, den in ipairs(stations) do kill(den, self.playerShip) end
    self.killed = #ships
    self:go("cleared")
end

function LawlessnessHandoffTest:checkCleared()
    local s = LiveHistory:model().systems[self.wild]
    self:check(s.order > self.before.order and s.piracy < self.before.piracy,
        "clearing %d raiders and their den raised its order (%.3f -> %.3f, piracy %.3f -> %.3f)", self.killed,
        self.before.order, s.order, self.before.piracy, s.piracy)
    self.saved = { order = s.order, piracy = s.piracy, hotspots = #ThreatSystem:getHotspots() }
    self:go("save")
end

function LawlessnessHandoffTest:checkLoaded()
    local s = LiveHistory:model().systems[self.wild]
    self:check(s.order == self.saved.order and s.piracy == self.saved.piracy,
        "a save and a load keep its order and piracy (%.3f, %.3f)", s.order, s.piracy)
    self:check(LawlessnessSystem.seeded == self.home and #ThreatSystem:getHotspots() <= self.saved.hotspots,
        "and seed no new danger (%d hotspots)", #ThreatSystem:getHotspots())
    self:finish()
end

function LawlessnessHandoffTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse or self.step == "save" then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    if self.heading and self.galaxySystem ~= self.heading then return end
    local step = self.step
    if not step then
        if LiveHistory.system and LiveHistory:model() then self:prepare() end
    elseif step == "wild" then
        self:checkWild()
    elseif step == "home" then
        self:checkHome()
    elseif step == "clear" then
        self:clear()
    elseif step == "cleared" then
        -- The losses are told as the ships are taken out of the world.
        if self:elapsed() > 3 then self:jump(self.home, "left") end
    elseif step == "left" then
        self:checkCleared()
    elseif step == "loaded" then
        self:checkLoaded()
    end
end

return LawlessnessHandoffTest

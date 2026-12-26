-- The live history in a running game (`Modules/Strategy`, doc/script/strategy.md): starts the Galaxy
-- scenario with its history, runs the history's clock fast (a tick every 2 simulated seconds, a year
-- every 8) and checks that:
-- - the system the player is in is linked to the history, its factions to the history's;
-- - each tick writes the live factions' stations into the model, and the history's years go on;
-- - a station the player destroys and a ship one faction destroys of another go into the history:
--   the holding drops, the chronicle tells the deed, the player's standing falls, the pair's tension
--   rises;
-- - the history's directives act in the live system (ships ordered, a station built, a war set);
-- - a year left from an ended game doesn't cut the next game's year loose;
-- - the history saves and loads with its market and chronicle;
-- - after a jump the new system is linked, and after a jump back the first is again, its chronicle
--   kept;
-- - the map's overview of the system shows its market and chronicle (a screenshot with
--   LTHEORY_STRATEGY_SHOTS, a folder).
--
--   LTHEORY_MUTE=1 ./target/release/ltr Strategy/LiveHistoryTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local Economy = require('Modules.Economy.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local CrewSystem = require('Modules.People.Systems.CrewSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local SaveGame = require('Core.Save.SaveGame')
local SaveContext = require('Core.Save.SaveContext')
local DevTools = require('Shared.Tools.DevTools')
local Chronicle = require('Shared.History.Chronicle')
local Mind = require('Shared.Strategy.Mind')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local Genesis = require('Modules.History.Managers.Genesis')
local Game = require('States.App.LTheoryRedux')

---@class LiveHistoryTest: LimitTheoryRedux
local LiveHistoryTest = Subclass("LiveHistoryTest", Game)

local SHOTS = os.getenv('LTHEORY_STRATEGY_SHOTS')
local SETTLE_FRAMES = 240
-- Frames a phase may wait for what it waits on.
local WAIT_FRAMES = 3600
-- Milliseconds of a frame a jump may build in: the crossing isn't watched here, so it needn't stay smooth.
local JUMP_BUDGET_MS = 100

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 150
scenario.economyDensity = 1
scenario.knowledge = "everything"
LiveHistoryTest.autostartScenario = scenario
-- Two factions share its start system, so the test need not jump to find one that is shared.
LiveHistoryTest.autostartSeed = 149

function LiveHistoryTest:onInit()
    Game.onInit(self)
    SaveGame.FRAME_BUDGET_MS = JUMP_BUDGET_MS
    if SHOTS then self.captureMode = true end
end

function LiveHistoryTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("LiveHistoryTest: saved %s", path)
end

function LiveHistoryTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("LiveHistoryTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("LiveHistoryTest: FAILED: " .. what, ...)
    end
    return ok
end

function LiveHistoryTest:finish()
    Log.Info("LiveHistoryTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function LiveHistoryTest:to(phase)
    Log.Info("LiveHistoryTest: phase %s", phase)
    self.phase, self.frames = phase, 0
end

---The model.
local function model() return Genesis.last and Genesis.last.model end

---The system linked to one that has the fewest stations, so the least to build.
---@param m CivModel
---@param from integer
---@return integer
local function quietestNeighbour(m, from)
    local best, fewest
    for _, id in ipairs(m.systems[from].links) do
        local stations = 0
        for _, h in ipairs(m.systems[id].holdings) do stations = stations + h.stations end
        if not best or stations < fewest then best, fewest = id, stations end
    end
    return best
end

---A linked faction with a station and a ship here, and another linked faction with a ship.
local function pickFactions()
    local withStation, other
    for id, entry in pairs(LiveHistory.liveOf) do
        local stations = 0
        for _, s in ipairs(entry.stations) do if Registry:hasEntity(s) then stations = stations + 1 end end
        if stations >= 2 and (not withStation or id < withStation) then withStation = id end
    end
    for id in pairs(LiveHistory.liveOf) do
        if id ~= withStation and (not other or id < other) then other = id end
    end
    return withStation, other
end

---A live ship of a history faction here.
local function shipOf(id)
    local entry = LiveHistory.liveOf[id]
    if not entry then return nil end
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local own = Registry:hasEntity(ship.entity) and ship.entity:get(Economy.Ownership)
        local health = Registry:hasEntity(ship.entity) and ship.entity:get(CoreComponents.Health)
        if own and own:getOwner() == entry.leader.id and health and not health:isDestroyed() then return ship.entity end
    end
    return nil
end

---The model's holding of a faction in the live system against the live count times its ratio.
function LiveHistoryTest:checkHoldings(what)
    local m = model()
    local system = m.systems[LiveHistory.system]
    for _, f in ipairs(LiveHistory:sample()) do
        local h = m:holding(system, f.faction)
        local want = f.stations * Mind.stationRatio(f)
        -- No holding is none: a step lets go of a holding left empty.
        local stations = h and h.stations or 0
        self:check(math.abs(stations - want) < 1e-6, "%s: faction %d's stations in the model are the live ones (%.3f, want %.3f)",
            what, f.faction, stations, want)
    end
end

function LiveHistoryTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local m = model()
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        -- A system the history shares between factions, to fight in.
        if LiveHistory:linkedCount() < 2 and not self.sought then
            self.sought = true
            local best, most = nil, 1
            for _, s in ipairs(m.systems) do
                local held = 0
                for _, h in ipairs(s.holdings) do if h.stations >= 1 then held = held + 1 end end
                if held > most then best, most = s.id, held end
            end
            Log.Info("LiveHistoryTest: jumping to system %s, held by %d factions", tostring(best), most)
            if best then DevTools:jumpTo(best) end
            self.frames = 0
            return
        end
        -- The history's clock, fast.
        local cfg = {}
        for k, v in pairs(LiveHistory.config) do cfg[k] = v end
        cfg.tickS, cfg.yearS = 2, 8
        LiveHistory.config = cfg
        self.home = self.galaxySystem
        self:check(m ~= nil, "the game has a history")
        self:check(LiveHistory.system == self.galaxySystem, "the system is linked to the history (%s)", tostring(LiveHistory.system))
        self:check(LiveHistory:linkedCount() >= 2, "its live factions are the history's (%d)", LiveHistory:linkedCount())
        self.year0, self.ticks0 = m.year, LiveHistory.state.ticks
        self:to("ticks")
    elseif self.phase == "ticks" then
        if (LiveHistory.state.ticks < self.ticks0 + 2 or LiveHistory.task) and self.frames < WAIT_FRAMES then return end
        self:check(LiveHistory.state.ticks >= self.ticks0 + 2, "the history ticks while the game runs (%d ticks)", LiveHistory.state.ticks - self.ticks0)
        self:checkHoldings("after two ticks")
        -- A station the player destroys, a ship one faction destroys of another.
        local f, g = pickFactions()
        self.victim, self.attacker = f, g
        if not self:check(f and g, "two linked factions to fight (%s, %s)", tostring(f), tostring(g)) then return self:finish() end
        local entry = LiveHistory.liveOf[f]
        for _, s in ipairs(entry.stations) do
            if Registry:hasEntity(s) then self.station = s break end
        end
        self.events0 = #m.events
        self.tension0 = m:relation(f, g).tension
        LiveHistory.lastHit[self.station.id] = self.playerShip.id
        self.station:get(CoreComponents.Health):setCurrentHealth(0)
        local ship, killer = shipOf(f), shipOf(g)
        if ship and killer then
            CrewSystem.lastAttacker[ship.id] = killer.id
            ship:get(CoreComponents.Health):setCurrentHealth(0)
            self.shipKilled = true
        end
        self.ticksKill = LiveHistory.state.ticks
        self:to("kill")
    elseif self.phase == "kill" then
        if (LiveHistory.state.ticks < self.ticksKill + 2 or LiveHistory.task) and self.frames < WAIT_FRAMES then return end
        local kinds = {}
        for id = self.events0 + 1, #m.events do
            local e = m.events[id]
            if e.place == LiveHistory.system then kinds[e.kind] = (kinds[e.kind] or 0) + 1 end
        end
        self:check(kinds.stationLost and kinds.deed, "the lost station and the player's deed are in the history (%s)",
            table.concat((function() local t = {} for k, v in pairs(kinds) do t[#t + 1] = k .. "=" .. v end table.sort(t) return t end)(), ", "))
        self:check((m.player and m.player.standing[self.victim] or 0) < 0, "the player's standing with the victim fell")
        if self.shipKilled then
            self:check(m:relation(self.victim, self.attacker).tension > self.tension0 or m:relation(self.victim, self.attacker).tension >= 1,
                "the ship one faction destroyed of another raised their tension (%.3f -> %.3f)", self.tension0, m:relation(self.victim, self.attacker).tension)
        end
        self:checkHoldings("after the losses")
        local lines = Chronicle.lines(m, LiveHistory.system, 4)
        Log.Info("LiveHistoryTest: chronicle: %s", table.concat(lines, " | "))
        self:check(#lines > 0 and table.concat(lines, " "):find("destroys", 1, true) ~= nil, "the chronicle tells it")
        self:to("directives")
    elseif self.phase == "directives" then
        local f, g = self.victim, self.attacker
        local entry = LiveHistory.liveOf[f]
        AccountManager:deposit(AccountManager:accountOf(entry.leader), 2e6, "test")
        local stationsBefore = #entry.stations
        local projectsBefore = #ProjectManager:openOf(entry.leader.id, "BuildShip")
        local rel = m:relation(f, g)
        local wasWar = rel.war
        rel.war = true
        LiveHistory:apply({
            { kind = "fleet", faction = f, count = 1, year = m.year, reason = "test" },
            { kind = "expand", faction = f, count = 1, year = m.year, reason = "test" },
            { kind = "war", faction = f, target = g, year = m.year, reason = "test" },
        })
        rel.war = wasWar
        local status = {}
        for i = #LiveHistory.directives - 2, #LiveHistory.directives do
            local d = LiveHistory.directives[i]
            status[d.kind] = d.status
        end
        self:check(status.fleet == "applied" and #ProjectManager:openOf(entry.leader.id, "BuildShip") > projectsBefore,
            "a fleet directive orders ships (%s)", tostring(status.fleet))
        self:check(status.expand == "applied" and #ConstructionSites.openOf(entry.leader) == 1
            and #entry.stations == stationsBefore, "an expand directive founds a station, none before it is built (%s, "
            .. "%d sites, %d -> %d stations)", tostring(status.expand), #ConstructionSites.openOf(entry.leader),
            stationsBefore, #entry.stations)
        self:check(status.war == "applied" and FactionManager:isHostile(entry.entity, LiveHistory.liveOf[g].entity),
            "a war directive makes the factions hostile (%s)", tostring(status.war))
        self:to("years")
    elseif self.phase == "years" then
        if m.year < self.year0 + 2 and self.frames < WAIT_FRAMES then return end
        self:check(m.year >= self.year0 + 2, "the history's years go on while the game runs (%d -> %d)", self.year0, m.year)
        Log.Info("LiveHistoryTest: the last tick took %.2f ms", LiveHistory.lastTickMs or -1)
        self:to("stale")
    elseif self.phase == "stale" then
        -- A year left from an ended game (`LiveHistorySystem:clear`) that ends after the next game's
        -- has started leaves that one current: here a stand-in for it is made current mid-year
        if not self.oldYear then
            if not LiveHistory.task and self.frames < WAIT_FRAMES then return end
            if not self:check(LiveHistory.task ~= nil, "a history year runs as a task") then return self:to("save") end
            self.oldYear, self.nextYear = LiveHistory.task, { isDone = function() return false end }
            LiveHistory.task = self.nextYear
            return
        end
        if not self.oldYear:isDone() and self.frames < WAIT_FRAMES then return end
        self:check(self.oldYear:isDone() and LiveHistory.task == self.nextYear,
            "a year that ends after another became current leaves that one current")
        LiveHistory.task = nil
        self:to("save")
    elseif self.phase == "save" then
        -- The history's section saves and loads with its market, the player's standing and the clock,
        -- through a save file.
        SaveGame.loadSchemas()
        local path = string.format("%s/live-history-test.save", os.getenv("TMPDIR") or "/tmp")
        local prices, events, year = m.market.price[1], #m.events, m.year
        local standing = m.player and m.player.standing[self.victim]
        local ticks = LiveHistory.state.ticks
        SaveGame.save(path)
        local save, err = SaveGame.read(path)
        os.remove(path)
        if self:check(save ~= nil, "the save reads back (%s)", tostring(err)) then
            SaveGame.sections["history"].load(SaveGame.sectionData(save, "history"), SaveContext("load"))
            LiveHistory.state.ticks = -1
            SaveGame.sections["strategy.clock"].load(SaveGame.sectionData(save, "strategy.clock"), SaveContext("load"))
            local m2 = model()
            self:check(m2 ~= m and m2.market and math.abs(m2.market.price[1] - prices) < 1e-9 and #m2.events == events and m2.year == year,
                "the history loads with its market and events (%d events, year %d)", #m2.events, m2.year)
            self:check(m2.player and m2.player.standing[self.victim] == standing, "and the player's standing")
            self:check(Chronicle.count(m2, LiveHistory.system) >= 2, "its chronicle is rebuilt")
            self:check(LiveHistory.state.ticks == ticks, "the live history's clock loads (%d ticks)", LiveHistory.state.ticks)
            m = m2
        end
        self.chronicle0 = Chronicle.count(model(), self.home)
        local there = quietestNeighbour(model(), self.home)
        self.away = there
        local ok, why = DevTools:jumpTo(there)
        self:check(ok, "a jump to a linked system starts (%s)", tostring(why))
        self:to("away")
    elseif self.phase == "away" then
        if (LiveHistory.system ~= self.away or self.frames < 60) and self.frames < WAIT_FRAMES then return end
        self:check(LiveHistory.system == self.away, "the system jumped to is linked (%s)", tostring(LiveHistory.system))
        self:check(Chronicle.count(model(), self.home) >= self.chronicle0, "the first system's chronicle is kept")
        DevTools:jumpTo(self.home)
        self:to("back")
    elseif self.phase == "back" then
        if (LiveHistory.system ~= self.home or self.frames < 120) and self.frames < WAIT_FRAMES then return end
        self:check(LiveHistory.system == self.home, "back home, the system is linked again")
        self:check(LiveHistory:linkedCount() >= 1, "with its factions (%d)", LiveHistory:linkedCount())
        self:setMapMode(2)
        self:to("map")
    elseif self.phase == "map" then
        if self.frames == 30 and SHOTS then self.shot = string.format("%s/live-history-overview.png", SHOTS) end
        if self.frames < 40 then return end
        self:setMapMode(0)
        return self:finish()
    end
end

return LiveHistoryTest

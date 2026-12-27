-- Trade convoys in a living system (doc/script/convoys.md): starts the Galaxy scenario with its history and
-- economy, near a faction that has a convoy worth sending through a gate, and checks that:
-- - it sends one: cargo ships that load real goods at its stations, guards of its own, and an escort
--   contract on the job board, which the player takes;
-- - a save and a load on the way keep the convoy, its ships' parts in it, its cargo and the contract;
-- - marauders gather in front of the gate, set on its guards, and are let go once it is through or its
--   guards are gone;
-- - its cargo ships get to the gate together (`TOGETHER_S`), and all of them cross; how each
--   flew is logged, both ways: how long and how fast in the scene ("flown") and as a virtual ship;
-- - there the player, who flew with it, is paid, and the ships go through as records with their cargo;
-- - it trades in the other system out of and into that system's stock, comes back out of the gate, sells what
--   it brought, and its ships are its faction's again;
-- - a neighbour's convoy comes out of the gate; its leading ship gives up to the player and is out of it, and
--   the others go on; and when the player leaves the system, it goes on as a record with the ships it has left.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr.exe Economy/ConvoySceneTest
local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local ConvoyConfig      = require('Config.Economy.ConvoyConfig')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents    = require('Modules.Core.Components')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local LiveHistory       = require('Modules.Strategy.Systems.LiveHistorySystem')
local PlayerContracts   = require('Modules.Player.Managers.PlayerContracts')
local ContractSystem    = require('Modules.Player.Systems.PlayerContractSystem')
local ConvoyShips       = require('Modules.Convoys.Managers.ConvoyShips')
local ConvoySystem      = require('Modules.Convoys.Systems.ConvoySystem')
local ConvoyMember      = require('Modules.Convoys.Components').Member
local SurrenderSystem   = require('Modules.Factions.Systems.SurrenderSystem')
local DormantShips      = require('Modules.Presence').DormantShips
local GameSave          = require('States.GameSave')
local SimPacing         = require('States.App.Tests.Support.SimPacing')
local Nav               = require('Modules.Navigation')
local Game              = require('States.App.LTheoryRedux')

---@class ConvoySceneTest: LimitTheoryRedux
local ConvoySceneTest = Subclass("ConvoySceneTest", Game)

local SLOT = "test-convoy"
local TIME_SCALE, LOG_S = 16, 60
-- Simulated seconds a step may take before it counts as failed; the ones with a flight between stations or to
-- a gate, more.
local STEP_S, FLIGHT_S = 900, 2600
local FLIGHTS = { load = true, outbound = true, home = true }
-- Simulated seconds between the first cargo ship at the gate and the last, for a convoy that flies as one.
local TOGETHER_S = 15
-- Raiders put into the system.
local RAIDERS = 3

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
ConvoySceneTest.autostartScenario = scenario
ConvoySceneTest.autostartSeed = 7

function ConvoySceneTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ConvoySceneTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ConvoySceneTest: FAILED: " .. what, ...)
    end
    return ok
end

---Whether the convoy is still there; only the lack of it is news.
function ConvoySceneTest:still(convoy, what)
    return convoy ~= nil or self:check(false, what)
end

function ConvoySceneTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("ConvoySceneTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function ConvoySceneTest:go(step)
    Log.Info("ConvoySceneTest: step %s", step)
    self.step, self.stepStart, self.logAt = step, MarketplaceSystem:now(), 0
end

function ConvoySceneTest:elapsed() return MarketplaceSystem:now() - (self.stepStart or MarketplaceSystem:now()) end

function ConvoySceneTest:onInit()
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    -- Only the convoys the test sends set off, and they don't stay long on the other side.
    ConvoyConfig.maxHere = 0
    ConvoyConfig.jumpS, ConvoyConfig.tradeS = 20, 20
    ConvoyConfig.raidValue = 0
    Game.onInit(self)
end

function ConvoySceneTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

---@return Convoy|nil
function ConvoySceneTest:convoy() return self.key and ConvoySystem.convoys[self.key] or nil end

function ConvoySceneTest:members(role) return ConvoyShips.membersOf(self.key, role) end

---The units aboard the convoy's cargo ships in the scene, and aboard its records.
function ConvoySceneTest:cargo()
    local live, far = 0, 0
    for _, m in ipairs(self:members("cargo")) do
        for _, c in ipairs(ConvoyShips.cargoOf(m.ship)) do live = live + c.count end
    end
    for _, ship in ipairs((self:convoy() or { ships = {} }).ships) do
        for _, c in ipairs(ship.cargo) do far = far + c.count end
    end
    return live, far
end

---Keeps the player's ship by the convoy's first cargo ship, as an escort would fly, and whole.
function ConvoySceneTest:escort()
    local contract = PlayerContracts:current()
    local ward = contract and Registry:alive(contract.wardId)
    if not ward then return end
    local p = EntityPosition.Get(ward)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(Position(p.x, p.y + ScaleConfig:toGameUnits(600, "starSystem"), p.z))
    local health = self.playerShip:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth())
end

---How a cargo ship flew: its seconds, mean and best speed in the scene and as a virtual ship.
function ConvoySceneTest:logFlight(flight, how)
    flight.done = true
    local parts = {}
    for _, mode in ipairs({ "flown", "virtual" }) do
        local m = flight[mode]
        parts[#parts + 1] = string.format("%s %.0f s, mean %.0f km/s, best %.0f km/s", mode, m.s,
            m.s > 0 and m.m / m.s / 1000 or 0, m.best / 1000)
    end
    Log.Info("ConvoySceneTest:   flight %s, %s: %s after %.0f s, %.0f km off: %s", flight.leg, flight.name, how,
        flight.at - flight.from, flight.off / 1000, table.concat(parts, "; "))
end

---Measures how each cargo ship flies a leg, until it is within `reach` metres of `place`: by how far it got in each
---frame, in the scene or as a virtual ship (`DormantShipSystem`).
---@param leg string
---@param place Position
---@param reach number
function ConvoySceneTest:track(leg, place, reach)
    local now = MarketplaceSystem:now()
    self.flights = self.flights or {}
    for _, m in ipairs(self:members("cargo")) do
        local p, mode = ConvoyShips.at(m.ship), DormantShips:isDormant(m.ship) and "virtual" or "flown"
        local at, key = Position(p.x, p.y, p.z), leg .. m.ship.id
        local flight = self.flights[key]
        if not flight then
            flight = { leg = leg, name = tostring(m.ship), from = now, mode = mode, place = at, at = now, off = 0,
                flown = { s = 0, m = 0, best = 0 }, virtual = { s = 0, m = 0, best = 0 } }
            self.flights[key] = flight
            Log.Info("ConvoySceneTest:   flight %s, %s: sets off %s", leg, flight.name, mode)
        end
        local dt = now - flight.at
        if not flight.done and dt > 0 then
            local went, by = ConvoyShips.metres(at, flight.place), flight[mode]
            by.s, by.m, by.best = by.s + dt, by.m + went, math.max(by.best, went / dt)
            flight.place, flight.at, flight.off = at, now, ConvoyShips.metres(at, place)
            if mode ~= flight.mode then
                flight.mode = mode
                Log.Info("ConvoySceneTest:   flight %s, %s: %s from %.0f s on, %.0f km off", leg, flight.name, mode,
                    now - flight.from, flight.off / 1000)
            end
            if flight.off <= reach then self:logFlight(flight, "there") end
        end
    end
end

---How a ship's flight stands: its docking, the order it flies, its drive and its own speed.
---@param ship Entity
---@return string
local function flightOf(ship)
    local docking, queue = ship:get(require('Modules.Docking.Components').Docking), ship:get(Nav.Components.OrderQueue)
    local order = queue and queue:head() and Registry:getEntityById(queue:head())
    local progress = order and order:get(Nav.Components.OrderProgress)
    local drive = ship:get(require('Modules.Constructs.Components').TravelDrive)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local function km(units) return ScaleConfig:toRealMeters(units, "starSystem") / 1000 end
    return string.format("docking %s, order %s %s, %.0f km left, drive %s x%.3g, %.3g km/s",
        docking and docking:getPhase() or "-", order and order:get(Nav.Components.NavOrder):getKind() or "-",
        order and Nav.status(order) or "-",
        km(progress and progress.distanceLeft or 0), drive and drive:getState() or "-",
        drive and drive:getCurrentMult() or 0, body and km(body:getVelocity():length()) or -1)
end

---The convoy's stage and where its ships are, now and then.
function ConvoySceneTest:report()
    if self:elapsed() < (self.logAt or 0) then return end
    self.logAt = self:elapsed() + LOG_S
    local convoy = self:convoy()
    if not convoy then return end
    local live, far = self:cargo()
    local lead = self:members("cargo")[1]
    local place = convoy.to and ConvoySystem:gatePoint(convoy.to)
    Log.Info("ConvoySceneTest:   %.0f s: %s, %d cargo ships, %d guards, %d raiders (%s), %d + %d units, "
        .. "lead %s, %.0f km off", self:elapsed(), convoy.stage, #self:members("cargo"), #self:members("guard"),
        #self:members("raider"), tostring(convoy.raid), live, far,
        lead and tostring(ConvoyShips.agentOf(lead.ship).activity) or "none",
        lead and place and ConvoyShips.metres(ConvoyShips.at(lead.ship), place) / 1000 or -1)
    for _, role in ipairs({ "cargo", "guard", "raider" }) do
        for _, m in ipairs(self:members(role)) do
            local combat = m.ship:get(require('Modules.Factions.Components').CombatAgent)
            local agent = ConvoyShips.agentOf(m.ship)
            Log.Info("ConvoySceneTest:     %s %s (%s): %.0f km behind, %s, %s; %s", role, tostring(m.ship),
                DormantShips:isDormant(m.ship) and "virtual" or "flown",
                lead and ConvoyShips.metres(ConvoyShips.at(m.ship), ConvoyShips.at(lead.ship)) / 1000 or -1,
                tostring(agent and agent.command), tostring(combat and combat.activity or agent and agent.activity),
                flightOf(m.ship))
        end
    end
end

---Sends a convoy of any faction here to any neighbour, as the system would when one is due.
---@return Convoy|nil, SpawnedFaction|nil
function ConvoySceneTest:send()
    local ids = {}
    for id in pairs(LiveHistory.liveOf) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, there in ipairs(ConvoySystem:neighbours()) do
        for _, id in ipairs(ids) do
            local entry = LiveHistory.liveOf[id]
            if not FactionManager:isMarauders(entry.entity) and not entry.visiting then
                local convoy = ConvoySystem:sendOut(id, entry, there, MarketplaceSystem:now())
                if convoy then return convoy, entry end
            end
        end
    end
end

---The factions here that only visit.
---@return integer
function ConvoySceneTest:visiting()
    local count = 0
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if entry.visiting then count = count + 1 end
    end
    return count
end

---Marauders at a place, at war with the convoy's faction.
function ConvoySceneTest:raiders(faction, at)
    local band, chief = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, name = "Test Raiders",
        seed = 3, credits = 50000 })
    FactionManager:setRelation(band, faction, -1)
    -- They come from beyond the system: they keep no fleet here, which a save keeps too.
    SpawnerSystem:factionEntryOf(chief).visiting = true
    self.visitors = self:visiting()
    for i = 1, RAIDERS do
        SpawnerSystem:spawnAgent({ kind = "Fighter", owner = chief,
            position = Position(at.x, at.y + ScaleConfig:toGameUnits(800 * i, "starSystem"), at.z) })
    end
end

-- Saving and loading run between frames (`onInput`), the rest in the simulation.
function ConvoySceneTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.done or self.step ~= "save" then return end
    if not self.saveStarted then
        self.saveStarted = true
        local live = self:cargo()
        local convoy = self:convoy()
        self.saved = { cargo = live, purse = convoy.purse, stage = convoy.stage, ships = #self:members("cargo"),
            guards = #self:members("guard"), payout = (PlayerContracts:current() or {}).payout }
        self:check(self:saveGame(SLOT, { name = "ConvoySceneTest", quiet = true }), "the game starts saving on the way")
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

---Has the leaders think, as they do every tick of the history, until one has a convoy sent. The convoy goes its way
---out of the test's: its ships are free again.
---@return boolean done
function ConvoySceneTest:leaderSends()
    if self.leaderSent ~= nil then return true end
    ConvoyConfig.maxHere = 1
    for _, d in ipairs(LiveHistory.directives) do
        if d.kind == "convoy" and d.status == "applied" then
            self.leaderSent = true
            self:check(#ConvoySystem:all() == 1, "a leader sends a convoy (%s)", d.reason)
        end
    end
    if self.leaderSent == nil and self:elapsed() > 240 then
        self.leaderSent = false
        self:check(false, "a leader sends a convoy")
        for _, d in ipairs(LiveHistory.directives) do
            Log.Info("ConvoySceneTest:   %s of faction %d: %s, %s (%s)", d.kind, d.faction, d.status, tostring(d.why),
                d.reason)
        end
    end
    if self.leaderSent == nil then
        if not LiveHistory:yearUnderWay() and self:elapsed() >= (self.thinkAt or 0) then
            self.thinkAt = self:elapsed() + 20
            LiveHistory:tick(20)
        end
        return false
    end
    ConvoyConfig.maxHere = 0
    for _, convoy in ipairs(ConvoySystem:all()) do ConvoySystem:finish(convoy, "the test sends its own") end
    return true
end

local STEPS = {}

function STEPS.start(self)
    if not LiveHistory.system or not LiveHistory:model() or #SpawnerSystem.pending > 0 then return end
    -- The market makers post their first orders.
    if self:elapsed() < 30 then return end
    if not self.funded then
        self.funded = true
        self:check(#ConvoySystem:neighbours() > 0, "the system has working gates (%d)", #ConvoySystem:neighbours())
        for _, entry in pairs(LiveHistory.liveOf) do
            AccountManager:deposit(AccountManager:accountOf(entry.leader), 200000, "test")
        end
    end
    if not self:leaderSends() then return end
    -- A look every ten seconds: ships come free as they finish their jobs.
    if self:elapsed() < (self.sendAt or 0) then return end
    self.sendAt = self:elapsed() + 10
    local convoy, entry = self:send()
    if not convoy then return end
    self.key, self.entry, self.away, self.home = convoy.key, entry, convoy.away, convoy.home
    -- Escort work asks for a friendly standing with the faction that pays for it.
    require('Modules.Factions.Managers.Reputation'):raise(entry.entity, 0.5)
    self:check(#self:members("cargo") >= ConvoyConfig.cargoShips[1], "a convoy gathers (%d cargo ships for system %d)",
        #self:members("cargo"), convoy.away)
    self:go("hired")
end

function STEPS.hired(self)
    -- The contract is on the board a project check after it was posted.
    local wards = {}
    for _, m in ipairs(self:members("cargo")) do wards[m.ship.id] = true end
    for _, row in ipairs(PlayerContracts:open()) do
        local contract = require('Modules.Projects.Managers.ProjectManager'):dataOf(row.project).contract
        if row.kind == "escort" and wards[contract.ward] then
            self:check(PlayerContracts:accept(row), "the player takes the escort contract (%d credits)", row.pay)
            return self:go("load")
        end
    end
    if self:elapsed() < 60 then return end
    self:check(false, "an escort contract the player may take is on the board")
    self:go("load")
end

function STEPS.load(self)
    self:escort()
    local convoy = self:convoy()
    if not self:still(convoy, "the convoy still stands as it loads") then return self:finish() end
    if convoy.stage ~= "outbound" then return end
    local live = self:cargo()
    self:check(live > 0, "it sets off with goods of the system's stations aboard (%d units)", live)
    self:check(convoy.value > 0, "worth %d credits", math.floor(convoy.value))
    local gate = self.gates[convoy.to]
    self:raiders(self.entry.entity, EntityPosition.Get(gate))
    self:go("save")
end

function STEPS.loaded(self)
    local convoy = self:convoy()
    if not self:still(convoy, "the load keeps the convoy") then return self:finish() end
    local live = self:cargo()
    local contract = PlayerContracts:current()
    self:check(convoy.stage == self.saved.stage and convoy.purse == self.saved.purse,
        "at its stage (%s), with its purse", convoy.stage)
    self:check(#self:members("cargo") == self.saved.ships and #self:members("guard") == self.saved.guards,
        "its ships (%d of %d) and guards (%d of %d)", #self:members("cargo"), self.saved.ships, #self:members("guard"),
        self.saved.guards)
    self:check(live == self.saved.cargo, "and its cargo (%d of %d units)", live, self.saved.cargo)
    self:check(self:visiting() == self.visitors, "the factions that only visit still do (%d of %d)", self:visiting(),
        self.visitors)
    if self.saved.payout then
        self:check(contract ~= nil and contract.payout == self.saved.payout, "the player is still its escort")
    end
    self.entry = ConvoySystem:entryOf(convoy)
    self:go("outbound")
end

function STEPS.outbound(self)
    local convoy = self:convoy()
    if not self:still(convoy, "the convoy gets to its gate") then return self:finish() end
    self:escort()
    self.gathered = math.max(self.gathered or 0, #self:members("raider"))
    -- It is looked at once whether raiders gather; again here, till the ones put in have their captains.
    if self.gathered == 0 and convoy.raid == "over" and self:elapsed() < 60 then convoy.raid = nil end
    if convoy.raid == "strike" and not self.struck then
        self.struck = true
        local fighting = 0
        for _, m in ipairs(self:members("raider")) do
            local agent = ConvoyShips.agentOf(m.ship)
            if agent and agent.command == "attack" then fighting = fighting + 1 end
        end
        -- With no guard left they are let go at once.
        self:check(fighting > 0 or #self:members("guard") == 0, "the raiders set on its guards (%d)", fighting)
    end
    -- How long its last cargo ship is behind the leading one at the gate.
    local place = convoy.to and ConvoySystem:gatePoint(convoy.to)
    if place then self:track("out", place, ConvoyConfig.atGateM) end
    if convoy.atGate and place and not self.lagS then
        local all = true
        for _, m in ipairs(self:members("cargo")) do
            all = all and ConvoyShips.metres(ConvoyShips.at(m.ship), place) <= ConvoyConfig.atGateM
        end
        if all then self.lagS = MarketplaceSystem:now() - convoy.atGate end
    end
    if convoy.stage == "outbound" then
        ContractSystem.lastResult = nil
        return
    end
    self:check(self.lagS ~= nil and self.lagS <= TOGETHER_S,
        "its last cargo ship is at the gate %.0f s after the first", self.lagS or -1)
    self.toCross = #self:members("cargo")
    self:check(self.gathered >= ConvoyConfig.raidersLeast, "raiders gathered for it (%d)", self.gathered)
    self:check(self.struck == true, "and struck")
    self:go("crossing")
end

function STEPS.crossing(self)
    local convoy = self:convoy()
    if not self:still(convoy, "the convoy gets through its gate") then return self:finish() end
    if convoy.stage == "crossing" then return end
    if self.saved.payout then
        local result = ContractSystem.lastResult
        self:check(result ~= nil and result.paid > 0, "the player is paid for the escort (%s)",
            result and tostring(result.why or result.paid) or "nothing")
    end
    local live, far = self:cargo()
    self:check(convoy.stage == "transit" and #self:members("cargo") == 0 and live == 0,
        "none of it is left in the scene")
    self:check(#self:members("raider") == 0, "the raiders are let go as it is through")
    local through = 0
    for _, ship in ipairs(convoy.ships) do
        if ship.role == "cargo" then through = through + 1 end
    end
    self:check(through == self.toCross, "every cargo ship crossed (%d of %d)", through, self.toCross)
    self:check(#convoy.ships > 0 and far > 0, "%d ships are on their way with %d units", #convoy.ships, far)
    self.crossed = #convoy.ships
    self:countsAway(convoy)
    self:go("away")
end

---With the convoy away, the history's next tick counts its ships as the faction's still.
---@param convoy Convoy
function ConvoySceneTest:countsAway(convoy)
    local function sampled()
        for _, entry in ipairs(LiveHistory:sample()) do
            if entry.faction == convoy.faction then return entry.ships end
        end
        return 0
    end
    local away, HullClasses = 0, require('Shared.Economy.HullClasses')
    for _, ship in ipairs(convoy.ships) do away = away + HullClasses:weightOf(ship.kind) end
    local with, records = sampled(), convoy.ships
    convoy.ships = {}
    local without = sampled()
    convoy.ships = records
    self:check(away > 0 and with - without == away, "the history still counts the hulls away (%d of %d)",
        with - without, away)
end

function STEPS.away(self)
    local convoy = self:convoy()
    if not self:still(convoy, "the convoy comes back") then return self:finish() end
    if convoy.stage == "trading" and not self.farCredits then
        self.farCredits = LiveHistory:model().systems[convoy.system].credits
    end
    if not convoy.back then return end
    self:check(self.farCredits ~= nil and LiveHistory:model().systems[self.away].credits ~= self.farCredits,
        "it traded with the other system")
    self:go("home")
end

function STEPS.home(self)
    local convoy = self:convoy()
    if convoy and convoy.stage == "inbound" and not self.cameOut then
        self.cameOut = true
        local count = #self:members("cargo") + #self:members("guard")
        self:check(count == self.crossed, "it comes out of the gate again (%d of %d ships)", count, self.crossed)
        for _, m in ipairs(self:members("cargo")) do
            self:check(FactionManager:factionOf(m.ship).id == self.entry.entity.id, "%s is its faction's",
                tostring(m.ship))
            self.back = self.back or {}
            table.insert(self.back, m.ship.id)
        end
    end
    if convoy and convoy.stage == "inbound" and convoy.point then
        local point = convoy.point
        self:track("home", Position(point.x, point.y, point.z), ConvoyConfig.gatheredM)
    elseif self.flights then
        -- Its leading ship is by its station: the others fly on to theirs from where they are.
        for _, flight in pairs(self.flights) do
            if not flight.done then self:logFlight(flight, "on the way still") end
        end
        self.flights = nil
    end
    if convoy then return end
    self:check(self.cameOut == true, "it was here before it ended")
    local free, alive = 0, 0
    for _, id in ipairs(self.back or {}) do
        local ship = Registry:alive(id)
        if ship then alive = alive + 1 end
        local agent = ship and ConvoyShips.agentOf(ship)
        if agent and not agent.command and not ship:get(ConvoyMember) then
            free = free + 1
        end
    end
    self:check(free > 0 and free == alive, "home, its ships work for their faction again (%d of %d)", free,
        #(self.back or {}))
    self:go("neighbour")
end

function STEPS.neighbour(self)
    if not self.sent then
        -- What the stations here bid for differs from run to run, and is worth about `minValue` in all.
        ConvoyConfig.minValue = 1000
        for _, there in ipairs(ConvoySystem:neighbours()) do
            local convoy = ConvoySystem:sendIn(there, MarketplaceSystem:now())
            if convoy then
                self.sent, self.key, self.from = true, convoy.key, there
                self.sentShips = #convoy.ships
                break
            end
        end
        if not self.sent and self:elapsed() > 120 then
            self:check(false, "a neighbour has a convoy worth sending (%d neighbours)", #ConvoySystem:neighbours())
            return self:finish()
        end
        return
    end
    local convoy = self:convoy()
    if not self:still(convoy, "the neighbour's convoy arrives") then return self:finish() end
    if convoy.stage ~= "inbound" then return end
    local count = #self:members("cargo") + #self:members("guard")
    self:check(count == self.sentShips, "a neighbour's convoy comes out of its gate (%d of %d ships)", count,
        self.sentShips)
    -- Its leading ship, badly hit, gives up to the player.
    local lead = self:members("cargo")[1].ship
    DormantShips:wake(lead)
    local health = lead:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth() * 0.1)
    self:check(SurrenderSystem:giveUp(lead, self.playerShip) ~= nil, "%s gives up to the player", tostring(lead))
    self.lost, self.leaving = lead, count - 1
    self:go("surrendered")
end

function STEPS.surrendered(self)
    -- The convoy's next steps.
    if self:elapsed() < 4 * ConvoyConfig.tickS then return end
    local lead = self:members("cargo")[1]
    local agent = Registry:hasEntity(self.lost) and ConvoyShips.agentOf(self.lost)
    self:check(agent and agent.command == "hold" and agent.commandHoldsFire and not self.lost:get(ConvoyMember),
        "the ship that gave up is out of the convoy and holds")
    if not self:check(lead ~= nil and self:convoy() ~= nil, "the others go on") then return self:finish() end
    self:check(lead.ship ~= self.lost and #self:members("cargo") + #self:members("guard") == self.leaving,
        "led by the next one (%s)", tostring(lead.ship))
    for _, m in ipairs(self:members("guard")) do
        local guard = ConvoyShips.agentOf(m.ship)
        self:check(guard ~= nil and guard.commandTargetId ~= self.lost.id, "its guard no longer guards it")
    end
    self.there = self.galaxySystem
    local ok, why = self:switchSystem(self.from, true)
    if not self:check(ok, "the player leaves for system %d (%s)", self.from, tostring(why)) then
        return self:finish()
    end
    self:go("left")
end

function STEPS.left(self)
    if self.galaxySystem ~= self.from then return end
    local convoy = self:convoy()
    self:check(convoy ~= nil and convoy.stage == "trading", "the convoy goes on without the player (%s)",
        convoy and convoy.stage or "gone")
    self:check(convoy ~= nil and #convoy.ships == self.leaving, "with its ships (%d of %d)",
        convoy and #convoy.ships or 0, self.leaving)
    local left = 0
    for _ in Registry:view(ConvoyMember) do left = left + 1 end
    self:check(left == 0, "and leaves no ship behind (%d)", left)
    if not convoy then return self:finish() end
    -- As one that had sold there and was loading for home as the player left; who returns at once.
    convoy.back, convoy.sold = true, true
    local ok, why = self:switchSystem(self.there, true)
    if not self:check(ok, "the player returns (%s)", tostring(why)) then return self:finish() end
    self:go("returned")
end

function STEPS.returned(self)
    if self.galaxySystem ~= self.there then return end
    local convoy = self:convoy()
    if not self:still(convoy, "the convoy is back in sight") then return self:finish() end
    if convoy.stage == "trading" then return end
    self:check((convoy.stage == "load" or convoy.stage == "gather" or convoy.stage == "outbound") and convoy.back
        and convoy.to == convoy.home, "it loads for home, and sells nothing back (%s)", convoy.stage)
    local escorts, most = {}, 0
    for _, data in Registry:view(require('Modules.Projects.Components').Project) do
        local ward = data.kind == "Escort" and data:isOpen() and data.target.ward
        if ward then
            escorts[ward] = (escorts[ward] or 0) + 1
            most = math.max(most, escorts[ward])
        end
    end
    self:check(most == 1, "it hires one escort for a cargo ship, not two (%d at most)", most)
    self:finish()
end

function ConvoySceneTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.saveJob or self.historyTimelapse then return end
    if self.step == "save" then return end
    self.step = self.step or "start"
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    local most = FLIGHTS[self.step] and FLIGHT_S or STEP_S
    if self:elapsed() > most then
        self:check(false, "step '%s' in time (%s)", self.step, (self:convoy() or {}).stage or "no convoy")
        return self:finish()
    end
    self:report()
    STEPS[self.step](self)
end

return ConvoySceneTest

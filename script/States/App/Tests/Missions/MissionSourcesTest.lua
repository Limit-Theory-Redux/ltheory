-- The mission sources in a generated world with an economy. A laden ship of a faction is lost 8 km
-- from the player's, to a ship hostile to the player, on its way to a station that buys its cargo:
-- its owner opens a Recover project, whose contract the player sees on the board; tracked, the
-- contract is a mission whose first step marks the region to search, done when the player reaches
-- the wreck; selling the cargo at the station pays the contract a unit, until all is sold. Examining the wreck hands a
-- lead from its log (take its cargo to a buyer, then hunt its killer, those steps hidden) and the
-- wreck tutorial, whose steps are done as the player uses what they name; it is handed once. With
-- Settings > Interface > Tutorials off a tutorial is not handed; on, it is, and skipping it ends it.
-- A patrol the player took is a mission until it is served, also when its project ends first; docked
-- at its post or at a sweep's hotspot, the ship is not on post.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MISSIONS_SEED   the universe seed (default 7)

local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local Query             = require('Shared.Query.Query')
local QueryKinds        = require('Shared.Query.QueryKinds')
local WorldEvents       = require('Shared.Helpers.WorldEvents')
local StartPrices       = require('Shared.Economy.StartPrices')
local Missions          = require('Modules.Missions')
local MissionHud        = require('Modules.Missions.Managers.MissionHud')
local ContractMissions  = require('Modules.Missions.Sources.ContractMissions')
local MissionSteps      = require('Modules.Missions.Managers.MissionSteps')
local Docking           = require('Modules.Docking.Components')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local Economy           = require('Modules.Economy.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local WreckSystem       = require('Modules.Salvage.Systems.WreckSystem')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local ProjectSystem     = require('Modules.Projects.Systems.ProjectSystem')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerContracts   = require('Modules.Player.Managers.PlayerContracts')
local PlayerTrade       = require('Modules.Player.Managers.PlayerTrade')
local SimPacing         = require('States.App.Tests.Support.SimPacing')

local MissionManager, MissionSystem = Missions.Manager, Missions.System

---@class MissionSourcesTest: LimitTheoryRedux
local MissionSourcesTest = Subclass("MissionSourcesTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
MissionSourcesTest.autostartScenario = scenario
MissionSourcesTest.autostartSeed = tonumber(os.getenv('LTHEORY_MISSIONS_SEED')) or 7

local TIME_SCALE = 4
-- Frames before the loss: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 30
-- Simulated seconds a phase may take.
local PHASE_S = 120

function MissionSourcesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("MissionSourcesTest: FAILED: " .. what, ...)
    end
end

function MissionSourcesTest:finish()
    self.phase = "done"
    Log.Info("MissionSourcesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- Helpers ------------------------------------------------------------------------------------------------

local function ship() return PlayerManager:getShip() end

local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

local function missionsOf(kind)
    local out = {}
    for _, mission in ipairs(MissionManager:all()) do
        if MissionManager:dataOf(mission).kind == kind then out[#out + 1] = mission end
    end
    return out
end

local function currentKind(mission)
    local step = MissionManager:dataOf(mission):currentStep()
    return step and step.kind
end

---An ore field's item that a station friendly to the player buys, and that station.
local function tradeRoute()
    local ctx = Query.context({ player = ship() })
    for _, field in ipairs(SpawnerSystem.fields or {}) do
        local found = Query.select({ kind = "station",
            where = { { "buys", item = field.item, atLeast = 1 }, { "hostileToPlayer", is = false } } }, ctx)
        if found[1] then return field.item, found[1] end
    end
    return nil, nil
end

-- Phases -------------------------------------------------------------------------------------------------

function MissionSourcesTest:onInit()
    self.passed, self.failed, self.frames = 0, 0, 0
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    self.phase = "settle"
end

function MissionSourcesTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function MissionSourcesTest:go(phase)
    self.phase, self.since = phase, MarketplaceSystem:now()
end

function MissionSourcesTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    self.frames = self.frames + 1
    local ok, err = xpcall(function() self:step() end, debug.traceback)
    if not ok then
        self:check(false, "phase %s ran: %s", tostring(self.phase), tostring(err))
        self:finish()
    end
end

function MissionSourcesTest:step()
    local phase = self.phase
    if phase == "settle" then
        -- The stations' bids come in as the economy starts: the loss waits for one to sell to.
        if self.frames < SETTLE_FRAMES then return end
        self.since = self.since or MarketplaceSystem:now()
        if tradeRoute() then return self:loseShip() end
        if MarketplaceSystem:now() - self.since > PHASE_S then
            self:check(false, "a station friendly to the player buys an ore field's item in time")
            return self:finish()
        end
        return
    elseif phase == "done" then
        return
    end
    if self.since and MarketplaceSystem:now() - self.since > PHASE_S then
        self:check(false, "phase %s ends in time", phase)
        return self:finish()
    end
    if phase == "posting" then
        local data = ProjectManager:dataOf(self.project)
        if data and data.contract then self:trackContract() end
    elseif phase == "search" then
        if currentKind(self.recovery) ~= "Search" then self:checkFound() end
    end
end

---A laden faction ship is lost 8 km off, to a hostile ship, on its way to a station that buys its cargo.
function MissionSourcesTest:loseShip()
    local item, station = tradeRoute()
    local faction = SpawnerSystem:getFactions()[1]
    self:check(item ~= nil and faction ~= nil, "the world has a trade route and a faction")
    if not (item and faction) then return self:finish() end
    self.item, self.station = item, station
    local owner = faction.leader
    AccountManager:deposit(AccountManager:accountOf(owner), 20000, "test")
    local units = math.max(3, math.ceil(450 / math.max(StartPrices:of(item) or 1, 1)) + 1)
    local ctx = Query.context({ player = ship() })
    self.raider = Query.select({ kind = "ship", where = { { "hostileToPlayer" } }, near = "player", order = "nearest" }, ctx)[1]
    local here = QueryKinds.positionOf(ship())
    local offset = ScaleConfig:toGameUnits(8e3, "starSystem")
    local cargo = { [item] = units }
    self.wreck = WreckSystem:wreck({ kind = "Hauler", seed = 11, name = "Test Hauler",
        position = Position(here.x + offset, here.y, here.z), velocity = Vec3d(0, 0, 0), rotation = Quat.Identity(),
        cargo = cargo, record = {
            name = "Test Hauler", kind = "Hauler", owner = owner, cargo = cargo, jobKind = "haul", jobItem = item,
            jobTo = station, killer = self.raider, killerFaction = self.raider and FactionManager:factionOf(self.raider),
            lostAt = MarketplaceSystem:now(),
        } })
    self.units = units
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Recover" and data.target.wreck == self.wreck.id then self.project = project end
    end
    self:check(self.project ~= nil, "the owner opens a Recover project for the lost cargo")
    if not self.project then return self:finish() end
    self:go("posting")
end

---A sweep the player holds counts no time while the ship is docked at its hotspot.
function MissionSourcesTest:checkDockedSweep()
    local threats = require('Modules.Factions.Systems.ThreatSystem')
    local system = require('Modules.Player.Systems.PlayerContractSystem')
    local here = bodyOf(ship()):getPos()
    local hotspots = threats:getHotspots()
    local before = #hotspots
    threats:addDanger(here, 5)
    local spot
    for _, s in ipairs(hotspots) do
        if not spot or Position(s.x, s.y, s.z):distance(here) < Position(spot.x, spot.y, spot.z):distance(here) then
            spot = s
        end
    end
    local operations = require('Modules.Player.Managers.PlayerOperations')
    local name = operations:projectName({ kind = "Secure", target = { spot = spot.id } })
    self:check(name == "Secure hotspot " .. -spot.id, "a hotspot goes by a positive number: '%s'", name)
    local contract = require('Modules.Player.Components').Contract({ kind = "sweep", spotId = spot.id,
        duration = 150, expiresAt = MarketplaceSystem:now() + 600 })
    bodyOf(ship()):setPos(Position(spot.x, spot.y, spot.z))
    local docking = ship():add(Docking.Docking(self.station.id, 1))
    docking:setPhase(Enums.DockingPhase.Docked)
    system:follow(ship(), contract, 10)
    self:check(contract.onPost == 0, "a sweep counts no time docked (%s)", tostring(contract.onPost))
    ship():remove(Docking.Docking)
    system:follow(ship(), contract, 10)
    self:check(contract.onPost == 10, "and counts it undocked (%s)", tostring(contract.onPost))
    -- The hotspot made here goes: it belongs to no faction.
    if #hotspots > before then table.remove(hotspots) end
end

---A patrol taken docked at its post, whose project ends before it is served.
function MissionSourcesTest:checkPatrol()
    AccountManager:deposit(AccountManager:accountOf(self.station), 5000, "test")
    require('Modules.Factions.Systems.ThreatSystem').threat[self.station.id] = 6
    local project = ProjectManager:create({ kind = "Secure", ownerId = self.station.id, budget = 3000,
        target = { station = self.station.id, level = 1, calmS = 30 } })
    require('Modules.Projects.Managers.ProjectMethods').plan(project, ProjectManager:dataOf(project))
    bodyOf(ship()):setPos(QueryKinds.positionOf(self.station))
    local docking = ship():add(Docking.Docking(self.station.id, 1))
    docking:setPhase(Enums.DockingPhase.Docked)
    for _, row in ipairs(PlayerContracts:open()) do
        if row.project == project then PlayerContracts:accept(row) end
    end
    local mission, contract = ContractMissions.missionOf(project), PlayerContracts:current()
    self:check(mission ~= nil and contract ~= nil and currentKind(mission) == "Reach",
        "a patrol taken docked at its post is still to be reached")
    ship():remove(Docking.Docking)
    if not (mission and contract) then return end
    local view = MissionManager:viewOf(mission)
    MissionSystem:result(view, MissionSteps.get("Reach").check(view.data:currentStep(), view, 0))
    self:check(currentKind(mission) == "Contract", "undocked, it is to be served (%s)", tostring(currentKind(mission)))
    ProjectManager:finish(project, "done")
    self:check(MissionManager:dataOf(mission).status == "active", "its project over, the patrol goes on (%s)",
        MissionManager:dataOf(mission).status)
    contract.onPost = contract.duration
    require('Modules.Player.Systems.PlayerContractSystem'):follow(ship(), contract, 0)
    self:check(MissionManager:dataOf(mission).status == "complete", "served, it is complete (%s)",
        MissionManager:dataOf(mission).status)
end

---The Recover contract is on the board; tracked, it is a mission whose first step marks the region.
function MissionSourcesTest:trackContract()
    local row
    for _, r in ipairs(PlayerContracts:open()) do
        if r.project == self.project then row = r end
    end
    self:check(row ~= nil and row.kind == "recover" and row.playable and row.units == self.units,
        "the board shows the recovery contract, playable, for the units lost (%s)", row and tostring(row.units) or "none")
    self.recovery = ContractMissions.track(self.project, "recover")
    self:check(self.recovery ~= nil and MissionManager:dataOf(self.recovery).kind == "ContractRecover",
        "tracking the contract makes it a mission")
    if not self.recovery then return self:finish() end
    self:check(MissionSystem:tracked() == self.recovery, "it is the tracked mission")
    self:check(ContractMissions.track(self.project, "recover") == self.recovery, "tracking it again finds the same mission")
    local line = MissionHud.lineOf(self.recovery)
    local t = ProjectManager:dataOf(self.project).target
    self:check(currentKind(self.recovery) == "Search" and line.mark and line.mark.radius == t.radius,
        "its first step marks the contract's region (%s)", tostring(currentKind(self.recovery)))
    self:check(line.step ~= nil and line.title:find("Recovery") ~= nil, "it reads as a recovery (%s: %s)",
        tostring(line.title), tostring(line.step))
    -- The player's ship next to the wreck: the search is over.
    local w = QueryKinds.positionOf(self.wreck)
    local near = ScaleConfig:toGameUnits(1e3, "starSystem")
    bodyOf(ship()):setPos(Position(w.x - near, w.y, w.z))
    self:go("search")
end

---Sells `units` of the cargo at the station as its trade screen does, into a bid of the station's own,
---for the contract fees the screen showed. Returns the fees.
function MissionSourcesTest:sell(units)
    InventoryManager:add(ship():get(Economy.Inventory), self.item, units)
    AccountManager:deposit(AccountManager:accountOf(self.station), 2 * units, "test")
    local bid = MarketplaceSystem:postBid(self.station, self.station, self.item, units, 2)
    local shown = PlayerTrade:estimate(self.station, self.item, "sell", units, 1).fee
    local order, fee = PlayerTrade:place(self.station, self.item, "sell", units, 1)
    self:check(bid ~= nil and order ~= nil and order.filled == units, "%d units sell at once (%s)", units,
        order and tostring(order.filled) or "no order")
    self:check(fee == shown, "for the contract fees shown (%s, not %s)", tostring(fee), tostring(shown))
    return fee
end

---The wreck found; the lead and the tutorials.
function MissionSourcesTest:checkFound()
    self:check(currentKind(self.recovery) == "Collect", "reaching the wreck ends the search (%s)",
        tostring(currentKind(self.recovery)))
    -- Selling the cargo at the station pays the contract a unit.
    local data = ProjectManager:dataOf(self.project)
    local t, unitFee = data.target, data.contract.fee
    local before = PlayerManager:credits()
    local fee = self:sell(2)
    self:check(fee >= 2 * unitFee and PlayerManager:credits() - before >= fee and t.recovered == 2,
        "selling two units pays the contract (%s, %s)", tostring(fee), tostring(t.recovered))

    GameState.ui.tutorials = true
    WorldEvents:report("Examined", { by = ship(), entity = self.wreck })
    local leads = missionsOf("WreckLead")
    self:check(#leads == 1, "examining the wreck hands a lead (%d)", #leads)
    local lead = leads[1]
    if lead then
        local data, line = MissionManager:dataOf(lead), MissionHud.lineOf(lead)
        self:check(data.causes[1] and data.causes[1].kind == "loss" and data.causes[1].id == self.wreck.id,
            "the lead names the loss it came from")
        self:check(line.title == "The loss of Test Hauler", "its title names the lost ship (%s)", tostring(line.title))
        self:check(currentKind(lead) == "Collect" and line.hidden >= 2,
            "it starts with the cargo, the rest hidden (%s, %d hidden)", tostring(currentKind(lead)), line.hidden)
        if self.raider then
            local kinds = {}
            for _, step in ipairs(data.steps) do kinds[#kinds + 1] = step.kind end
            self:check(table.concat(kinds, ","):find("Destroy") ~= nil, "the killer can be hunted (%s)",
                table.concat(kinds, ","))
        end
    end
    local wreckTutorial = missionsOf("TutorialWreck")[1]
    self:check(wreckTutorial ~= nil, "the wreck tutorial is handed")
    WorldEvents:report("PlayerUsed", { action = "salvage" })
    WorldEvents:report("PlayerUsed", { action = "map" })
    self:check(wreckTutorial and MissionManager:dataOf(wreckTutorial).status == "complete",
        "using what its steps name completes it")
    WorldEvents:report("Examined", { by = ship(), entity = self.wreck })
    self:check(#missionsOf("TutorialWreck") == 1 and #missionsOf("WreckLead") == 1, "the same wreck hands nothing more")

    -- The setting: off, no tutorial; on, it is handed, and skipping it ends it.
    GameState.ui.tutorials = false
    self:checkDockedSweep()
    self:checkPatrol()
    WorldEvents:report("ContractTaken", { ship = ship(), project = self.project, contractKind = "recover" })
    self:check(#missionsOf("TutorialContract") == 0, "with tutorials off none is handed")
    GameState.ui.tutorials = true
    WorldEvents:report("ContractTaken", { ship = ship(), project = self.project, contractKind = "recover" })
    local contractTutorial = missionsOf("TutorialContract")[1]
    self:check(contractTutorial ~= nil, "with tutorials on it is")
    if contractTutorial then
        MissionSystem:drop(contractTutorial, "skipped")
        self:check(MissionManager:dataOf(contractTutorial).status == "skipped", "a skipped tutorial ends")
    end
    self:check(#missionsOf("ContractRecover") == 1, "taking the tracked contract keeps its one mission")

    -- The rest of the cargo and a unit more: paid for the units lost, and the contract is done.
    self:sell(self.units - 1)
    self:check(data.spent == self.units * unitFee and t.recovered == self.units,
        "the contract pays no more than the units lost (%s, %s)", tostring(data.spent), tostring(t.recovered))
    ProjectSystem:check()
    self:check(data.status == "done", "all the cargo sold, the contract is done (%s)", tostring(data.status))
    self:sell(1)
    self:check(data.spent == self.units * unitFee, "and pays nothing more (%s)", tostring(data.spent))
    self:finish()
end

return MissionSourcesTest

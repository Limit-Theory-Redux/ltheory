-- Reputation that matters (#884 step L2, `Modules/Factions/Managers/Reputation`, doc/script/law.md):
-- starts the Galaxy scenario with a history and checks, at a station of a realm the history knows, that:
-- - standing reads as levels (Hostile < -0.6 < Unfriendly < -0.2 < Neutral < 0.2 < Friendly < 0.6 < Allied);
-- - the same buy costs the player more at Unfriendly and less at Friendly, as a standing line beside
--   the market tax, while an NPC trader pays the plain tax there (prices are the same for everyone);
-- - docking is refused at Hostile and while wanted there, with the reason on the HUD line, and works once
--   both are gone; a den's black market turns no one away;
-- - a Friendly-only contract (security work) shows only at Friendly; a valuable recovery, judged on the
--   units it still wants, pays the player only at Friendly, and so does a valuable haul the sale fills;
-- - a contract of the player's own faction asks for no standing;
-- - paid work raises standing with the issuer's realm, a small finished contract by at least `jobGain`,
--   goods sold by the unit by their credits only; the player's own station never refuses them, adds
--   no markup, and its money earns no standing;
-- - a realm's shipyard sells the player a frigate only at Friendly and a battleship only at Allied (the Shipyard
--   screen shows them locked, a Build ship task can't start), an order that has begun goes on when the standing
--   falls, and a faction buys no warship from its enemy;
-- - an own hauler plans no trade at a station that turns the player away;
-- - the Factions screen draws the standing column (with LTHEORY_REPUTATION_SHOTS=<dir>, a screenshot of
--   it, of the order form's standing line and of the shipyard's locked ships).
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Player/ReputationTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Economy = require('Modules.Economy.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Reputation = require('Modules.Factions.Managers.Reputation')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local LawLedger = require('Shared.Law.LawLedger')
local StandingDefs = require('Shared.Definitions.StandingDefs')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerTrade = require('Modules.Player.Managers.PlayerTrade')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local PlayerContracts = require('Modules.Player.Managers.PlayerContracts')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local ShipTrust = require('Modules.Factions.Managers.ShipTrust')
local PlayerShipyard = require('Modules.Player.Managers.PlayerShipyard')
local DockedScreen = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Shipyard = require('UI.HmGui.Views.Gameplay.Docked.Shipyard')
local Game = require('States.App.LTheoryRedux')

---@class ReputationTest: LimitTheoryRedux
local ReputationTest = Subclass("ReputationTest", Game)

local SETTLE_FRAMES = 240
local WAIT_FRAMES = 1800
local REFUSE_FRAMES = 240
local SCREEN_FRAMES = 40
local DESIGN_FRAMES = 3600
-- Simulated seconds the own hauler is watched planning, with every realm here turning the player away.
local WATCH_S = 180
local SHOTS = os.getenv('LTHEORY_REPUTATION_SHOTS')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
scenario.knowledge = "everything"
ReputationTest.autostartScenario = scenario
ReputationTest.autostartSeed = 7

function ReputationTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ReputationTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ReputationTest: FAILED: " .. what, ...)
    end
    return ok
end

function ReputationTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function ReputationTest:captureTick()
    if not self.shotPending then return end
    self:captureSave(string.format("%s/reputation-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
end

function ReputationTest:finish()
    if self.done then return end
    self.done = true
    Log.Info("ReputationTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Sets the player's standing with a history faction.
local function setStanding(history, value)
    local model = LiveHistory:model()
    model.player = model.player or { standing = {} }
    model.player.standing = model.player.standing or {}
    model.player.standing[history] = value
end

---A market station of a realm the history knows (no black market), with something on sale; and a den.
local function pickStations()
    local lawful, den
    for _, marketplace in Registry:view(Economy.Marketplace) do
        local station = Registry:getEntityById(marketplace:getEntityId())
        if station and station:get(Economy.Fence) then
            den = den or station
        elseif station and not lawful then
            local _, history = Reputation:realmOf(station)
            if history then
                for _, row in ipairs(PlayerTrade:rows(station)) do
                    if row.ask and row.supply > 0 then
                        lawful = { station = station, history = history, item = row.itemId, ask = row.ask }
                        break
                    end
                end
            end
        end
    end
    return lawful, den
end

---Puts the player's ship beside a station, out of any port.
function ReputationTest:placeBy(station)
    if PlayerDockingSystem:isDocked() then PlayerDockingSystem:undock() end
    local body = station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
end

function ReputationTest:levels()
    local names = {}
    for _, v in ipairs({ -0.8, -0.4, 0, 0.4, 0.8 }) do names[#names + 1] = StandingDefs.levelOf(v).name end
    self:check(table.concat(names, ",") == "Hostile,Unfriendly,Neutral,Friendly,Allied",
        "standing reads as levels (%s)", table.concat(names, ","))
end

function ReputationTest:prices()
    local t = self.lawful
    local function buy(value)
        setStanding(t.history, value)
        return PlayerTrade:estimate(t.station, t.item, "buy", 10, t.ask)
    end
    local neutral, unfriendly, friendly = buy(0), buy(-0.4), buy(0.4)
    Log.Info("ReputationTest: 10 at %d: neutral %d (tax %s%%), unfriendly %d (%+.2f%%, %d), friendly %d (%+.2f%%, %d)",
        t.ask, -neutral.total, tostring(neutral.taxPercent), -unfriendly.total, unfriendly.standingPercent,
        unfriendly.standingTax, -friendly.total, friendly.standingPercent, friendly.standingTax)
    self:check(neutral.quantity > 0 and neutral.standingPercent == 0, "at Neutral there is no standing line (%s)",
        tostring(neutral.standingPercent))
    self:check(-unfriendly.total > -neutral.total and unfriendly.standingPercent > 0,
        "the same buy costs more at Unfriendly (%d against %d)", -unfriendly.total, -neutral.total)
    self:check(math.abs(unfriendly.standingPercent - neutral.taxPercent * 0.5) < 1e-6,
        "an Unfriendly markup is half the tax again (%.2f%% on %s%%)", unfriendly.standingPercent,
        tostring(neutral.taxPercent))
    self:check(-friendly.total < -neutral.total and friendly.standingPercent < 0,
        "and less at Friendly (%d against %d)", -friendly.total, -neutral.total)
    self:check(unfriendly.standing == "Unfriendly" and friendly.standing == "Friendly", "the estimate names the level")
    -- An NPC trader pays the plain tax there, whatever the player's standing.
    local npc
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local ship = entry.entity
        if ship and Registry:hasEntity(ship) and not Reputation:isPlayers(ship) then npc = ship break end
    end
    setStanding(t.history, -0.4)
    self:check(npc ~= nil and MarketplaceSystem:standingPercentFor(t.station, npc) == 0,
        "an NPC trader pays no standing markup")
    setStanding(t.history, 0)
end

function ReputationTest:contracts()
    -- A security contract of a realm the history knows, if one is open here; else the rule itself.
    local issuer, project
    for p, data in Registry:view(require("Modules.Projects.Components.ProjectComponent")) do
        local c = data:isOpen() and data.contract
        if c and StandingDefs.contractLevel[c.kind] then
            local owner = Registry:alive(data.ownerId)
            local _, history = Reputation:realmOf(owner)
            if history and require("Modules.Projects.Managers.ProjectMethods").mayTake(data, self.playerShip) then
                issuer, project = owner, p
                break
            end
        end
    end
    local function listed()
        for _, row in ipairs(PlayerContracts:open()) do if row.project == project then return true end end
        return false
    end
    if issuer then
        local _, history = Reputation:realmOf(issuer)
        setStanding(history, 0)
        local atNeutral = listed()
        setStanding(history, 0.3)
        local atFriendly = listed()
        self:check(not atNeutral and atFriendly, "a security contract shows only at Friendly (neutral %s, friendly %s)",
            tostring(atNeutral), tostring(atFriendly))
        setStanding(history, 0)
    else
        local _, history = Reputation:realmOf(self.lawful.station)
        local owner = self.lawful.station
        setStanding(history, 0)
        local atNeutral = Reputation:mayOffer({ kind = "patrol" }, owner)
        setStanding(history, 0.3)
        local atFriendly = Reputation:mayOffer({ kind = "patrol" }, owner)
        Log.Info("ReputationTest: no security contract open here; the rule checked on the station's realm")
        self:check(not atNeutral and atFriendly, "a security contract is offered only at Friendly")
        setStanding(history, 0)
    end
    self:check(Reputation:mayOffer({ kind = "haul", fee = 5 }, self.lawful.station, 10),
        "an ordinary haul asks for no standing")
    self:check(not Reputation:mayOffer({ kind = "haul", fee = 500 }, self.lawful.station, 100),
        "a valuable haul asks for Friendly")
    -- Paid work raises standing.
    local before = Reputation:standing(self.lawful.history)
    Reputation:credit(self.lawful.station, 20000)
    local after = Reputation:standing(self.lawful.history)
    self:check(after > before and after - before <= StandingDefs.gainMax + 1e-9,
        "paid work raises standing with the issuer's realm (%.3f to %.3f)", before, after)
    setStanding(self.lawful.history, 0)
    -- A small whole contract counts as a job; the same credits by the unit count as credits.
    local function gain(whole)
        setStanding(self.lawful.history, 0)
        Reputation:credit(self.lawful.station, 600, whole)
        return Reputation:standing(self.lawful.history)
    end
    local job, goods, half, little = gain(true), gain(false), gain(0.5), gain(0.01)
    setStanding(self.lawful.history, 0)
    self:check(math.abs(job - StandingDefs.jobGain) < 1e-9 and goods > 0 and goods < job,
        "a small finished contract raises standing by a job's worth, goods by their credits (%.4f, %.4f)", job, goods)
    self:check(math.abs(half - StandingDefs.jobGain / 2) < 1e-9 and math.abs(little - goods) < 1e-9,
        "half a bounty raises it by half of that, a hundredth of one by its credits (%.4f, %.4f)", half, little)
    -- A valuable recovery is judged on the units it still wants, and checked where it pays
    -- (`ProjectMethods.mayTake`), not only in the list; a small one asks for nothing.
    local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
    local function recovery(left)
        return { contract = { kind = "recover", fee = 500 }, target = { quantity = left, recovered = 0 },
            ownerId = self.lawful.station.id }
    end
    local valuableAtNeutral = ProjectMethods.mayTake(recovery(100), self.playerShip)
    setStanding(self.lawful.history, 0.3)
    local valuableAtFriendly = ProjectMethods.mayTake(recovery(100), self.playerShip)
    setStanding(self.lawful.history, 0)
    self:check(not valuableAtNeutral and valuableAtFriendly and ProjectMethods.mayTake(recovery(10), self.playerShip),
        "a valuable recovery pays the player only at Friendly, a small one at once (neutral %s, friendly %s)",
        tostring(valuableAtNeutral), tostring(valuableAtFriendly))
    self:haulPay()
    self:ownContract()
    -- The player's own station: never refuses them, no standing markup, and its money earns no standing.
    local ownership = self.lawful.station:get(Economy.Ownership)
    local owner = ownership:getOwner()
    setStanding(self.lawful.history, -0.8)
    ownership:setOwner(PlayerManager:getPlayer().id)
    local refusal = Reputation:refusal(self.lawful.station)
    local factor = Reputation:taxFactor(self.lawful.station, self.playerShip)
    local standing = Reputation:standing(self.lawful.history)
    Reputation:credit(self.lawful.station, 20000)
    local gained = Reputation:standing(self.lawful.history) - standing
    ownership:setOwner(owner)
    setStanding(self.lawful.history, 0)
    self:check(refusal == nil and factor == 1 and gained == 0,
        "the player's own station never refuses them, adds no markup, and its pay earns no standing (%s, %s, %.3f)",
        tostring(refusal), tostring(factor), gained)
end

---A haul contract is judged on what it wanted before the sale that fills it: a valuable one pays nothing at
---Neutral and in full at Friendly, one with little left pays at Neutral.
function ReputationTest:haulPay()
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
    local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
    local t, UNITS, FEE = self.lawful, 100, 5000
    local inventory = t.station:get(Economy.Inventory)
    local had = InventoryManager:count(inventory, t.item)
    local project = ProjectManager:create({ kind = "Supply", ownerId = t.station.id,
        target = { station = t.station.id, item = t.item, quantity = had + UNITS } })
    local data = ProjectManager:dataOf(project)
    data.contract = { kind = "haul", station = t.station.id, item = t.item, fee = FEE }
    -- The units sold are in the station's stock when the contract pays.
    InventoryManager:add(inventory, t.item, UNITS)
    local function pay(standing, wanted)
        setStanding(t.history, standing)
        data.escrow, data.target.quantity = UNITS * FEE, had + wanted
        return (ProjectMethods.payHaul(self.playerShip, t.station.id, t.item, UNITS))
    end
    local neutral, friendly, small = pay(0, UNITS), pay(0.3, UNITS), pay(0, 2)
    setStanding(t.history, 0)
    InventoryManager:remove(inventory, t.item, UNITS)
    data.escrow = 0
    ProjectManager:finish(project, "cancelled")
    self:check(neutral == 0 and friendly == UNITS * FEE and small == 2 * FEE,
        "a valuable haul the sale fills pays only at Friendly, a small one at once (%d, %d, %d)",
        neutral, friendly, small)
end

---The first shipyard here of a realm the history knows, with that realm's history id; in a system without one, a new
---one of the owner of `station`, beside it.
---@param station Entity
---@return Entity yard, integer|nil history
local function pickYard(station)
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        local _, history = Reputation:realmOf(entry.entity)
        if entry.kind == "Shipyard" and history then return entry.entity, history end
    end
    local body = station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    local yard = SpawnerSystem:spawnStation({ kind = "Shipyard", seed = 5, position = Position(p.x, p.y, p.z + r * 12),
        owner = Registry:alive(station:get(Economy.Ownership):getOwner()) })
    return yard, select(2, Reputation:realmOf(yard))
end

---What the realm of a shipyard sells to whom (`ShipTrust`), asked of it, of the player's tasks and of the shipyard.
function ReputationTest:ladder()
    local yard, history = pickYard(self.lawful.station)
    if not self:check(history ~= nil, "a shipyard of a realm the history knows") then return end
    self.yard, self.yardRealm = yard, history
    local player = PlayerManager:getPlayer()
    local function sold(standing)
        setStanding(history, standing)
        local list = {}
        for _, kind in ipairs({ "Fighter", "Bomber", "Frigate", "Battleship" }) do
            if not ShipTrust.short(player, kind, yard) then list[#list + 1] = kind end
        end
        return table.concat(list, " ")
    end
    local steps = { sold(-0.4), sold(0), sold(0.3), sold(0.7) }
    self:check(steps[1] == "Fighter" and steps[2] == "Fighter Bomber" and steps[3] == "Fighter Bomber Frigate"
        and steps[4] == "Fighter Bomber Frigate Battleship",
        "a shipyard sells larger warships as the standing rises (%s)", table.concat(steps, " | "))
    -- Every other shipyard of another realm refuses too, for the task's sake.
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local _, other = Reputation:realmOf(station.entity)
        if station.kind == "Shipyard" and other then setStanding(other, 0) end
    end
    setStanding(history, 0)
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    local task = { kind = "BuildShip", role = "Frigate", budget = 1000 }
    local barred = PlayerOperations:problem(task)
    setStanding(history, 0.3)
    self:check(barred ~= nil and barred:find("Friendly", 1, true) ~= nil and PlayerOperations:problem(task) == nil,
        "a Build ship task for a frigate starts only at Friendly (%s)", tostring(barred))
    setStanding(history, 0)
    -- A faction buys no warship of its enemy.
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        local own = FactionManager:factionOf(yard)
        if entry.entity ~= own and not FactionManager:sameRealm(entry.entity, own) then
            local was = FactionManager:relation(entry.entity, own)
            FactionManager:setRelation(entry.entity, own, 0)
            local peace = ShipTrust.short(entry.leader, "Frigate", yard)
            FactionManager:setRelation(entry.entity, own, -1)
            local war = ShipTrust.short(entry.leader, "Frigate", yard)
            local light = ShipTrust.short(entry.leader, "Fighter", yard)
            FactionManager:setRelation(entry.entity, own, was)
            self:check(peace == nil and war ~= nil and light == nil,
                "a faction gets no frigate from its enemy's shipyard, but a fighter")
            break
        end
    end
end

---The Shipyard screen's warships while the player docks there: locked at Neutral, a frigate bought at Friendly.
function ReputationTest:buyFrigate()
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(400000)
    setStanding(self.yardRealm, 0)
    local ship, why = PlayerShipyard:buy(self.yard, "Frigate")
    self:check(ship == nil and why == "trust", "at Neutral the shipyard doesn't sell a frigate (%s)", tostring(why))
    local Items = require("Shared.Registries.Items")
    require("Modules.Economy.Managers.InventoryManager"):add(self.yard:get(Economy.Inventory),
        Items.Constructs["ShipHull,Medium"].id, 1)
    setStanding(self.yardRealm, 0.3)
    ship, why = PlayerShipyard:buy(self.yard, "Frigate")
    self:check(ship ~= nil, "at Friendly it does (%s)", tostring(why))
end

---Orders a frigate as a Build ship task at Friendly, then lets the standing drop to Neutral and gives the yard the
---hull it waits for: the order has begun, so it goes on (phase "order").
function ReputationTest:orderFrigate()
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    setStanding(self.yardRealm, 0.3)
    local task = PlayerOperations:newTask("BuildShip")
    task.role, task.budget = "Frigate", 60000
    self.order = PlayerOperations:start(PlayerOperations:newOperation(task))
    self:check(self.order ~= nil, "at Friendly a Build ship task for a frigate starts (%s)",
        tostring(PlayerOperations:problem(task)))
    setStanding(self.yardRealm, 0)
    self:check(PlayerOperations:problem(task) ~= nil, "at Neutral another one can't")
    require("Modules.Economy.Managers.InventoryManager"):add(self.yard:get(Economy.Inventory),
        require("Shared.Registries.Items").Constructs["ShipHull,Medium"].id, 1)
end

---A contract of the player's own faction asks for no standing, though its realm is one the history knows.
function ReputationTest:ownContract()
    local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
    local data = { contract = { kind = "patrol" }, target = {}, ownerId = self.lawful.station.id }
    setStanding(self.lawful.history, 0)
    local before = Reputation:mayServe(data)
    -- As if the player were chartered with the station's faction.
    local get, faction = PlayerFaction.get, FactionManager:factionOf(self.lawful.station)
    PlayerFaction.get = function() return faction end
    local own = Reputation:mayServe(data)
    PlayerFaction.get = get
    self:check(not before and own, "the player's faction's own contract asks for no standing (%s, %s)",
        tostring(before), tostring(own))
end

---Writes a bounty on the player in the lawful station's realm (or clears it, with 0), and has the law
---hunt by the books at once, as it does when it writes them itself (L3: the realm's ships engage a
---wanted player, and stop once the books are clear).
function ReputationTest:bounty(credits)
    local ledger = LawSystem:historyLedger()
    local key = LawLedger.key("player", self.lawful.history)
    if credits <= 0 then
        ledger.rows[key] = nil
        LawSystem:refreshHunts()
        return
    end
    local law = LawSystem:lawOfRealm(self.lawful.history)
    local row = LawLedger.record(ledger, law, { owner = "player", realm = self.lawful.history, crime = "murder",
        at = MarketplaceSystem:now() })
    if not row then
        -- A realm that writes no murder (lax law) still keeps a row for the test.
        row = { owner = "player", realm = self.lawful.history, fine = 0, bounty = 0,
            lastOffence = MarketplaceSystem:now(), decayedAt = MarketplaceSystem:now(), knownHulls = {},
            offences = 1, flags = {} }
        ledger.rows[key] = row
    end
    row.bounty = credits
    LawSystem:refreshHunts()
end

function ReputationTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        if not self:check(LiveHistory:model() ~= nil, "the game has a history") then return self:finish() end
        self.lawful, self.den = pickStations()
        if not self:check(self.lawful ~= nil, "a station of a realm the history knows, with goods on sale") then
            return self:finish()
        end
        PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
        self:levels()
        self:prices()
        self:contracts()
        self:ladder()
        -- A ship that lasts while the realm's ships fire on it as wanted.
        local health = self.playerShip:get(require('Modules.Core.Components').Health)
        health:setMaxHealth(1e8)
        health:setCurrentHealth(1e8)
        -- Hostile: refused.
        setStanding(self.lawful.history, -0.8)
        self:placeBy(self.lawful.station)
        self.phase, self.frames = "hostile", 0
    elseif self.phase == "hostile" or self.phase == "wanted" then
        if PlayerDockingSystem.inReach == self.lawful.station and not PlayerDockingSystem:isDocked()
            and not PlayerDockingSystem.docking then
            PlayerDockingSystem:dock()
        end
        if self.frames < REFUSE_FRAMES then return end
        local status = (PlayerDockingSystem:action(self.playerShip) or {}).text or ""
        self:check(not PlayerDockingSystem:isDocked() and PlayerDockingSystem.refusedAt == self.lawful.station,
            "docking is refused %s (%s)", self.phase == "hostile" and "at Hostile" or "while wanted", status)
        self:check(status:find("refuses docking", 1, true) ~= nil, "the HUD line says why (%s)", status)
        if self.phase == "hostile" then
            setStanding(self.lawful.history, 0)
            self:bounty(5000)
            local why = Reputation:refusal(self.lawful.station)
            self:check(why ~= nil and why:find("wanted", 1, true) ~= nil, "a bounty there is a reason (%s)", tostring(why))
            self.phase, self.frames = "wanted", 0
        else
            -- A den's black market turns no one away, wanted or not.
            if self.den then
                setStanding(self.lawful.history, -0.8)
                self:check(Reputation:refusal(self.den) == nil, "a den docks anyone")
            end
            setStanding(self.lawful.history, 0)
            self:bounty(0)
            self.phase, self.frames = "clear", 0
        end
    elseif self.phase == "clear" then
        if PlayerDockingSystem.inReach == self.lawful.station and not PlayerDockingSystem:isDocked()
            and not PlayerDockingSystem.docking then
            PlayerDockingSystem:dock()
        end
        if not PlayerDockingSystem:isDocked() then
            if self.frames > WAIT_FRAMES then
                self:check(false, "with standing and books clear, the player docks")
                return self:finish()
            end
            return
        end
        self:check(true, "with standing and books clear, the player docks")
        setStanding(self.lawful.history, 0.4)
        self:check(DockedScreen.show("Factions"), "the Factions screen opens")
        self.phase, self.frames = "screen", 0
    elseif self.phase == "screen" then
        if self.frames == SCREEN_FRAMES and SHOTS then self.shotPending = "factions" end
        if self.frames == SCREEN_FRAMES * 2 then
            DockedScreen.show("Commodities")
        end
        if self.frames < SCREEN_FRAMES * 3 then return end
        if SHOTS then self.shotPending = "commodities" end
        setStanding(self.lawful.history, 0)
        PlayerDockingSystem:undock()
        self.phase, self.frames = self.yard and "yard" or "fleet", 0
    elseif self.phase == "yard" then
        -- To the shipyard, once out of the port.
        local free = DockingSystem:phaseOf(self.playerShip) == nil
        if free and not self.moved then
            self.moved = true
            self:placeBy(self.yard)
        elseif free and PlayerDockingSystem.inReach == self.yard then
            PlayerDockingSystem:dock()
        end
        if self.moved and PlayerDockingSystem:isDocked() then
            Shipyard.state().tab = "escorts"
            self:check(DockedScreen.show("Shipyard"), "the Shipyard screen opens")
            self.phase, self.frames = "locked", 0
        elseif self.frames > WAIT_FRAMES then
            self:check(false, "the player docks at the shipyard")
            self.phase = "fleet"
        end
    elseif self.phase == "locked" then
        -- The designs are drawn over frames.
        local ready = true
        for _, offer in ipairs(PlayerShipyard:offers(self.yard, "escorts")) do ready = ready and offer.price ~= nil end
        if not ready and self.frames < DESIGN_FRAMES then return end
        self.shown = (self.shown or 0) + 1
        if self.shown == SCREEN_FRAMES and SHOTS then self.shotPending = "shipyard" end
        if self.shown < SCREEN_FRAMES * 2 then return end
        self:check(ready, "the escort ships' designs are drawn")
        self:buyFrigate()
        self:orderFrigate()
        self.phase, self.frames = "order", 0
    elseif self.phase == "order" then
        local running = self.order and self.order.status == "running"
        if running and self.frames < DESIGN_FRAMES then return end
        self:check(self.order and self.order.status == "done",
            "the order begun at Friendly brings the frigate, though the standing is Neutral now (%s after %d frames)",
            tostring(self.order and self.order.status), self.frames)
        Shipyard.state().tab = "new"
        PlayerDockingSystem:undock()
        self.phase, self.frames = "fleet", 0
    end
end

function ReputationTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or self.phase ~= "fleet" and self.phase ~= "watch" then return end
    local now = MarketplaceSystem:now()
    if self.phase == "fleet" then
        if PlayerDockingSystem:isDocked() then return end
        local yard
        for _, station in ipairs(SpawnerSystem:getStations()) do
            if station.kind == "Shipyard" then yard = station.entity end
        end
        if not yard then
            Log.Info("ReputationTest: no shipyard here; the own hauler's planning is left out")
            return self:finish()
        end
        local Items = require("Shared.Registries.Items")
        local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
        InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
        self.hauler = PlayerFleet:buy(yard, "Hauler")
        if not self:check(self.hauler ~= nil, "an own hauler is bought") then return self:finish() end
        -- Every realm the history knows here turns the player away.
        self.refusing = {}
        for _, marketplace in Registry:view(Economy.Marketplace) do
            local station = Registry:getEntityById(marketplace:getEntityId())
            local _, history = Reputation:realmOf(station)
            if history then setStanding(history, -0.8) end
        end
        for _, marketplace in Registry:view(Economy.Marketplace) do
            local station = Registry:getEntityById(marketplace:getEntityId())
            if station and Reputation:refusal(station) then self.refusing[station.id] = true end
        end
        EventBus:setTimeScale(4)
        self.watchFrom, self.jobs, self.bad = now, 0, {}
        self.phase = "watch"
    elseif self.phase == "watch" then
        local agent = PeopleManager:commandOf(self.hauler, Economy.EconomyAgent)
        local job = agent and agent.job
        if job and job ~= self.lastJob then
            self.lastJob = job
            self.jobs = self.jobs + 1
            for _, id in ipairs(job.kind ~= "park" and { job.source or 0, job.destination or 0 } or {}) do
                local sid = type(id) == "table" and id.id or id
                if self.refusing[sid] then
                    self.bad[#self.bad + 1] = string.format("%s at %d", tostring(job.kind), sid)
                end
            end
        end
        if now - self.watchFrom < WATCH_S then return end
        EventBus:setTimeScale(1)
        Log.Info("ReputationTest: the own hauler planned %d jobs in %d s; %d stations here refuse the player",
            self.jobs, WATCH_S, (function() local n = 0 for _ in pairs(self.refusing) do n = n + 1 end return n end)())
        self:check(#self.bad == 0, "an own hauler plans no trade at a station that refuses the player (%s)",
            table.concat(self.bad, ", "))
        self:finish()
    end
end

return ReputationTest

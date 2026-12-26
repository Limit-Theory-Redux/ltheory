-- A ship left docked, across the player's jumps (doc/script/player.md, "Flying another of your ships"):
-- starts the game into the Galaxy scenario with its economy, buys a hauler at a shipyard (one is placed when
-- the start system has none), docks both at a station the system made and takes the hauler, which leaves
-- the ship New Game built docked. Jumps to a linked system: the hauler comes
-- along as the player's ship, and the other stays as a record that makes nothing and runs no risk of loss
-- until an order sends it off. Jumps back: the ship left is where it was, moored, docks at the same station
-- within about a minute, stays there for another and has earned nothing, and the player flies it again. Logs
-- each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FlyOwnShipJumpTest

local Scenarios           = require('Config.Scenarios')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Registry            = require('Core.ECS.Registry')
local EntityPosition      = require('Shared.Helpers.EntityPosition')
local NameComponent       = require('Modules.Core.Components.NameComponent')
local PhysicsComponents   = require('Modules.Physics.Components')
local DockingComponents   = require('Modules.Docking.Components')
local Economy             = require('Modules.Economy.Components')
local InventoryManager    = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem   = require('Modules.Economy.Systems.MarketplaceSystem')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local PeopleManager       = require('Modules.People.Managers.PeopleManager')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local FarAssets           = require('Modules.Player.Managers.FarAssets')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipSwap      = require('Modules.Player.Managers.PlayerShipSwap')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Items               = require('Shared.Registries.Items')
local Game                = require('States.App.LTheoryRedux')

---@class FlyOwnShipJumpTest: LimitTheoryRedux
local FlyOwnShipJumpTest = Subclass("FlyOwnShipJumpTest", Game)

-- Simulated seconds a step may take before it counts as failed (a jump holds the clock still).
local STEP_S = 400
-- Simulated seconds the player stays away, the ship left should take to dock again (and may, before the
-- test gives up), and it is watched after.
local AWAY_S, DOCK_S, DOCK_LIMIT_S, STAY_S = 60, 75, 180, 60
-- Units of ore put in each hold: what tells the two holds apart.
local OWN_ORE, HAULER_ORE = 5, 40

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
FlyOwnShipJumpTest.autostartScenario = scenario
FlyOwnShipJumpTest.autostartSeed = 1

function FlyOwnShipJumpTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FlyOwnShipJumpTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FlyOwnShipJumpTest: FAILED: " .. what, ...)
    end
    return ok
end

function FlyOwnShipJumpTest:finish()
    Log.Info("FlyOwnShipJumpTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    EventBus:setTimeScale(1)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function ore() return Items.RawMaterials.IronOre.id end
local function oreIn(ship) return InventoryManager:count(ship:get(Economy.Inventory), ore()) end
local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
local function nameOf(entity) return entity:get(NameComponent):getName() end
local function metres(u) return ScaleConfig:toRealMeters(u, "starSystem") end

local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end

---The station a ship is docked at.
---@return Entity|nil
local function stationOf(ship)
    if not DockingSystem:isDocked(ship) then return nil end
    return Registry:alive(ship:get(DockingComponents.Docking):getStation())
end

---The shipyard nearest a place (any, without one).
---@param at Position|nil
---@return Entity|nil
local function yardNear(at)
    local best, near = nil, math.huge
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then
            local d = at and EntityPosition.Get(station.entity):distance(at) or 0
            if d < near then best, near = station.entity, d end
        end
    end
    return best
end

---Whether the player is docked at `station`; flies them beside it and docks while not.
function FlyOwnShipJumpTest:playerDocks(station)
    if PlayerDockingSystem:isDocked() then return true end
    if DockingSystem:phaseOf(self.playerShip) then return false end
    if PlayerDockingSystem.inReach == station then
        PlayerDockingSystem:dock()
    else
        local body = bodyOf(station)
        local p, r = body:getPos(), body:getBoundingRadius()
        local own = bodyOf(self.playerShip)
        own:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        own:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    return false
end

---The record of the ship left, in the system it is kept in.
---@return FarAssetsRecord|nil
function FlyOwnShipJumpTest:record()
    for _, record in ipairs(FarAssets.bySystem[self.home] or {}) do
        if record.names[1] == self.ownName then return record end
    end
    return nil
end

function FlyOwnShipJumpTest:go(step)
    self.clock = self.clock or TimeStamp.Now()
    Log.Info("FlyOwnShipJumpTest: %s (%.0f s in)", step, self.clock:getElapsed())
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function FlyOwnShipJumpTest:elapsed() return MarketplaceSystem:now() - self.stepStart end

function FlyOwnShipJumpTest:jumping()
    return self.loadJob ~= nil and not self.loadJob.done
end

---The player flies the hauler with its ore.
---@param when string
function FlyOwnShipJumpTest:checkAlong(when)
    local flown = PlayerManager:getShip()
    self:check(flown == self.hauler and self.playerShip == flown, "%s: the player flies the hauler", when)
    self:check(Registry:hasEntity(self.hauler) and oreIn(self.hauler) == HAULER_ORE
        and self.hauler:get(Economy.Inventory):getCapacity() == 600, "%s: with its hold and cargo", when)
end

---The ship left, at its station: moored, on its dock order, with its hold, and nothing earned.
---@param when string
function FlyOwnShipJumpTest:checkMoored(when)
    local agent = agentOf(self.own)
    self:check(agent ~= nil and agent.command == "dock" and agent.moored == true,
        "%s: the ship left is moored on its dock order (%s, %s)", when, tostring(agent and agent.command),
        tostring(agent and agent.moored))
    self:check(self.own:get(Economy.Inventory):getCapacity() == 120 and oreIn(self.own) == OWN_ORE,
        "%s: with its hold and cargo", when)
    self:check(agent ~= nil and agent.earned == self.earned, "%s: it earned nothing (%s, %s before)", when,
        tostring(agent and agent.earned), tostring(self.earned))
end

---The risk on records made up for it: none for a moored ship, the usual for one an order sends off.
function FlyOwnShipJumpTest:checkRisk()
    local function probe(moored)
        local work = { name = "Probe", rate = 0, keep = 1, earned = 0, hazard = 0, threshold = 1e9, moored = moored }
        return { names = { "Probe" }, ships = 1, stations = 0, rate = 0, earned = 0, lost = 0,
            paidTo = MarketplaceSystem:now(), work = { work } }
    end
    local moored, ordered = probe(true), probe(true)
    FarAssets:risk(self.home, moored, 1000, 0)
    self:check(moored.work[1].hazard == 0, "a moored ship sums no hazard")
    ordered.order = { to = self.away, reachAt = 0 }
    local records = FarAssets.bySystem[self.home]
    records[#records + 1] = ordered
    FarAssets:advance(MarketplaceSystem:now())
    local sent = false
    for i = #FarAssets.travelling, 1, -1 do
        if FarAssets.travelling[i].record == ordered then
            sent = true
            table.remove(FarAssets.travelling, i)
        end
    end
    self:check(sent and not ordered.work[1].moored, "one that is sent off is moored no more")
    FarAssets:risk(nil, ordered, 1000, 0)
    self:check(ordered.work[1].hazard > 0, "and runs the usual risk (%g)", ordered.work[1].hazard)
end

local steps = {}

---The first of the system's own stations with a port.
---@return Entity|nil
local function portStation()
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.entity:get(DockingComponents.DockingPorts) then return station.entity end
    end
    return nil
end

-- Waits for the stations and buys a hauler at a shipyard. The ships dock at a station the system makes itself,
-- as a placed one is gone after a jump: the shipyard, or a station beside which one is placed when it has none.
function steps.place(self)
    local faction = SpawnerSystem:getFactions()[1]
    local yard = yardNear(nil)
    local home = yard or portStation()
    if not home or not faction then return end
    yard = yard or SpawnerSystem:spawnStation({ kind = "Shipyard", owner = faction.leader,
        position = SpawnerSystem:besideStation(home, 90), seed = 4242 })
    if not self:check(yard ~= nil, "there is a shipyard to buy the hauler at") then return self:finish() end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    local body = bodyOf(yard)
    local p, r = body:getPos(), body:getBoundingRadius()
    bodyOf(self.playerShip):setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
    self.hauler = PlayerFleet:buy(yard, "Hauler")
    if not self:check(self.hauler ~= nil, "a hauler is bought") then return self:finish() end
    self.yard = home
    self:go("crewed")
end

function steps.crewed(self)
    if not agentOf(self.hauler) then return end
    PlayerFleet:command({ self.hauler }, "dock", self.yard)
    EventBus:setTimeScale(4)
    self:go("docking")
end

function steps.docking(self)
    if not self:playerDocks(self.yard) or not DockingSystem:isDocked(self.hauler) then return end
    EventBus:setTimeScale(1)
    self.own = self.playerShip
    InventoryManager:add(self.own:get(Economy.Inventory), ore(), OWN_ORE)
    InventoryManager:add(self.hauler:get(Economy.Inventory), ore(), HAULER_ORE)
    if not self:check(PlayerShipSwap:fly(self.hauler), "the player takes the hauler") then return self:finish() end
    local p = EntityPosition.Get(self.own)
    self.ownAt = Position(p.x, p.y, p.z)
    local at = EntityPosition.Get(self.yard)
    self.yardAt = Position(at.x, at.y, at.z)
    self.yardRadius = bodyOf(self.yard):getBoundingRadius()
    self.ownName, self.earned = nameOf(self.own), agentOf(self.own).earned
    self:checkMoored("left")
    self:check(PlayerDockingSystem:undock(), "the hauler leaves its port")
    self:go("leaving")
end

function steps.leaving(self)
    if DockingSystem:phaseOf(self.playerShip) then return end
    self.home = self.galaxySystem
    self.away = self.galaxy.systems[self.home].links[1]
    local ok, why = false, "no link"
    if self.away then ok, why = self:switchSystem(self.away) end
    if not self:check(ok, "the jump away starts (%s)", tostring(why)) then return self:finish() end
    self:go("away")
end

function steps.away(self)
    if not self:check(self.galaxySystem == self.away, "the player is in the other system") then return self:finish() end
    self:checkAlong("away")
    local record = self:record()
    if not self:check(record ~= nil, "the ship left is kept in its system's record") then return self:finish() end
    self:check(record.rate == 0, "making nothing (%.3f a second)", record.rate)
    EventBus:setTimeScale(4)
    self:go("waiting")
end

function steps.waiting(self)
    if self:elapsed() < AWAY_S then return end
    EventBus:setTimeScale(1)
    FarAssets:settle()
    local record = self:record()
    self:check(record ~= nil and record.earned == 0 and record.lost == 0, "after a while it has made nothing (%s)",
        tostring(record and record.earned))
    local work = record and record.work[1]
    self:check(work ~= nil and work.moored == true and work.hazard == 0, "and has run no risk of loss (%s)",
        tostring(work and work.hazard))
    self:checkRisk()
    local ok, why = self:switchSystem(self.home)
    if not self:check(ok, "the jump back starts (%s)", tostring(why)) then return self:finish() end
    self:go("back")
end

function steps.back(self)
    if not self:check(self.galaxySystem == self.home, "the player is back") then return self:finish() end
    self:checkAlong("back")
    self.own = nil
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        if nameOf(ship) == self.ownName then self.own = ship end
    end
    if not self:check(self.own ~= nil, "the ship left is back") then return self:finish() end
    local off = metres(EntityPosition.Get(self.own):distance(self.ownAt))
    self:check(off < metres(self.yardRadius), "where it was (%.0f m off)", off)
    self:checkMoored("back")
    EventBus:setTimeScale(2)
    self:go("redock")
end

-- A record keeps no docking, so it flies into its port again.
function steps.redock(self)
    local station = stationOf(self.own)
    if not station then
        if self:elapsed() < DOCK_LIMIT_S then return end
        self:check(false, "it docks again (%s)", tostring(agentOf(self.own).activity))
        return self:finish()
    end
    self.station = station
    self:check(self:elapsed() <= DOCK_S, "it docks again within about a minute (%.0f s)", self:elapsed())
    local from = metres(EntityPosition.Get(station):distance(self.yardAt))
    self:check(from < metres(self.yardRadius), "at the station it was left at (%.0f m from there)", from)
    EventBus:setTimeScale(4)
    self:go("stay")
end

function steps.stay(self)
    if self:elapsed() < STAY_S then
        if stationOf(self.own) == self.station then return end
        self:check(false, "it stays in its port (%.0f s)", self:elapsed())
        return self:finish()
    end
    self:check(stationOf(self.own) == self.station, "it stays in its port for %d s", STAY_S)
    self:checkMoored("stayed")
    EventBus:setTimeScale(4)
    self:go("fetch")
end

function steps.fetch(self)
    if not self:playerDocks(self.station) then return end
    EventBus:setTimeScale(1)
    self:check(PlayerShipSwap:blocker(self.own) == nil, "the player can fly it again (%s)",
        tostring(PlayerShipSwap:blocker(self.own)))
    if not self:check(PlayerShipSwap:fly(self.own), "and takes it") then return self:finish() end
    self:check(PlayerManager:getShip() == self.own and oreIn(self.own) == OWN_ORE
        and self.own:get(Economy.Inventory):getCapacity() == 120, "with its hold and cargo")
    local agent = agentOf(self.hauler)
    local docked = agent ~= nil and agent.moored == true and stationOf(self.hauler) ~= nil
    self:check(PlayerFleet:owns(self.hauler) and docked, "the hauler is left docked")
    self:finish()
end

function FlyOwnShipJumpTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self:jumping() or self.historyTimelapse then return end
    if not self.step then self:go("place") end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", self.step)
        return self:finish()
    end
    steps[self.step](self)
end

return FlyOwnShipJumpTest

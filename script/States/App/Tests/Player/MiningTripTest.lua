-- How long a mining trip takes the player, and what it earns: starts the Galaxy scenario and plays whole
-- trips with the starting ship, as a player would fly them, on the autopilot: to the nearest rock whose
-- ore a station buys (an ore field's if there is one, else a belt's), the mining laser on it until the
-- hold is full, to the nearest station that buys the ore, docked, sold. The first trip starts where a
-- new game does, the others at the station the last one sold at, with an empty hold. It logs each
-- part's time in simulated seconds, and checks that every trip ends in a sale. Stations stop bidding
-- for an ore while they have enough of it: a full ship that finds no buyer waits for one, a part of the
-- trip of its own.
--
-- The nose is put on the rock at once: the seconds a player takes to turn and aim are left out. The
-- simulation steps at a fixed 0.05 s, `STEPS` times a frame, so a slow machine measures the same.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/MiningTripTest
--   LTHEORY_TRIP_COUNT   trips to fly (default 2)
--   LTHEORY_TRIP_SEED    the universe seed (default 7)
-- Design: doc/script/player.md
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local NameComponent = require('Modules.Core.Components.NameComponent')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerMining = require('Modules.Player.Managers.PlayerMining')
local PlayerProspecting = require('Modules.Player.Managers.PlayerProspecting')
local PlayerTrade = require('Modules.Player.Managers.PlayerTrade')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Items = require('Shared.Registries.Items')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class MiningTripTest: LimitTheoryRedux
local MiningTripTest = Subclass("MiningTripTest", Game)

local TRIPS = tonumber(os.getenv('LTHEORY_TRIP_COUNT')) or 2
local SETTLE_STEPS = 200
local STEPS = 10
-- The ship stops this far off the rock's surface (metres).
local GAP_M = 300
-- Simulated seconds a part of a trip may take.
local PART_S = 1200

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
MiningTripTest.autostartScenario = scenario
MiningTripTest.autostartSeed = tonumber(os.getenv('LTHEORY_TRIP_SEED')) or 7

function MiningTripTest:onInit()
    Game.onInit(self)
    self.fixedSimStepS = 0.05
    self.simStepsPerFrame = STEPS
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbc = Registry:hasEntity(entity) and entity:get(PhysicsComponents.RigidBody)
    return rbc and rbc:getRigidBody() or nil
end

---@param entity Entity
---@return string
local function nameOf(entity)
    local name = entity:get(NameComponent)
    return name and name:getName() or tostring(entity)
end

---@param units number
---@return number
local function km(units)
    return units / ScaleConfig:toGameUnits(1e3, "starSystem")
end

function MiningTripTest:finish(ok, why)
    if ok then
        Log.Info("MiningTripTest: %d trips flown, each one ended in a sale: passed", TRIPS)
    else
        Log.Warn("MiningTripTest: FAILED: %s", why)
    end
    self.done = true
    self:quit(ok and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The nearest station that buys the item, and its bid.
---@param itemId integer
---@return Entity|nil station, number|nil bid
function MiningTripTest:buyerOf(itemId)
    local ship = self.playerShip
    local from = bodyOf(ship):getPos()
    local best, bestD, bid
    for station in Registry:view(Economy.Marketplace) do
        local rb = bodyOf(station)
        local quote = rb and MarketplaceSystem:quote(station, itemId, ship)
        if quote and quote.bestBid and quote.demand > 0 then
            local d = from:distance(rb:getPos())
            if not best or d < bestD then best, bestD, bid = station, d, quote.bestBid end
        end
    end
    return best, bid
end

---The nearest rock with ore a station buys, among the belts' or among the others.
---@param belts boolean
---@return Entity|nil rock, number distance In game units, to its surface
function MiningTripTest:nearestOf(belts)
    local from = bodyOf(self.playerShip):getPos()
    local bought = {}
    local best, bestD = nil, math.huge
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local quantity, rb = rock:get(Economy.Quantity), bodyOf(rock)
        if rb and quantity and quantity:getQuantity() > 0 and rock:get(Economy.Yield)
            and (rock:get(CelestialComponents.FieldRock) ~= nil) == belts then
            local itemId = rock:get(Economy.Item):getItem()
            if bought[itemId] == nil then bought[itemId] = self:buyerOf(itemId) ~= nil end
            local d = from:distance(rb:getPos()) - rb:getBoundingRadius()
            if bought[itemId] and d < bestD then best, bestD = rock, d end
        end
    end
    return best, bestD
end

---The nearest rock with ore a station buys: an ore field's before a belt's, which leave the scene as the ship
---moves off.
---@return Entity|nil rock, number distance In game units, to its surface
function MiningTripTest:nearestRock()
    local rock, distance = self:nearestOf(false)
    if rock then return rock, distance end
    return self:nearestOf(true)
end

---Starts the next part of the trip, and books the last one's time.
---@param part string
function MiningTripTest:go(part)
    local now = MarketplaceSystem:now()
    if self.part then
        self.times[self.part] = (self.times[self.part] or 0) + now - self.partAt
        Log.Info("MiningTripTest: trip %d: %s took %.0f s", self.trip, self.part, now - self.partAt)
    end
    self.part, self.partAt = part, now
end

---Sends the ship to the nearest rock, on the autopilot.
function MiningTripTest:flyToRock()
    local ship = self.playerShip
    local rock, distance = self:nearestRock()
    if not rock then return self:finish(false, "no rock with ore a station buys") end
    local rb = bodyOf(rock)
    local from, centre = bodyOf(ship):getPos(), rb:getPos()
    local away = rb:getBoundingRadius() + ScaleConfig:toGameUnits(GAP_M, "starSystem")
    local share = away / math.max(from:distance(centre), away)
    self.rock, self.itemId = rock, rock:get(Economy.Item):getItem()
    self.rocks = self.rocks + 1
    Log.Info("MiningTripTest: trip %d: %s rock with %d units, %.0f km off", self.trip,
        Items:displayName(self.itemId), rock:get(Economy.Quantity):getQuantity(), km(distance))
    AutoPilotSystem:engage(ship, Position(centre.x + (from.x - centre.x) * share,
        centre.y + (from.y - centre.y) * share, centre.z + (from.z - centre.z) * share))
    self:go("out")
end

---Turns the ship, held still, so its nose is on the rock's centre.
function MiningTripTest:aim()
    local ship, at = bodyOf(self.playerShip), bodyOf(self.rock):getPos()
    local from = ship:getPos()
    local d = from:distance(at)
    local x, y, z = (at.x - from.x) / d, (at.y - from.y) / d, (at.z - from.z) / d
    ship:setRot(Quat.FromLookUp(Vec3f(x, y, z), math.abs(y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---@return integer
function MiningTripTest:held()
    local inventory = self.playerShip:get(Economy.Inventory)
    return inventory and InventoryManager:count(inventory, self.itemId) or 0
end

function MiningTripTest:startTrip()
    self.trip = (self.trip or 0) + 1
    self.times, self.part, self.rocks = {}, nil, 0
    self.shareSum, self.shareCount = 0, 0
    self.creditsAt = PlayerManager:credits()
end

function MiningTripTest:endTrip(sold)
    self:go("end")
    local t = self.times
    local total = 0
    for _, seconds in pairs(t) do total = total + seconds end
    local earned = PlayerManager:credits() - self.creditsAt
    Log.Info("MiningTripTest: trip %d: %.0f s: undock %.0f, out %.0f, mining %.0f, "
        .. "no buyer %.0f, back %.0f, docking %.0f, no buyer in port %.0f; %d rocks, laser share %.2f; "
        .. "sold %d %s for %d credits (%.0f an hour), %d left unsold",
        self.trip, total, t.undock or 0, t.out or 0, t.mining or 0, t["no buyer"] or 0, t.back or 0, t.docking or 0,
        t["in port"] or 0, self.rocks, self.shareSum / math.max(1, self.shareCount), sold,
        Items:displayName(self.itemId), earned, earned / math.max(1, total) * 3600, self:held())
    -- What didn't sell is dropped: the next trip starts with an empty hold.
    InventoryManager:remove(self.playerShip:get(Economy.Inventory), self.itemId, self:held())
end

---@param data EventData
function MiningTripTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.steps = (self.steps or 0) + 1
    if self.steps < SETTLE_STEPS then return end
    local ship = self.playerShip
    if self.part and MarketplaceSystem:now() - self.partAt > PART_S then
        return self:finish(false, string.format("trip %d: '%s' took over %d s", self.trip, self.part, PART_S))
    end

    if not self.trip then
        -- What the prospect pulse shows a new player where the game starts.
        PlayerProspecting:survey(bodyOf(ship):getPos())
        Log.Info("MiningTripTest: at the start the prospect pulse finds %d rocks", #PlayerProspecting.found)
        PlayerProspecting:clear()
        self:startTrip()
        self:flyToRock()
    elseif self.part == "undock" then
        if PlayerDockingSystem.lastPhase == nil then self:flyToRock() end
    elseif self.part == "out" then
        if not AutoPilotSystem:isActive(ship) then self:go("mining") end
    elseif self.part == "mining" then
        self:mine(ship)
    elseif self.part == "no buyer" then
        self:flyToBuyer(ship)
    elseif self.part == "back" then
        if PlayerDockingSystem.inReach == self.station then
            PlayerDockingSystem:dock()
            self:go("docking")
        end
    elseif (self.part == "docking" or self.part == "in port") and PlayerDockingSystem:isDocked() then
        -- The station may have stopped buying on the way: the ship waits for it in the port.
        local sold = PlayerTrade:sell(self.station, self.itemId, self:held())
        if sold <= 0 then
            if self.part ~= "in port" then self:go("in port") end
            return
        end
        self:endTrip(sold)
        if self.trip >= TRIPS then return self:finish(true) end
        self:startTrip()
        PlayerDockingSystem:undock()
        self:go("undock")
    end
end

---Sends the ship to the nearest station that buys its ore, or waits while there is none.
---@param ship Entity
function MiningTripTest:flyToBuyer(ship)
    local station, bid = self:buyerOf(self.itemId)
    if not station then
        if self.part ~= "no buyer" then self:go("no buyer") end
        return
    end
    self.station = station
    Log.Info("MiningTripTest: trip %d: %d units to %s, %.0f km off, bid %d", self.trip, self:held(), nameOf(station),
        km(bodyOf(ship):getPos():distance(bodyOf(station):getPos())), bid)
    AutoPilotSystem:engage(ship, station)
    self:go("back")
end

---Holds the laser on the rock until the hold is full (it turns off by itself), and goes on to the next
---rock when this one is empty.
---@param ship Entity
function MiningTripTest:mine(ship)
    local quantity = Registry:hasEntity(self.rock) and self.rock:get(Economy.Quantity)
    local left = quantity and quantity:getQuantity() or 0
    local inventory = ship:get(Economy.Inventory)
    if inventory and InventoryManager:getRoomFor(inventory, self.itemId) <= 0 then
        PlayerMining:finish(ship)
        return self:flyToBuyer(ship)
    end
    if left <= 0 then
        PlayerMining:finish(ship)
        return self:flyToRock()
    end
    self:aim()
    if not ship:get(Economy.Mining) then PlayerMining:toggle(ship) end
    local mining = ship:get(Economy.Mining)
    if mining and mining.lasing and mining.share then
        self.shareSum, self.shareCount = self.shareSum + mining.share, self.shareCount + 1
    end
end

return MiningTripTest

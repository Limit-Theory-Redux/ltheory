-- The big working ships as kinds of ship (`ShipKindDefs`' big kinds): each is built by the freighter
-- generator in every style, flies the Bulk profile, and stays off the player's lists; a tanker's hold
-- takes gases and liquids only; the economy's plan gives a faction a big hauler for every few of its
-- stations; and in the Galaxy scenario a freighter and a tanker spawned beside a station are built at the
-- size their seed gives, with their holds, which their cargo pods make up. A shipyard sells a big kind its
-- class's hull.
local Registry = require('Core.ECS.Registry')
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local EconomyPlanner = require('Modules.Spawning.Managers.EconomyPlanner')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local HullClasses = require('Shared.Economy.HullClasses')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local FlightProfileRegistry = require('Shared.Registries.FlightProfileRegistry')
local Items = require('Shared.Registries.Items')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local PlayerOperations = require('Modules.Player.Managers.PlayerOperations')
local PlayerShipyard = require('Modules.Player.Managers.PlayerShipyard')
local ConstructComponents = require('Modules.Constructs.Components')
local Fitting = require('Modules.Fitting.Components')
local Physics = require('Modules.Physics.Components')
local Factions = require('Modules.Factions.Components')
local Game = require('States.App.LTheoryRedux')

---@class BigShipsTest: LimitTheoryRedux
local BigShipsTest = Subclass('BigShipsTest', Game)

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
BigShipsTest.autostartScenario = scenario
BigShipsTest.autostartSeed = 7

-- The frame the spawned ships are looked at: built and started by then.
local CHECK_FRAME = 120

function BigShipsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("BigShipsTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("BigShipsTest: FAILED: " .. what, ...)
    end
end

local function bigKinds()
    local list = {}
    for name, def in pairs(ShipKinds) do
        if def.big then list[#list + 1] = name end
    end
    table.sort(list)
    return list
end

---Each big kind: a freighter-generator hull in every style that has big ships, the Bulk profile, a cost in
---hulls; none on the player's lists.
function BigShipsTest:checkKinds()
    local kinds = bigKinds()
    self:check(#kinds >= 5, "%d big kinds", #kinds)
    local bulk = FlightProfileRegistry:get(Enums.FlightProfile.Bulk)
    self:check(bulk ~= nil and bulk.mass == 200000 and bulk.pilotTurnRate == 8,
        "the Bulk profile: %s kg, turning at %s deg/s", tostring(bulk and bulk.mass),
        tostring(bulk and bulk.pilotTurnRate))
    for _, name in ipairs(kinds) do
        local def = ShipKinds[name]
        local styled = 0
        for _, styleName in ipairs({ "Industrial", "Alien", "Crystalline", "Ancient" }) do
            local generation = HullStyles.generationOf(HullStyles.styles[styleName], name)
            if generation and generation.id == "freighter" then styled = styled + 1 end
        end
        local weight = HullClasses:weightOf(name)
        self:check(styled == 4 and def.flightProfile == "Bulk" and weight > 1 and def.capacity > 600 * 5,
            "%s: a freighter hull in %d of 4 styles, the %s profile, a %s hull worth %d solo hulls, a hold of %d",
            name, styled, tostring(def.flightProfile), HullClasses:classOf(name), weight, def.capacity)
    end
    local listed = {}
    for _, role in ipairs(PlayerOperations:roles()) do listed[role] = true end
    for _, kind in ipairs(PlayerShipyard.Kinds) do listed[kind] = true end
    local shown = 0
    for _, name in ipairs(kinds) do
        if listed[name] then shown = shown + 1 end
    end
    self:check(shown == 0 and listed.Hauler == true, "no big kind on the player's lists (%d), the hauler still is",
        shown)
end

---A tanker's hold takes gases and liquids and nothing else.
function BigShipsTest:checkTankerHold()
    local inventory = Economy.Inventory(ShipKinds.Tanker.capacity)
    inventory:setAccepts(ShipKinds.Tanker.accepts)
    local gases, fit = 0, 0
    for _, gas in pairs(Items.Gases) do
        gases = gases + 1
        if InventoryManager:getRoomFor(inventory, gas.id) > 0 then fit = fit + 1 end
    end
    self:check(gases > 0 and fit == gases, "a tanker's hold takes every gas (%d of %d)", fit, gases)
    local hydrogen, water = Items.Gases.Hydrogen.id, Items.Consumables.LiquidWater.id
    local ore = Items.RawMaterials.IronOre.id
    self:check(InventoryManager:getRoomFor(inventory, hydrogen) > 0
        and InventoryManager:getRoomFor(inventory, water) > 0 and InventoryManager:getRoomFor(inventory, ore) == 0,
        "a tanker's hold takes hydrogen (%d) and water (%d), not iron ore (%d)",
        InventoryManager:getRoomFor(inventory, hydrogen), InventoryManager:getRoomFor(inventory, water),
        InventoryManager:getRoomFor(inventory, ore))
    local accepts = inventory:getAccepts()
    self:check(accepts and #accepts == 2, "it lists what it takes (%s)",
        accepts and table.concat(accepts, ", ") or "nil")
end

---The plan gives a faction a big hauler for every three or four of its stations, the same for a seed.
function BigShipsTest:checkPlan()
    local factions, withBig, ok, same = 0, 0, true, true
    for seed = 1, 60 do
        local layout = EconomyPlanner.plan(nil, seed * 7919, 6)
        local again = EconomyPlanner.plan(nil, seed * 7919, 6)
        for i, faction in ipairs(layout and layout.factions or {}) do
            factions = factions + 1
            local count = 0
            for name, n in pairs(faction.bigShips or {}) do
                count = count + n
                ok = ok and ShipKinds[name] ~= nil and ShipKinds[name].big == true
                same = same and again.factions[i].bigShips[name] == n
            end
            local stations = #faction.stations
            ok = ok and count >= math.floor(stations / 4) and count <= math.floor(stations / 3)
            if count > 0 then withBig = withBig + 1 end
        end
    end
    self:check(ok and withBig > 0, "%d of %d planned factions have big haulers, one per 3 to 4 stations", withBig,
        factions)
    self:check(same, "the same seed plans the same big haulers")
end

---A big hull's scale is its generator's size for its seed; a legacy hull's is its hull size's.
function BigShipsTest:checkScale()
    local generation = HullStyles.generationOf(HullStyles.styles.Industrial, "Freighter")
    local radiusM = HullGenerators:get("freighter").radiusOf(11, generation.params)
    local scale = SpawnerSystem.scaleOf({ hull = Enums.ShipHulls.Large, generation = generation }, 11)
    self:check(math.abs(scale - ScaleConfig:toGameUnits(radiusM, "starSystem")) < 1e-9 and radiusM >= 125
        and radiusM <= 200, "a freighter of seed 11 is %.0f m in radius, as its generator gives", radiusM)
    local legacy = SpawnerSystem.scaleOf({ hull = Enums.ShipHulls.Large }, 11)
    self:check(legacy == Config.game.shipHulls.scale[Enums.ShipHulls.Large],
        "a legacy hull keeps its hull size's scale")
end

---A freighter and a tanker beside the first faction station.
function BigShipsTest:spawnBigShips()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local station = faction.stations[1]
        if faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and station
            and Registry:hasEntity(station) then
            self.owner = faction
            SpawnerSystem:spawnAgent({ kind = "Freighter", owner = faction.leader,
                position = SpawnerSystem:besideStation(station, 70) })
            SpawnerSystem:spawnAgent({ kind = "Tanker", owner = faction.leader,
                position = SpawnerSystem:besideStation(station, 71) })
            return
        end
    end
end

---The spawned ships: sized by their seed, on the Bulk profile, with their holds.
function BigShipsTest:checkSpawned()
    local found = {}
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        if (agent.kind == "Freighter" or agent.kind == "Tanker") and Registry:hasEntity(agent.entity) then
            found[agent.kind] = agent
        end
    end
    for _, name in ipairs({ "Freighter", "Tanker" }) do
        local agent = found[name]
        self:check(agent ~= nil, "a %s was spawned", name)
        if agent then
            local ship = agent.entity
            local rb = ship:get(Physics.RigidBody):getRigidBody()
            local expected = SpawnerSystem.scaleOf({ hull = agent.hull, generation = agent.generation }, agent.seed)
            local scale, radius = rb:getScale(), rb:getBoundingRadius()
            local metres = radius / ScaleConfig:toGameUnits(1, "starSystem")
            self:check(math.abs(scale - expected) < 1e-6 * expected and radius > 0.7 * expected
                and radius < 1.3 * expected,
                "%s: scaled by its seed (%.4g of %.4g), %.0f m in radius", name, scale, expected, metres)
            local flight = ship:get(ConstructComponents.FlightProfile)
            local class, mass = flight:getClass(), flight:getProfile().mass
            self:check(class == FlightProfileRegistry:get(Enums.FlightProfile.Bulk) and mass >= class.mass,
                "%s: flies the Bulk profile, and weighs its cargo too (%.0f kg)", name, mass)
            local inventory = ship:get(Economy.Inventory)
            local accepts = inventory and inventory:getAccepts()
            self:check(inventory ~= nil and inventory:getCapacity() == ShipKinds[name].capacity
                and ((name == "Tanker") == (accepts ~= nil)),
                "%s: a hold of %s, taking %s", name, tostring(inventory and inventory:getCapacity()),
                accepts and table.concat(accepts, ", ") or "anything")
            local pods = ship:get(Fitting.Slots):getStats().hold
            self:check(pods == ShipKinds[name].capacity, "%s: its pods make up its hold (%g)", name, pods)
        end
    end
end

---A shipyard sells a big kind's hull of its class (`HullClasses`): the leader pays its asking price.
function BigShipsTest:checkBuyHulls()
    local hullId = HullClasses:itemOf("Freighter")
    local yard
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" and Registry:hasEntity(station.entity) then yard = station.entity break end
    end
    if not self.owner then return end
    if not yard then
        -- A shipyard of the owner's beside its station, for the purchase
        yard = SpawnerSystem:spawnStation({ kind = "Shipyard", owner = self.owner.leader,
            position = SpawnerSystem:besideStation(self.owner.stations[1], 90), seed = 4242 })
    end
    self:check(yard ~= nil, "there is a shipyard to buy hulls from")
    if not yard then return end
    local inventory = yard:get(Economy.Inventory)
    local before = InventoryManager:count(inventory, hullId)
    if before < 1 then
        InventoryManager:add(inventory, hullId, 1)
        before = InventoryManager:count(inventory, hullId)
    end
    local leader = self.owner.leader
    AccountManager:deposit(AccountManager:accountOf(leader), 10e6, "test")
    local price = SpawnerSystem:buyHull(leader, "Freighter")
    local after = InventoryManager:count(inventory, hullId)
    self:check(price ~= nil and before - after == 1, "a shipyard sells a freighter's large hull for %s (%d left of %d)",
        tostring(price), after, before)
end

function BigShipsTest:onPostSim(data)
    Game.onPostSim(self, data)
    if not self.playerShip or self.historyTimelapse then return end
    self.frames = (self.frames or 0) + 1
    if self.frames == 1 then
        self:checkKinds()
        self:checkTankerHold()
        self:checkPlan()
        self:checkScale()
    elseif self.frames == 2 then
        self:spawnBigShips()
    elseif self.frames == CHECK_FRAME then
        self:checkSpawned()
        self:checkBuyHulls()
        Log.Info("BigShipsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
        self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return BigShipsTest

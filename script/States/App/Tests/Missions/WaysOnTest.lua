--[[
WaysOnTest: checks what follows the guided start (doc/script/missions.md, "The guided start"): the way to a war
front (`FrontMissions`) and the ways on (`WayMissions`). A bare world: a ship, a station and a small galaxy of four
systems in a row, with a war in the third; the battle is one the test puts there, and what ships, a realm's service
and buildings cost is given by the test.

- `Fronts` finds the nearest war within so many gates, by the rule the live fronts have, and none in peace.
- The mission goes there, is done by watching a battle from a distance and not without one, says what each choice
  brings, and closes with the war. Two gates are the farthest it leads.
- The ways on are offered side by side once, each with its price or what it asks for; one gone already isn't. None
  is followed for the player, and each is done as they go it.

Logs "WaysOnTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Entity = require('Core.ECS.Entity')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local NameComponent = require('Modules.Core.Components.NameComponent')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local WarFrontSystem = require('Modules.Factions.Systems.WarFrontSystem')
local BattleSystem = require('Modules.Factions.Systems.BattleSystem')
local Fronts = require('Modules.Factions.Managers.Fronts')
local Atlas = require('Modules.Discovery.Managers.Atlas')
local FarAssets = require('Modules.Player.Managers.FarAssets')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local Genesis = require('Modules.History').Genesis
local Narrator = require('Shared.History.Narrator')
local Missions = require('Modules.Missions')

---@class WaysOnTest: Application
local WaysOnTest = Subclass("WaysOnTest", Application)

function WaysOnTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("WaysOnTest: FAILED: " .. what, ...)
    end
end

local function placed(name, km, ...)
    local entity = Entity.Create(name, NameComponent(name), PhysicsComponents.Transform(),
        PhysicsComponents.RigidBody(), ...)
    entity:get(PhysicsComponents.Transform):setPos(Position(ScaleConfig:toGameUnits(km * 1000, "starSystem"), 0, 0))
    return entity
end

---Four systems in a row: 1 - 2 - 3 - 4. Faction 1 holds the first three, faction 2 the last.
function WaysOnTest:makeModel()
    local model = { war = true, systems = {}, factions = { { id = 1, name = "the Orsa Union", alive = true },
        { id = 2, name = "the Vel Empire", alive = true } } }
    for i = 1, 4 do
        model.systems[i] = { id = i, owner = i < 4 and 1 or 2, links = {},
            holdings = { { faction = i < 4 and 1 or 2, stations = 2, fleet = 10 } } }
    end
    for i = 1, 3 do
        table.insert(model.systems[i].links, i + 1)
        table.insert(model.systems[i + 1].links, 1, i)
    end
    function model:atWar(a, b) return self.war and a ~= b end
    return model
end

local function stepText(mission)
    local view = Missions.Manager:viewOf(mission)
    return Missions.Manager:stepText(view, view.data:currentStep())
end

function WaysOnTest:pass(seconds)
    local step = { deltaTime = function() return 1 end }
    for _ = 1, seconds do
        self.time = self.time + 1
        Missions.System:onPreSim(step)
    end
end

function WaysOnTest:checkFronts()
    self:check(Fronts.nearest(1, 1) == nil, "no war within a gate of the first system")
    local front = Fronts.nearest(1, 2)
    self:check(front ~= nil and front.system == 3 and front.attacker == 2 and front.defender == 1, "one within two")
    self:check(front ~= nil and Fronts.find(Fronts.keyOf(front)).system == 3, "it is found by its key")
    self:check(Fronts.nearest(1, 2, function(system) return system ~= 3 end) == nil, "not one with no way there")
    local said = Fronts.choices(front)
    self:check(said:find("Shoot at either:", 1, true) ~= nil, "either side's law acts: %s", said)
    self.enforces = { "stations", "realm" }
    said = Fronts.choices(front)
    self:check(said:find("Shoot at the Orsa Union near its stations", 1, true) ~= nil
        or said:find("Shoot at Orsa Union near its stations", 1, true) ~= nil, "each its own way: %s", said)
    self.enforces = { "realm", "realm" }
    self.model.war = false
    self:check(Fronts.nearest(1, 2) == nil, "none in peace")
    self.model.war = true
end

function WaysOnTest:checkFrontMission()
    Atlas.here = 1
    local mission = Missions.Fronts.offerNearest()
    self:check(mission ~= nil, "the front two gates away is offered")
    if not mission then return end
    local view = Missions.Manager:viewOf(mission)
    self:check(stepText(mission) == "Travel to the Sys3 system", "first the way there: %s", stepText(mission))
    self:check(Missions.Fronts.offerNearest() == nil, "once")

    -- There: the post is attacked through the gate.
    Atlas.here = 3
    local gate, post = placed("Gate", 100), self.station
    local attacker = Entity.Create("Vel")
    WarFrontSystem.fronts = { { toward = 4, gate = gate, enemy = 2, enemyEntry = { entity = attacker, stations = {} },
        allies = {}, defenders = {}, waves = 0, nextWaveAt = 0 } }
    WarFrontSystem.targetOf = function() return post end
    self:pass(2)
    self:check(stepText(mission):find("Refinery", 1, true) ~= nil, "then to the post: %s", stepText(mission))
    self:pass(100)
    self:check(view.data:isActive(), "it isn't seen from afar")
    post:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self:pass(5)
    self:check(stepText(mission):find("Quiet", 1, true) ~= nil, "nobody fights yet: %s", stepText(mission))
    BattleSystem.battles = { { id = 1, x = 0, y = 0, z = 0, sides = {
        { teams = { [attacker.id] = true }, strength = 5 }, { teams = { [99999] = true }, strength = 4 } } } }
    self:pass(30)
    self:check(stepText(mission):find("Watch from here", 1, true) ~= nil and view.data:isActive(), "it is watched")
    Atlas.here = 2
    self:pass(2)
    self:check(stepText(mission):find("Travel", 1, true) ~= nil, "who leaves is sent back")
    Atlas.here = 3
    self:pass(40)
    self:check(view.data.status == "complete", "a minute in all is enough: %s", view.data.status)
    BattleSystem.battles = {}

    Missions.Sources.offered.Front = nil
    mission = Missions.Fronts.offerNearest()
    self.model.war = false
    self:pass(6)
    self:check(mission and Missions.Manager:dataOf(mission).status == "closed", "peace closes it")
    WarFrontSystem.fronts, WarFrontSystem.targetOf = {}, nil
    Missions.Sources.offered.Front = nil
    self:check(Missions.Fronts.offerNearest() == nil, "and there is none to offer")
end

function WaysOnTest:checkWays()
    local PlayerShipyard = require('Modules.Player.Managers.PlayerShipyard')
    local PlayerCommission = require('Modules.Player.Managers.PlayerCommission')
    local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
    local PlayerStations = require('Modules.Player.Managers.PlayerStations')
    local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
    local fleet, serves, stations, why = {}, false, {}, "your standing must be Friendly"
    PlayerShipyard.hullAt = function() return 1000, 1 end
    PlayerShipyard.offers = function() return { { kind = "Hauler", price = 42000 }, { kind = "Miner", price = 40000 },
        { kind = "Fighter", price = 1000, needs = "x" } } end
    PlayerFleet.ships = function() return fleet end
    PlayerCommission.offerAt = function() return {}, why end
    PlayerCommission.serves = function() return serves end
    PlayerStations.here = function() return stations end
    ConstructionSites.quote = function(spec) return { total = spec.kind == "Refinery" and 250000 or 300000 } end

    local list = Missions.Ways.offer()
    self:check(#list == 3, "three ways side by side: %d", #list)
    if #list < 3 then return end
    self:check(Missions.Manager:title(Missions.Manager:viewOf(list[1])) == "A second ship", "the ship first")
    self:check(stepText(list[1]):find("40,000 cr for a Miner", 1, true) ~= nil, "its price: %s", stepText(list[1]))
    self:check(stepText(list[2]):find("Friendly", 1, true) ~= nil, "what a realm asks for: %s", stepText(list[2]))
    self:check(stepText(list[3]):find("250,000 cr", 1, true) ~= nil, "a station's price: %s", stepText(list[3]))
    for _, mission in ipairs(list) do
        Log.Info("WaysOnTest: %s: %s", Missions.Manager:title(Missions.Manager:viewOf(mission)), stepText(mission))
    end
    self:check(#Missions.Ways.offer() == 0, "each once")

    AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), 260000, "test")
    why = nil
    self:pass(12)
    self:check(stepText(list[1]):find("Buy it at", 1, true) ~= nil, "with the money: %s", stepText(list[1]))
    self:check(stepText(list[2]):find("Join at", 1, true) ~= nil, "with the standing: %s", stepText(list[2]))
    self:check(stepText(list[3]):find("Build here", 1, true) ~= nil, "and to build: %s", stepText(list[3]))
    fleet, serves, stations = { {} }, true, { {} }
    self:pass(2)
    for i, mission in ipairs(list) do
        self:check(Missions.Manager:dataOf(mission).status == "complete", "way %d gone", i)
    end
    Missions.Sources.offered.Ways = nil
    self:check(#Missions.Ways.offer() == 0, "none is offered to who has gone them all")
end

function WaysOnTest:onInit()
    self.passed, self.failed, self.time, self.enforces = 0, 0, 100, { "realm", "realm" }
    MarketplaceSystem.now = function() return self.time end
    self.model = self:makeModel()
    Genesis.last = { model = self.model, taken = { system = { id = 1 } } }
    Narrator.systemName = function(_, id) return "Sys" .. tostring(id) end
    FarAssets.journeyToward = function() return { position = Position(0, 0, 0) }, false end
    LawSystem.lawOfRealm = function(_, id) return { enforces = self.enforces[id] } end
    local ship = placed("Ship", 0)
    ship:add(ConstructComponents.ShipData())
    PlayerManager:begin(ship, { name = "Orsa Venn", credits = 100 })
    self.station = placed("Refinery Shodau", 60, Economy.Marketplace())
    SpawnerSystem.stations = { { entity = self.station, kind = "Refinery" } }
    self:checkFronts()
    self:checkFrontMission()
    self:checkWays()
    Log.Info("WaysOnTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("WaysOnTest failed") end
    self:quit(0)
end

return WaysOnTest

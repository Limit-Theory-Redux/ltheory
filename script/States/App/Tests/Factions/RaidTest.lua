-- Raids (`RaidSystem`, doc/script/factions.md): starts the Galaxy scenario with a history and, out in space,
-- lets marauders' fighters hunt an unarmed hauler with cargo:
-- - one fighter alone: the raid begins, the hauler runs and calls over the radio, charges its travel drive under
--   fire, and gets away with its cargo;
-- - three: they keep the drive from filling and take cargo, and the hauler's hull is not shot down;
-- - three, with the hauler beside a station: it makes for a port there, and keeps its cargo;
-- - one, then three, all of them virtual, far from the player: it ends as it does in the scene;
-- - a patrol of the hauler's faction comes close during the raid: the raider leaves without cargo;
-- - the player's armed ship comes close: the raider leaves, the hauler thanks the player, and their standing
--   with the hauler's realm rises, but only once for the same ship.
-- Then a raider robs the building depot of an unfinished station of that faction, which calls over the radio, and
-- leaves what is built in; one with two guards near is no prey.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/RaidTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Construction = require('Modules.Construction.Components')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local Depots = require('Modules.Construction.Managers.Depots')
local Economy = require('Modules.Economy.Components')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local CombatAgentSystem = require('Modules.Factions.Systems.CombatAgentSystem')
local Reputation = require('Modules.Factions.Managers.Reputation')
local RaidSystem = require('Modules.Factions.Systems.RaidSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local Radio = require('Modules.Comms').Radio
local HoldUp = require('Modules.Factions.Managers.HoldUp')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local DormantShips = require('Modules.Presence').DormantShips
local EntityPosition = require('Shared.Helpers.EntityPosition')
local Items = require('Shared.Registries.Items')
local WorldEvents = require('Shared.Helpers.WorldEvents')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

local RaidTest = Subclass("RaidTest", Game)

-- Seconds a raid may take, metres the raider starts from the hauler, and the hauler's cargo.
local RAID_S, START_M, CARGO = 240, 20e3, 20
-- How far from the hauler a patrol turns up, in metres.
local GUARD_M = 5e3
-- Metres the raiders start from the hauler in the hold-ups: in the scene, and where all of them are virtual before the
-- alarm. The player's from it then. How much of its hull a robbed hauler has left at least.
local CLOSE_M, VIRTUAL_M, FAR_M, HULL_LEFT = 5e3, 25e3, 400e3, 0.25

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
RaidTest.autostartScenario = scenario
RaidTest.autostartSeed = 7

function RaidTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("RaidTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RaidTest: FAILED: " .. what, ...)
    end
    return ok
end

function RaidTest:finish()
    self.done = true
    for _, unsubscribe in ipairs(self.unsubscribe or {}) do unsubscribe() end
    Log.Info("RaidTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function now() return MarketplaceSystem:now() end

---@param at Position
---@param dx number Metres
---@param dy number|nil
local function off(at, dx, dy)
    return Position(at.x + ScaleConfig:toGameUnits(dx, "starSystem"),
        at.y + ScaleConfig:toGameUnits(dy or 0, "starSystem"), at.z)
end

local function metres(a, b)
    return EntityPosition.Get(a):distance(EntityPosition.Get(b)) / ScaleConfig:toGameUnits(1, "starSystem")
end

---@param frail boolean|nil Whether it keeps its kind's hull
function RaidTest:spawn(kind, owner, at, task, frail)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = false, position = at })
    if not frail then
        local health = ship:get(CoreComponents.Health)
        health:setMaxHealth(1e7)
        health:setCurrentHealth(1e7)
    end
    if task then ship:add(Factions.CombatAgent(task, { off(at, 500), off(at, -500) })) end
    return ship
end

---A hauler with cargo and a raider after it, `y` metres off to the side of the others.
function RaidTest:raid(y)
    local at = off(self.at, 0, y)
    self.hauler = self:spawn("Hauler", self.entry.leader, at)
    local item = Items.RawMaterials.IronOre.id
    InventoryManager:add(self.hauler:get(Economy.Inventory), item, CARGO)
    self.item, self.raidAt = item, at
    self.raider = self:spawn("Fighter", self.marauders, off(at, START_M), Enums.CombatTask.Raid)
    self.raider:get(Factions.CombatAgent).target = self.hauler.id
    self.begun, self.ended, self.farthest, self.start = nil, nil, 0, now()
    self:movePlayer(off(at, 0, 30e3))
end

---A hauler with cargo at `at` and `count` raiders after it, `startM` metres off, all with their kinds' hulls. The
---player is `playerM` metres off.
function RaidTest:holdUp(at, count, playerM, startM)
    self.hauler = self:spawn("Hauler", self.entry.leader, at, nil, true)
    self.item, self.raidAt = Items.RawMaterials.IronOre.id, at
    InventoryManager:add(self.hauler:get(Economy.Inventory), self.item, CARGO)
    self.raiders = {}
    for i = 1, count do
        local from = off(at, startM or CLOSE_M, (i - 1) * 300)
        local raider = self:spawn("Fighter", self.marauders, from, Enums.CombatTask.Raid, true)
        raider:get(Factions.CombatAgent).target = self.hauler.id
        self.raiders[i] = raider
    end
    self.raider = self.raiders[1]
    self.begun, self.ended, self.ran, self.farthest, self.start = nil, nil, nil, 0, now()
    self.leastHull, self.topCharge, self.chargeAt, self.fire = 1, 0, nil, nil
    self:movePlayer(off(at, 0, playerM))
end

---What the hauler of a hold-up went through: the least of its hull, the most of its drive's charge, and until the
---raid's end the raiders' damage since they struck.
function RaidTest:watch()
    local health, drive = self.hauler:get(CoreComponents.Health), self.hauler:get(ConstructComponents.TravelDrive)
    self.leastHull = math.min(self.leastHull, health:getCurrentHealth() / health:getMaxHealth())
    if drive:getState() == "charging" then
        self.chargeAt = self.chargeAt or now()
        self.topCharge = math.max(self.topCharge, drive:getChargeProgress())
    end
    local ship = HoldUp.ships[self.hauler.id]
    if ship and ship.struckAt and not self.ended then
        self.fire = { at = ship.struckAt, seconds = now() - ship.struckAt, dealt = ship.dealt }
    end
end

function RaidTest:logFire()
    local fire = self.fire
    if not fire then return Log.Info("RaidTest: they never struck") end
    Log.Info("RaidTest: they did %.0f damage in %.1f s, %.0f a second; the drive began to charge %.1f s after they "
        .. "struck and came to %.0f%%", fire.dealt, fire.seconds, fire.dealt / math.max(fire.seconds, 0.1),
        (self.chargeAt or math.huge) - fire.at, self.topCharge * 100)
end

---A patrol of the hauler's faction, off to the side of the raider's way to it. It comes once the raid has begun:
---a raider that is shot at on its way turns on whoever shoots, and there would be no raid.
function RaidTest:guard()
    self.patrol = self:spawn("Fighter", self.entry.leader, off(EntityPosition.Get(self.hauler), 0, -GUARD_M),
        Enums.CombatTask.Patrol)
end

function RaidTest:cargo() return InventoryManager:count(self.hauler:get(Economy.Inventory), self.item) end

function RaidTest:movePlayer(at)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function RaidTest:retire()
    local ships = { self.hauler, self.raider }
    ships[#ships + 1] = self.patrol
    for i = 2, #(self.raiders or {}) do ships[#ships + 1] = self.raiders[i] end
    self.raiders = nil
    for _, ship in ipairs(ships) do
        if Registry:hasEntity(ship) then
            if ship:get(Factions.CombatAgent) then
                require('Modules.Factions.Systems.CombatAgentSystem'):release(ship)
            end
            ship:get(PhysicsComponents.RigidBody):getRigidBody():setPos(off(self.at, 5e8, 1e6 * (ship.id % 50)))
        end
    end
    self.patrol = nil
end

---Whether the hauler made a call of `kind` in this raid.
function RaidTest:called(kind)
    for _, call in ipairs(Radio.calls) do
        if call.sender.id == self.hauler.id and call.kind == kind then return call end
    end
    return nil
end

---How the raid ended, and who saw to it.
---@return string
function RaidTest:outcome()
    local by = self.ended.by
    if not by then return self.ended.outcome end
    local name = by:get(require('Modules.Core.Components.NameComponent'))
    return string.format("%s by %s", self.ended.outcome,
        by.id == self.playerShip.id and "the player" or name and name:getName() or tostring(by))
end

---Waits for the raid's end. True once it came; ends the test when it doesn't.
function RaidTest:over()
    if self.begun then self.farthest = math.max(self.farthest, metres(self.hauler, self.playerShip)) end
    if self.ended then return true end
    if now() - self.start > RAID_S then
        self:check(false, "the raid ends within %d s (begun: %s, raider %.1f km from the hauler)", RAID_S,
            tostring(self.begun ~= nil), metres(self.raider, self.hauler) / 1e3)
        self:finish()
    end
    return false
end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    for _, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and entry.leader and not FactionManager:isMarauders(entry.entity)
            and not FactionManager:liegeOf(entry.entity)
            and (not self.entry or entry.entity.id < self.entry.entity.id) then
            self.entry = entry
        end
    end
    if not self:check(self.entry ~= nil, "a faction is here") then return self:finish() end
    for _, faction in ipairs(FactionManager:all()) do
        if FactionManager:isMarauders(faction) then self.marauders = self.marauders or faction end
    end
    self.marauders = self.marauders or
        FactionManager:create({ type = Enums.FactionType.Marauders, name = "Test Marauders" })
    -- Away from everyone else.
    self.at = off(EntityPosition.Get(self.playerShip), 0, 3e6)
    local health = self.playerShip:get(CoreComponents.Health)
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
    self.unsubscribe = {
        WorldEvents:subscribe("RaidBegun", function(e)
            if self.hauler and e.ship.id == self.hauler.id then self.begun = self.begun or now() end
        end),
        WorldEvents:subscribe("RaidEnded", function(e)
            if self.hauler and e.ship.id == self.hauler.id then self.ended = self.ended or e end
        end),
    }
    self:holdUp(self.at, 1, 20e3)
    self.step = "alone"
end

function steps.alone(self)
    self:watch()
    if self.begun and not self.ran and now() - self.begun > 5 then
        self.ran = EntityPosition.Get(self.hauler):distance(self.raidAt) / ScaleConfig:toGameUnits(1, "starSystem")
    end
    if not self:over() then return end
    self:logFire()
    self:check(self.ended.outcome == "escaped" and self:cargo() == CARGO,
        "one raider: %s after %.0f s, %d of %d cargo left, %.0f%% hull, charged up to %.0f%%", self:outcome(),
        now() - self.begun, self:cargo(), CARGO, self.leastHull * 100, self.topCharge * 100)
    self:check((self.ran or 0) > 100, "the hauler ran: %.0f m in 5 s", self.ran or 0)
    self:check(self:called("raided") ~= nil, "it called for help over the radio")
    self:check(not HoldUp:canHold({ self.raider }, self.hauler), "one raider picks no such prey itself")
    self:retire()
    self:holdUp(off(self.at, 0, 4e6), 3, 20e3)
    self.step = "three"
end

function steps.three(self)
    self:watch()
    if not self:over() then return end
    if not self.robbedAt then
        self.robbedAt = now()
        self:logFire()
        self:check(self.ended.outcome == "robbed" and self:cargo() < CARGO,
            "three raiders: %s after %.0f s, %d of %d cargo left, its drive never over %.0f%%", self:outcome(),
            now() - self.begun, self:cargo(), CARGO, self.topCharge * 100)
        local took = 0
        for _, line in ipairs(self.ended.cargo or {}) do took = took + line.count end
        self:check(took == CARGO - self:cargo(), "the raid's end tells what they took: %d units", took)
    end
    -- What they have fired still lands.
    if now() - self.robbedAt < 10 then return end
    self:check(self.leastHull > HULL_LEFT, "they don't shoot it down: %.0f%% of its hull left", self.leastHull * 100)
    self:retire()
    self:station()
end

---A hauler beside a station of its own faction, and three raiders.
function RaidTest:station()
    local at = off(self.at, 0, 5e6)
    local station = SpawnerSystem:spawnStation({ kind = "Outpost", owner = self.entry.leader, position = at })
    local radius = station:get(PhysicsComponents.RigidBody):getRigidBody():getBoundingRadius()
        / ScaleConfig:toGameUnits(1, "starSystem")
    self:holdUp(off(at, radius + 800), 3, 20e3)
    self.refuge = station
    self.step = "station"
end

function steps.station(self)
    self.waited = (self.waited or 0) + 1
    if self.waited < 5 then return end
    if self.waited == 5 then
        self:check(HoldUp.refugeOf(self.hauler) == self.refuge, "beside a station, its port is nearer than the way out")
    end
    local docked = DockingSystem:isDocked(self.hauler)
    if not docked and self:cargo() == CARGO and now() - self.start < RAID_S then return end
    self:check(docked and self:cargo() == CARGO, "it makes port after %.0f s with %d of %d cargo (raid: %s)",
        now() - self.start, self:cargo(), CARGO, self.ended and self:outcome() or "none")
    self.waited = nil
    DockingSystem:release(self.hauler)
    self:retire()
    self:far(1)
end

---A hold-up by `count` raiders far from the player.
function RaidTest:far(count)
    self:holdUp(off(self.at, 0, (6 + count) * 1e6), count, FAR_M, VIRTUAL_M)
    DormantShips:allow(self.hauler)
    for _, raider in ipairs(self.raiders) do DormantShips:allow(raider) end
    self.step = "far"
end

function steps.far(self)
    local count, asleep = #self.raiders, DormantShips:isDormant(self.hauler)
    for _, raider in ipairs(self.raiders) do asleep = asleep and DormantShips:isDormant(raider) end
    self.slept = self.slept or asleep
    local robbed, gone = self:cargo() < CARGO, self.raider:get(Factions.CombatAgent).target == nil
    if not robbed and not gone and now() - self.start < RAID_S then return end
    self:check(self.slept and robbed == (count > 1) and (robbed or gone),
        "far from the player, %d raider(s): %s after %.0f s, %d of %d cargo left (virtual: %s)", count,
        robbed and "robbed" or gone and "let go" or "undecided", now() - self.start, self:cargo(), CARGO,
        tostring(self.slept))
    self.slept = nil
    for _, raider in ipairs(self.raiders) do DormantShips:wake(raider) end
    DormantShips:wake(self.hauler)
    self:retire()
    if count == 1 then return self:far(3) end
    self:raid(1e6)
    self.step = "patrol"
end

function steps.patrol(self)
    if self.begun and not self.patrol then self:guard() end
    if not self:over() then return end
    self:check((self.ended.outcome == "drivenOff" or self.ended.outcome == "destroyed")
        and self.ended.by ~= nil and self.ended.by.id == self.patrol.id and self:cargo() == CARGO,
        "a patrol comes: %s after %.0f s, %d of %d cargo left", self:outcome(), now() - self.begun, self:cargo(),
        CARGO)
    self:retire()
    self:check(self.playerShip:get(ConstructComponents.WeaponControl) ~= nil, "the player's ship is armed")
    self:raid(2e6)
    self.standing = Reputation:standing(select(2, Reputation:realmOf(self.hauler)))
    self.step = "player"
end

function steps.player(self)
    -- The player stays beside the hauler.
    if self.begun and not self.ended then self:movePlayer(off(EntityPosition.Get(self.raider), 1500)) end
    if not self:over() then return end
    local _, history = Reputation:realmOf(self.hauler)
    if not self.thanked then
        self.thanked = now()
        self:check(self.ended.outcome == "drivenOff" and self.ended.by ~= nil
            and self.ended.by.id == self.playerShip.id and self:cargo() == CARGO,
            "the player comes: %s, %d of %d cargo left", self:outcome(), self:cargo(), CARGO)
        self:check(history == nil or Reputation:standing(history) > self.standing, "the player's standing rises")
        self.raised = Reputation:standing(history)
    end
    local call = self:called("saved")
    if not call and now() - self.thanked < 10 then return end
    self:check(call ~= nil, "the hauler thanks the player: %s", call and call.text or "nothing")
    RaidSystem:closing(self.raider, self.hauler, now())
    RaidSystem:drivenOff(self.raider, self.playerShip)
    self:check(Reputation:standing(history) == self.raised, "saved again at once, it rises no further")
    self:retire()
    self:depot()
end

---An unfinished station of the faction's far from everyone, with goods at its depot, some of them built in, and a
---raider that looks for prey near it.
function RaidTest:depot()
    local leader = self.entry.leader
    for _, site in ipairs(ConstructionSites.openOf(leader)) do ConstructionSites.abandon(site) end
    AccountManager:accountOf(leader):setAccountBalance(1e6)
    local at = off(self.at, 0, 3e6)
    local site, why = ConstructionSites.found({ kind = "Outpost", owner = leader, position = at })
    if not self:check(site ~= nil, "a station is founded (%s)", tostring(why)) then return self:finish() end
    self.site, self.depotOf = site, Depots.raise(site)
    self.depotOf:get(Construction.Depot).openAt = now()
    local data = site:get(Construction.ConstructionSite)
    for _, g in ipairs(data.goods) do InventoryManager:add(site:get(Economy.Inventory), g.item, g.count) end
    -- No drones of its own finish it meanwhile.
    data.goods[#data.goods + 1] = { item = Items.RawMaterials.IronOre.id, count = 1e6 }
    data.built = ConstructionSites.stateOf(site).delivered / 2
    self.hauler = self.depotOf
    self:movePlayer(off(at, 0, 60e3))
    self.begun, self.ended, self.farthest, self.start, self.raider = nil, nil, 0, now(), nil
    self.step = "depot"
end

function steps.depot(self)
    if not self.raider then
        if not Depots.isOpen(self.depotOf) then return end
        self.unsubscribe[#self.unsubscribe + 1] = WorldEvents:subscribe("DepotRobbed", function(e)
            if e.station == self.depotOf then self.taken = e.units end
        end)
        self.raider = self:spawn("Fighter", self.marauders, off(EntityPosition.Get(self.depotOf), 0, START_M),
            Enums.CombatTask.Raid)
        self.start = now()
        return
    end
    if not self:over() then return end
    local state = ConstructionSites.stateOf(self.site)
    self:check(self.ended.outcome == "robbed" and (self.taken or 0) > 0 and state.delivered >= state.built,
        "a raider comes to the depot: %s after %.0f s, %d units taken, %.0f left with %.0f built in", self:outcome(),
        now() - self.begun, self.taken or 0, state.delivered, state.built)
    self:check(self:called("depotRaided") ~= nil, "it called for help over the radio")
    local data, at, own = self.depotOf:get(Construction.Depot), EntityPosition.Get(self.raider), self.marauders
    self:check(CombatAgentSystem:findDepot(self.raider, at, own) == nil, "it is left alone for a while then")
    data.robbedAt = nil
    self:check(CombatAgentSystem:findDepot(self.raider, at, own) == self.depotOf, "later it is prey again")
    for i = 1, 2 do
        self:spawn("Fighter", self.entry.leader, off(EntityPosition.Get(self.depotOf), 10e3 * i, 10e3),
            Enums.CombatTask.Patrol)
    end
    self.step = "guarded"
end

function steps.guarded(self)
    -- The guards are found from the next frame on.
    self.waited = (self.waited or 0) + 1
    if self.waited < 10 then return end
    self:check(CombatAgentSystem:findDepot(self.raider, EntityPosition.Get(self.raider), self.marauders) == nil,
        "with two guards near it is none")
    self:finish()
end

function RaidTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    steps[self.step or "start"](self)
end

return RaidTest

-- Raids (`RaidSystem`, doc/script/factions.md): starts the Galaxy scenario with a history and, out in space,
-- lets a marauders' fighter hunt an unarmed hauler with cargo three times:
-- - nobody comes: the raid begins, the hauler runs and calls over the radio, and in the end its cargo is taken;
-- - a patrol of the hauler's faction comes close during the raid: the raider leaves without cargo;
-- - the player's armed ship comes close: the raider leaves, the hauler thanks the player, and their standing
--   with the hauler's realm rises, but only once for the same ship.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/RaidTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Reputation = require('Modules.Factions.Managers.Reputation')
local RaidSystem = require('Modules.Factions.Systems.RaidSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local Radio = require('Modules.Comms').Radio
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

function RaidTest:spawn(kind, owner, at, task)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = false, position = at })
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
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
    for _, ship in ipairs({ self.hauler, self.raider, self.patrol }) do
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
    self:raid(0)
    self.step = "alone"
end

function steps.alone(self)
    if self.begun and not self.ran and now() - self.begun > 5 then
        self.ran = EntityPosition.Get(self.hauler):distance(self.raidAt) / ScaleConfig:toGameUnits(1, "starSystem")
    end
    if not self:over() then return end
    self:check(self.ended.outcome == "robbed" and self:cargo() < CARGO,
        "nobody comes: %s after %.0f s, %d of %d cargo left", self:outcome(), now() - self.begun, self:cargo(),
        CARGO)
    self:check((self.ran or 0) > 100, "the hauler ran: %.0f m in 5 s", self.ran or 0)
    self:check(self:called("raided") ~= nil, "it called for help over the radio")
    self:retire()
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
    self:finish()
end

function RaidTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    steps[self.step or "start"](self)
end

return RaidTest

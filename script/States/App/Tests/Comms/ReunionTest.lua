--[[
ReunionTest: checks that captains remember who saved or robbed them (`MemoryComponent.deeds`) and say so when they
meet again (`ReunionSystem`), with the Morale setting off. A bare world of crewed ships, with the clock moved by
the test; what happens to them is reported as the game reports it.

- A captain the player saved greets them by name, once: not at once, not from afar, but after a while and near; and
  still does after their memory was saved and loaded.
- One the player robbed warns the ships around.
- The same between two captains, heard by the player beside them.
- A player who goes on as someone else isn't known.
- Morale and opinions stay as they were.

Logs "ReunionTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local SaveSchema = require('Core.Save.SaveSchema')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local NameComponent = require('Modules.Core.Components.NameComponent')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local People = require('Modules.People.Components')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Comms = require('Modules.Comms')
local SimClock = require('Shared.Helpers.SimClock')
local WorldEvents = require('Shared.Helpers.WorldEvents')
require('Modules.People.Save')

---@class ReunionTest: Application
local ReunionTest = Subclass("ReunionTest", Application)

local STEP = 0.5

function ReunionTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ReunionTest: FAILED: " .. what, ...)
    end
end

local function moveTo(ship, km)
    ship:get(PhysicsComponents.Transform):setPos(Position(ScaleConfig:toGameUnits(km * 1000, "starSystem"), 0, 0))
end

function ReunionTest:ship(name, km)
    local ship = Entity.Create(name, NameComponent(name), PhysicsComponents.Transform(), PhysicsComponents.RigidBody())
    ship:add(ConstructComponents.ShipData())
    PeopleManager:man(ship, { roles = { "Captain" }, rng = self.rng })
    moveTo(ship, km)
    return ship
end

---Lets `seconds` pass.
function ReunionTest:pass(seconds)
    local step = { deltaTime = function() return STEP end }
    for _ = 1, seconds / STEP do
        self.time, SimClock.time = self.time + STEP, SimClock.time + STEP
        Comms.Reunions:onPreSim(step)
        Comms.Radio:onPostSim(step)
    end
end

local function said(kind)
    local calls = {}
    for _, call in ipairs(Comms.Radio.calls) do
        if call.kind == kind then calls[#calls + 1] = call end
    end
    return calls
end

local function memoryOf(ship) return PeopleManager:commanderOf(ship):get(People.Memory) end

function ReunionTest:checkPlayer(player)
    local saved, robbed = self:ship("Hauler Veshka", 2), self:ship("Hauler Morn", 3)
    local morale = PeopleManager:commanderOf(saved):get(People.Person):getMorale()
    WorldEvents:report("ShipSaved", { ship = saved, by = player })
    WorldEvents:report("Surrendered", { ship = robbed, by = player, what = "cargo" })
    self:check(#memoryOf(saved).deeds == 1 and #memoryOf(robbed).deeds == 1, "both keep it")
    self:check(#memoryOf(saved):getEntries() == 0 and next(memoryOf(saved).opinions) == nil
        and PeopleManager:commanderOf(saved):get(People.Person):getMorale() == morale, "nothing of Morale comes on")
    self:pass(60)
    self:check(#Comms.Radio.calls == 0, "no word of it at once")
    moveTo(saved, 200)
    moveTo(robbed, 200)
    self:pass(300)
    self:check(#Comms.Radio.calls == 0, "nor from afar")

    -- As a save has it, and in a new world.
    local ctx = { refOf = function(_, id) return id end, idOf = function(_, id) return id end }
    local list, memory = SaveSchema.of(People.Memory).fields.deeds.type, memoryOf(saved)
    memory.deeds = list.load(list.save(memory.deeds, ctx), ctx)
    Comms.clear()

    moveTo(saved, 4)
    self:pass(30)
    local greets = said("savedBefore")
    self:check(#greets == 1 and greets[1].name == "Hauler Veshka" and greets[1].text:find("Orsa Venn", 1, true) ~= nil,
        "the one saved greets the player by name: %s", greets[1] and greets[1].text or "nothing")
    moveTo(robbed, 4)
    self:pass(30)
    local warns = said("robbedBefore")
    self:check(#warns == 1 and warns[1].text:find("Orsa Venn", 1, true) ~= nil, "the one robbed warns: %s",
        warns[1] and warns[1].text or "nothing")
    self:pass(300)
    self:check(#said("savedBefore") == 1 and #said("robbedBefore") == 1, "each once")
end

function ReunionTest:checkCaptains()
    Comms.clear()
    local trader, guard = self:ship("Hauler Tis", 6), self:ship("Fighter 1", 7)
    WorldEvents:report("ShipSaved", { ship = trader, by = guard })
    self:pass(320)
    local greets = said("savedBefore")
    local name = PeopleManager:commanderOf(guard):get(NameComponent):getName()
    self:check(#greets == 1 and greets[1].text:find(name, 1, true) ~= nil, "a captain greets another: %s",
        greets[1] and greets[1].text or "nothing")
end

function ReunionTest:checkNewLife(player)
    Comms.clear()
    local ship = self:ship("Hauler Quen", 5)
    WorldEvents:report("ShipSaved", { ship = ship, by = player })
    PlayerManager:become({ given = "Tal", family = "Orrin" })
    self:pass(330)
    self:check(#said("savedBefore") == 0, "someone else isn't thanked for it")
end

function ReunionTest:onInit()
    self.passed, self.failed, self.time = 0, 0, 1000
    self.rng = RNG.Create(5)
    MarketplaceSystem.now = function() return self.time end
    local flown = Entity.Create("Ship", NameComponent("Ship"), PhysicsComponents.Transform(),
        PhysicsComponents.RigidBody())
    flown:add(ConstructComponents.ShipData())
    PlayerManager:begin(flown, { name = "Orsa Venn" })
    Comms.clear()
    self:checkPlayer(flown)
    self:checkCaptains()
    self:checkNewLife(flown)
    MarketplaceSystem.now = nil
    Log.Info("ReunionTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("ReunionTest failed") end
    self:quit(0)
end

return ReunionTest

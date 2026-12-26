--[[
ShipBriefTest: checks what the target panel tells of a ship (ShipBrief): who
flies it and what it does. A bare world of crewed ships and stations, without a
game.

- A hauler: its cargo and where it goes, first to fetch it, then to bring it; a
  miner: what it mines, then where it brings it; a salvager: its wreck.
- A captain without a job looks for work; an owner's order goes before the job.
- A patrol: the station it guards, and whom it engages; an escort: its ward; a
  pirate: its prey ("you" for the ship the player flies), and that it runs.
- The ship that leads a battle group: the group's ships; and a group at its base
  lies at anchor there.
- A thing that is no ship, a ship without a crew, and a goal that is gone.
- The feed looks a target up while the sensor identifies it, and keeps what it
  last told once it doesn't (HudFeeds:briefTarget).

Logs "ShipBriefTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local NameComponent = require('Modules.Core.Components.NameComponent')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local Factions = require('Modules.Factions.Components')
local HomeFleetSystem = require('Modules.Factions.Systems.HomeFleetSystem')
local People = require('Modules.People.Components')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local ShipBrief = require('Modules.Player.Managers.ShipBrief')
local HudFeeds = require('Modules.UI.HudFeeds')
local Items = require('Shared.Registries.Items')

---@class ShipBriefTest: Application
local ShipBriefTest = Subclass("ShipBriefTest", Application)

function ShipBriefTest:check(got, expected, what)
    if got == expected then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ShipBriefTest: FAILED: %s: '%s', expected '%s'", what, tostring(got), tostring(expected))
    end
end

---A thing with a name.
local function named(name)
    local entity = Entity.Create(name)
    if not entity:get(NameComponent) then entity:add(NameComponent(name)) end
    entity:get(NameComponent):setName(name)
    return entity
end

---A ship with a captain, who has an agent's decision-making.
---@return Entity ship, EconomyAgentComponent agent
function ShipBriefTest:crewed(name)
    local ship = named(name)
    ship:add(ConstructComponents.ShipData())
    local captain = PeopleManager:man(ship, { roles = { "Captain" }, rng = self.rng })
    local agent = Economy.EconomyAgent("Hauler")
    captain:add(agent)
    return ship, agent
end

function ShipBriefTest:work(ship)
    local brief = ShipBrief.of(ship, self.player)
    return brief and brief.work
end

function ShipBriefTest:checkWork()
    local ore = Items.RawMaterials.IronOre
    local mine, foundry, rock = named("Aurora Mine"), named("Foundry 1"), named("Rock")
    local ship, agent = self:crewed("Hauler 1")
    local person = PeopleManager:commanderOf(ship):get(People.Person)
    self:check(ShipBrief.of(ship).captain, person:getFullName(), "its captain's name")
    self:check(self:work(ship), "Looking for work", "a captain without a job")
    agent.job = { kind = "trade", stage = "buy", itemId = ore.id, source = mine.id, destination = foundry.id }
    self:check(self:work(ship), "Iron Ore from Aurora Mine", "a hauler that fetches its cargo")
    agent.job.stage = "sell"
    self:check(self:work(ship), "Iron Ore to Foundry 1", "a hauler that brings it")
    agent.command, agent.activity = "hold", "holding position"
    self:check(self:work(ship), "Holding position", "an owner's order before the job")
    agent.command = nil
    agent.job = { kind = "mining", stage = "mine", itemId = ore.id, source = rock.id, destination = foundry.id }
    self:check(self:work(ship), "Mining Iron Ore", "a miner")
    agent.job.stage = "sell"
    self:check(self:work(ship), "Iron Ore to Foundry 1", "a miner that brings its ore")
    Registry:destroyEntity(foundry)
    self:check(self:work(ship), "Iron Ore", "a station that is gone")
    agent.job = { kind = "salvage", stage = "salvage", source = rock.id }
    self:check(self:work(ship), "Salvaging Rock", "a salvager")
end

function ShipBriefTest:checkFights()
    local Task = Enums.CombatTask
    local station, prey = named("Highport"), named("Hauler 2")
    local ship = self:crewed("Fighter 1")
    local fight = Factions.CombatAgent(Task.Patrol, {}, station.id)
    ship:add(fight)
    self:check(self:work(ship), "Patrolling at Highport", "a patrol")
    fight.target = prey.id
    self:check(self:work(ship), "Engaging Hauler 2", "a patrol with a target")
    fight.task, fight.target, fight.ward = Task.Escort, nil, prey.id
    self:check(self:work(ship), "Escorting Hauler 2", "an escort")
    fight.task, fight.ward, fight.postId = Task.Raid, nil, nil
    self:check(self:work(ship), "Looking for prey", "a pirate without prey")
    fight.target = prey.id
    self:check(self:work(ship), "Hunting Hauler 2", "a pirate with prey")
    fight.target = self.player.id
    self:check(self:work(ship), "Hunting you", "a pirate that hunts the player")
    fight.target, fight.activity = nil, "fleeing security"
    self:check(self:work(ship), "Fleeing security", "a pirate on the run")
end

---What the leading ship of a battle group tells, in place of the system that keeps the groups.
function ShipBriefTest:checkGroup()
    local yard = named("Shipyard 1")
    local lead, second = self:crewed("Battleship 1"), self:crewed("Frigate 1")
    local work, stubbed, entry = "anchor", {}, {}
    local function stub(name, fn)
        stubbed[name] = rawget(HomeFleetSystem, name) or false
        HomeFleetSystem[name] = fn
    end
    local words = "Line group: 1 Battleship, 1 Frigate"
    stub("briefOf", function(_, ship) return ship == lead and words or nil, entry, work end)
    stub("baseOf", function() return yard end)
    self:check(ShipBrief.of(lead).group, words, "the ship that leads a group: its ships")
    self:check(ShipBrief.of(second).group, nil, "another of them: none")
    self:check(self:work(second), "At anchor at Shipyard 1", "a group at its base")
    work = "patrol"
    local fight = Factions.CombatAgent(Enums.CombatTask.Patrol, {}, yard.id)
    lead:add(fight)
    self:check(self:work(lead), "Patrolling at Shipyard 1", "a group on patrol")
    work, fight.target = "anchor", second.id
    self:check(self:work(lead), "Engaging Frigate 1", "a fight before the anchor")
    for name, fn in pairs(stubbed) do HomeFleetSystem[name] = fn or nil end
end

function ShipBriefTest:checkNoCrew()
    self:check(ShipBrief.of(named("Highport 2")), nil, "no ship, no brief")
    local hulk = named("Hulk")
    hulk:add(ConstructComponents.ShipData())
    local brief = ShipBrief.of(hulk)
    self:check(brief.captain, nil, "a ship without a crew has no captain")
    self:check(brief.work, nil, "and does nothing")
end

function ShipBriefTest:checkFeed()
    local ship, agent = self:crewed("Hauler 3")
    local contact = { object = { entity = ship }, reading = { tier = 2 }, stale = false }
    local target = { contact = contact, read = 0 }
    local function told(time)
        HudFeeds.time = time
        HudFeeds:briefTarget(target, self.player)
        return target.brief and target.brief.work
    end
    self:check(told(0), nil, "a classed target tells nothing")
    contact.reading.tier = 3
    self:check(told(1), "Looking for work", "an identified one does")
    agent.activity = "undocking"
    self:check(told(3), "Undocking", "and what it does next")
    contact.reading.tier, contact.stale, agent.activity = 1, true, "idle"
    self:check(told(6), "Undocking", "no longer identified: as last seen")
    HudFeeds:clear()
    self:check(told(7), nil, "another ship's sensor starts anew")
end

function ShipBriefTest:onInit()
    self.passed, self.failed = 0, 0
    Registry:clear()
    self.rng = RNG.Create(7)
    self.player = named("Player's ship")
    self:checkWork()
    self:checkFights()
    self:checkGroup()
    self:checkNoCrew()
    self:checkFeed()
    Log.Info("ShipBriefTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("ShipBriefTest failed") end
    self:quit()
end

return ShipBriefTest

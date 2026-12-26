-- The history's leaders and officers as people in the live game (`OfficerSystem`): who is at home, who leads a
-- fleet, what they learn, relief, and what a death does here and in the history. Without a scene: stations and
-- ships are bare entities.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Factions/OfficersTest
--
-- Design: doc/script/careers.md ("In the live game")

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
local OfficerSystem = require("Modules.Factions.Systems.OfficerSystem")
local Genesis = require("Modules.History.Managers.Genesis")
local NameComponent = require("Modules.Core.Components.NameComponent")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local CrewSystem = require("Modules.People.Systems.CrewSystem")
local ShipBrief = require("Modules.Player.Managers.ShipBrief")
local LiveHistorySystem = require("Modules.Strategy.Systems.LiveHistorySystem")
local History = require("Shared.History")
local WorldEvents = require("Shared.Helpers.WorldEvents")

---@class OfficersTest: Application
local OfficersTest = Subclass("OfficersTest", Application)

---@param ok any
---@param what string
---@return boolean
function OfficersTest:check(ok, what)
    if ok then self.passed = self.passed + 1 else self.failed = self.failed + 1 end
    if ok then Log.Info("OfficersTest: ok - %s", what) else Log.Warn("OfficersTest: FAILED - %s", what) end
    return ok and true or false
end

---@param person Entity|nil
---@return string
local function nameOf(person)
    return Registry:alive(person) and person:get(People.Person):getFullName() or "nobody"
end

---@param figure CivFigure
---@return string
local function figureName(figure) return figure.given .. " " .. figure.family end

---@param name string
---@param owner Entity
---@return Entity
local function owned(name, owner)
    local entity = Entity.Create(name, NameComponent(name))
    entity:add(Economy.Ownership(owner.id))
    return entity
end

---@param crew string[]
---@return Entity
function OfficersTest:ship(name, crew)
    local ship = owned(name, self.leader)
    ship:add(ConstructComponents.ShipData())
    PeopleManager:man(ship, { roles = crew, rng = self.rng, faction = self.faction, employer = self.leader })
    return ship
end

---A history, and a system of it where the leader of a faction has their seat, live with bare stations.
---@return boolean
function OfficersTest:setUp()
    local model = History.runOnGalaxy(nil, 3, 200, { systems = 80, annals = false })
    local civ, enemy
    for _, faction in ipairs(model.factions) do
        if not civ and faction.alive and faction.seat and model.figures[faction.ruler] then
            civ = faction
        elseif faction.alive then
            enemy = enemy or faction
        end
    end
    if not self:check(civ and enemy, "a faction with a seat, and another") then return false end
    self.model, self.civ, self.enemy = model, civ, enemy
    self.strategy = model:process("strategy")
    self.rng = RNG.Create(7)
    self.faction = FactionManager:create({ name = "Home Fleet", type = Enums.FactionType.Kingdom, seed = 1 })
    self.leader = FactionManager:createMember(self.faction, "Home Command", 1000)
    self.stations = { owned("Port 1", self.leader), owned("Port 2", self.leader) }
    self.entry = { entity = self.faction, leader = self.leader, stations = self.stations, history = civ.id }
    Genesis.last = { model = model }
    LiveHistorySystem.system = civ.seat
    LiveHistorySystem.factionOf = { [self.faction.id] = civ.id }
    LiveHistorySystem.liveOf = { [civ.id] = self.entry }
    self.strategy.live = civ.seat
    model.systems[civ.seat].holdings[1].stations = math.max(1, model.systems[civ.seat].holdings[1].stations)
    -- The history sent an officer to hold the system.
    civ.plan = civ.plan or { goals = {}, thinkAt = model.year + 1, wars = civ.wars }
    self.officer = model:newFigure(civ, "admiral")
    self.officer.experience = { war = 12 }
    civ.officers = { self.officer.id }
    civ.plan.goals = { { kind = "hold", system = civ.seat, since = model.year, fleet = civ.fleet, worth = 1,
        officer = self.officer.id } }
    OfficerSystem:clear()
    OfficerSystem:onLinked()
    return true
end

function OfficersTest:atHome()
    OfficerSystem:tick()
    local ruler = self.model.figures[self.civ.ruler]
    self.ruler = OfficerSystem.homes.Leader[self.civ.id]
    self.governor = OfficerSystem:governorOf(self.leader)
    self:check(nameOf(self.ruler) == figureName(ruler), "the history's leader is here: " .. nameOf(self.ruler))
    self:check(self.governor ~= nil and self.governor.id ~= self.ruler.id, "and a governor: " .. nameOf(self.governor))
    local a, b = PeopleManager:postOf(self.ruler), self.governor and PeopleManager:postOf(self.governor)
    self:check(a and b and a.id ~= b.id, "each at a station of their own")
    local brief = ShipBrief.of(a)
    self:check(brief and brief.rank == "Leader" and brief.captain == nameOf(self.ruler),
        "the station's target panel says so")
    local before = self.ruler
    OfficerSystem:tick()
    self:check(OfficerSystem.homes.Leader[self.civ.id].id == before.id, "and they stay")
    local factor = OfficerSystem:guardFactor(self.leader)
    self:check(factor >= 0.7 and factor <= 1.3, string.format("their guards are the governor's word (%.2f)", factor))
    self:check(PeopleManager:pickFor(self.leader, "Captain") == nil, "neither is hired for a ship")
end

---In peace nobody is sent; a home fleet here has an officer of the realm's own.
function OfficersTest:homeFleet()
    local goals, holding = self.civ.plan.goals, self.model:holding(self.model.systems[self.civ.seat], self.civ.id)
    local home = holding.home
    self.civ.plan.goals, holding.home = {}, nil
    self:check(OfficerSystem:awaited(self.leader) == nil, "in peace the history sends no officer")
    holding.home = home or { groups = { "Line" }, ships = {}, work = 0 }
    self:check(OfficerSystem:awaited(self.leader) == self.officer, "but one of the realm's leads its home fleet")
    self.civ.plan.goals, holding.home, holding.admiral = goals, home, nil
end

function OfficersTest:command()
    self.ships = { self:ship("Fighter 1", { "Captain" }), self:ship("Frigate 1", { "Captain", "Mate", "Hand" }),
        self:ship("Fighter 2", { "Captain" }) }
    local command = AdmiralSystem:begin(self.leader, Factions.Admiral(self.leader.id))
    for i, ship in ipairs(self.ships) do
        command.admiral.ships[ship.id], command.order[i] = i == 2 and 4 or 1, ship.id
    end
    AdmiralSystem:keepLed(command)
    self:check(nameOf(command.person) == figureName(self.officer), "the officer the history sent leads the fleet")
    self:check(PeopleManager:postOf(command.person).id == self.ships[2].id, "from its largest ship")
    command.admiral.plan = "hold"

    -- They fight: the captain learns the most, the crew too, and the history hears of it.
    local victim = owned("Raider", self.leader)
    WorldEvents:report("ShipLost", { ship = victim, record = { killer = self.ships[2], kind = "Fighter" } })
    local crew = PeopleManager:membersOf(self.ships[2])
    local mate = crew[2].person:get(People.Career):getExperience("war")
    self:check(mate > 0 and mate < 1, string.format("the mate learns from a victory (%.2f)", mate))
    OfficerSystem:tick()
    self:check(math.abs(self.officer.experience.war - 13) < 1e-6,
        string.format("the history knows what they learned (%.1f)", self.officer.experience.war))

    -- Relieved in the history, they lose the fleet here; a fighter pilot rises.
    PeopleManager:commanderOf(self.ships[3]):get(People.Career):addExperience("war", 5)
    self.officer.relieved = self.model.year
    local old = command.person
    OfficerSystem:tick()
    OfficerSystem:tick()
    local pilot = command.person
    self:check(PeopleManager:postOf(pilot).id == self.ships[3].id, "a fighter pilot takes the fleet over")
    self:check(PeopleManager:commanderOf(self.ships[2]).id == old.id and not old:get(Factions.Admiral),
        "the one relieved stays the captain of their ship")
    local figureId = pilot:get(People.Career).figureId
    local figure = figureId and self.model.figures[figureId]
    self:check(figure and figureName(figure) == nameOf(pilot), "the pilot is in the history books")
    self:check(self.civ.plan.goals[1].officer == figureId, "and in charge of its goal here")
    self.pilot, self.command = figure, command
end

function OfficersTest:deaths()
    local config = Config.game.people
    local chance = config.deathChance
    config.deathChance = 1
    local pilot = self.command.person
    WorldEvents:report("ShipLost", { ship = self.ships[3],
        record = { kind = "Fighter", killerFaction = self.faction } })
    self:check(Registry:alive(pilot) ~= nil, "until the ship is gone its jobs are still theirs")
    Registry:destroyEntity(self.ships[3])
    CrewSystem:update()
    self:check(not Registry:alive(pilot), "then its captain is dead")
    OfficerSystem:tick()
    self:check(self.pilot.died ~= nil, "in the history too")

    local ruler, home = self.model.figures[self.civ.ruler], PeopleManager:postOf(self.ruler)
    for i = #self.stations, 1, -1 do
        if self.stations[i].id == home.id then table.remove(self.stations, i) end
    end
    WorldEvents:report("StationLost", { station = home, faction = self.faction })
    self:check(not Registry:alive(self.ruler), "a leader dies like anyone, with their station")
    OfficerSystem:tick()
    self:check(ruler.died ~= nil and self.civ.ruler ~= ruler.id, "and the history has another")
    self:check(not Registry:alive(OfficerSystem.homes.Leader[self.civ.id]), "who takes a while to come")

    -- The survivors of a ship are hired again, the best of them first.
    config.deathChance = 0
    local mate = PeopleManager:membersOf(self.ships[2])[2].person
    WorldEvents:report("ShipLost", { ship = self.ships[2], record = { kind = "Frigate" } })
    Registry:destroyEntity(self.ships[2])
    CrewSystem:update()
    self:check(Registry:alive(mate) ~= nil and not PeopleManager:postOf(mate), "survivors are free for a new post")
    local first = PeopleManager:pickFor(self.leader, "Captain")
    self:check(nameOf(first) == figureName(self.officer),
        "the one with the best record is picked first: " .. nameOf(first))
    config.deathChance = chance
end

---One who worked for themselves leaves what they own to an heir.
function OfficersTest:heirs()
    local ship = Entity.Create("Trader", NameComponent("Trader"))
    local owner = PeopleManager:manIndependent(ship, { roles = { "Captain" }, rng = self.rng, credits = 500 })
    local name, family = nameOf(owner), owner:get(People.Person).familyName
    PeopleManager:die(owner, self.rng, nil)
    self:check(Registry:alive(owner) and nameOf(owner) ~= name and owner:get(People.Person).familyName == family,
        string.format("%s's heir is %s", name, nameOf(owner)))
    self:check(owner:get(Economy.PlayerBankAccount):getAccountBalance() == 500, "who has their credits")
end

function OfficersTest:onInit()
    Application.onInit(self)
    self.passed, self.failed = 0, 0
    if self:setUp() then
        self:atHome()
        self:homeFleet()
        self:command()
        self:deaths()
        self:heirs()
    end
    Log.Info("OfficersTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return OfficersTest

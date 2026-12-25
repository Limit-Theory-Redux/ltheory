local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local SimRandom = require("Shared.Helpers.SimRandom")
local WorldEvents = require("Shared.Helpers.WorldEvents")

---Keeps posts and their people in step as things happen: of the people of a post that is destroyed, a ship or a
---station, each may die (`Config.game.people.deathChance`, the same for everyone); the others lose it
---(`ShipLost`, toward their employer) and are free for a new post; a
---post whose commander is gone gets the highest rank aboard as commander; everyone on a post that is
---hit learns who attacked them (`Attacked`, toward the attacker's faction, else the attacker; once in
---`attackMemoryS` for the same attacker). Every `livingS` an employed crew member with savings past
---`livingReserve` spends `livingShare` of the excess at a settlement of the system (a station whose
---production earns income: a colony, an outpost): their living, so wages go round the economy again
---instead of piling up in their wallets. Runs every `intervalS` at PreSim.
---@class CrewSystem
local CrewSystem = Class("CrewSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function CrewSystem:registerVars()
    self.profiler = QuickProfiler("CrewSystem", false, false)
    self.intervalS = 0.5
    self.untilNext = 0
    -- A crew remembers being attacked by the same enemy once in this many seconds (a beam or a
    -- burst hits many times a second; one attack is one event).
    self.attackMemoryS = 10
    ---@type table<string, number> "post:attacker" -> when it was last told
    self.lastAttacked = {}
    ---@type table<integer, integer> Post id -> the ship that hit it last
    self.lastAttacker = {}
    self.clock = 0
    self.rng = SimRandom.get("CrewSystem")
    ---@type table<integer, { by: Entity|nil }> Who dies with the ship they are on, by person id
    self.doomed = {}
    -- Living costs: how often, above what savings, and what share of the excess.
    self.livingS, self.livingReserve, self.livingShare = 60, 1500, 0.1
    self.untilLiving = self.livingS
end

function CrewSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("StationLost", function(e) self:onStationLost(e) end)
end

---Who of a post's people dies with it.
---@param post Entity
---@return Entity[] dead, Entity[] alive
function CrewSystem:casualties(post)
    local dead, alive = {}, {}
    for _, entry in ipairs(PeopleManager:membersOf(post)) do
        local list = self.rng:getUniform() < Config.game.people.deathChance and dead or alive
        list[#list + 1] = entry.person
    end
    return dead, alive
end

---Its dead go once it is gone (`update`): until then their jobs are ended through them.
---@param e { ship: Entity, record: table }
function CrewSystem:onShipLost(e)
    for _, person in ipairs((self:casualties(e.ship))) do
        self.doomed[person.id] = { by = e.record and e.record.killerFaction }
    end
end

---A station's hull stays: its people leave it now.
---@param e { station: Entity }
function CrewSystem:onStationLost(e)
    local attacker = Registry:alive(self.lastAttacker[e.station.id])
    local by = attacker and FactionManager:factionOf(attacker)
    self.lastAttacker[e.station.id] = nil
    local dead, alive = self:casualties(e.station)
    for _, person in ipairs(dead) do PeopleManager:die(person, self.rng, by) end
    for _, person in ipairs(alive) do
        local employer = PeopleManager:employerOf(person)
        PeopleManager:experience(person, "ShipLost", employer and employer.id or nil)
        PeopleManager:unassign(person)
    end
end

---@param e EventData
function CrewSystem:onPreSim(e)
    self.clock = self.clock + e:deltaTime()
    self.untilLiving = self.untilLiving - e:deltaTime()
    if self.untilLiving <= 0 then
        self.untilLiving = self.livingS
        self:payLiving()
    end
    self.untilNext = self.untilNext - e:deltaTime()
    if self.untilNext > 0 then return end
    self.untilNext = self.intervalS
    self:update()
end

function CrewSystem:update()
    self.profiler:start()
    local adrift = {}
    for person, assignment in Registry:view(People.Assignment) do
        if not Registry:hasEntity(Entity(assignment:getPost())) then adrift[#adrift + 1] = person end
    end
    for _, person in ipairs(adrift) do
        local doom = self.doomed[person.id]
        self.doomed[person.id] = nil
        if doom then
            PeopleManager:die(person, self.rng, doom.by and Registry:alive(doom.by) or nil)
        else
            local employer = PeopleManager:employerOf(person)
            PeopleManager:experience(person, "ShipLost", employer and employer.id or nil)
            PeopleManager:unassign(person)
        end
    end

    local leaderless = {}
    for post, crew in Registry:view(People.Crew) do
        local commander = crew:getCommander()
        if not commander or not Registry:hasEntity(Entity(commander)) then leaderless[#leaderless + 1] = post end
    end
    for _, post in ipairs(leaderless) do
        local first = PeopleManager:membersOf(post)[1]
        if first then PeopleManager:setCommander(post, first.person) end
    end
    self.profiler:stop()
end

---Living costs: employed crew members spend part of their savings at the system's settlements.
function CrewSystem:payLiving()
    if not Config.game.people.wages then return end
    local settlements = {}
    for station, production in Registry:iterEntities(Economy.Production) do
        for _, line in ipairs(production:getLines()) do
            if (line.recipe.income or 0) > 0 then settlements[#settlements + 1] = station break end
        end
    end
    if #settlements == 0 then return end
    for person, wallet in Registry:iterEntities(Economy.PlayerBankAccount) do
        if person:get(People.Person) and PeopleManager:employerOf(person) then
            local excess = AccountManager:balanceOf(person) - self.livingReserve
            local spend = math.floor(excess * self.livingShare)
            if spend > 0 then
                local settlement = settlements[person.id % #settlements + 1]
                AccountManager:transfer(wallet, AccountManager:accountOf(settlement), spend, "living")
            end
        end
    end
end

---@param victim Entity
---@param attacker Entity|nil
function CrewSystem:onHit(victim, attacker)
    local post = DamageEvents:rootOf(victim)
    if not post or not post:get(People.Crew) or not attacker then return end
    self.lastAttacker[post.id] = attacker.id
    local faction = FactionManager:factionOf(attacker)
    local subject = (faction or attacker).id
    local key = post.id .. ":" .. subject
    if self.clock < (self.lastAttacked[key] or -math.huge) + self.attackMemoryS then return end
    self.lastAttacked[key] = self.clock
    PeopleManager:experienceAll(post, "Attacked", subject)
end

---A post is destroyed: the crew of the ship that hit it last have a victory (toward its faction).
---@param post Entity
function CrewSystem:creditKill(post)
    local attackerId = self.lastAttacker[post.id]
    self.lastAttacker[post.id] = nil
    local attacker = attackerId and Entity(attackerId)
    if not attacker or not Registry:hasEntity(attacker) or not attacker:get(People.Crew) then return end
    local faction = FactionManager:factionOf(post)
    PeopleManager:experienceAll(attacker, "Victory", (faction or post).id)
end

return CrewSystem()

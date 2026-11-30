local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

---Keeps posts and their people in step as things happen: the people of a post that is gone (a ship
---destroyed) survive it, lose it (`ShipLost`, toward their employer) and are free for a new post; a
---post whose commander is gone gets the highest rank aboard as commander; everyone on a post that is
---hit learns who attacked them (`Attacked`, toward the attacker's faction, else the attacker; once in
---`attackMemoryS` for the same attacker). Runs
---every `intervalS` at PreSim.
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
end

function CrewSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end

---@param e EventData
function CrewSystem:onPreSim(e)
    self.clock = self.clock + e:deltaTime()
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
        local employer = PeopleManager:employerOf(person)
        PeopleManager:experience(person, "ShipLost", employer and employer.id or nil)
        PeopleManager:unassign(person)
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

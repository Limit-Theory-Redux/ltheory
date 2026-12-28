local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")
local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local Character = require("Shared.History.Character")
local SimClock = require("Shared.Helpers.SimClock")
local SimRandom = require("Shared.Helpers.SimRandom")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/careers.md ("In the live game")

---The leaders and officers of the history (`CivFigure`) as people in the system the player is in, and back: one
---person, kept in both.
---
--- - **At home.** Each faction with a station here has a governor there; the leader of one that has its seat here
---   lives here too. They live at a station, and move to another when it is lost.
--- - **In command.** A war fleet that comes in is led by the officer the history gave the system to. Whoever takes
---   the fleet over here (`AdmiralSystem`), a fighter's captain even, becomes an officer of the history, in charge
---   of its goal here. One whose goals failed too often is relieved, and leads no more than their ship.
--- - **What they learn** and the trust in them are the same in both.
--- - **Death.** Who dies here (`PersonDied`) is dead in the history, where another follows.
---
---The history is only changed between its steps. Cost: every `tickS`, a pass over the factions here.
---@class OfficerSystem
---@overload fun(self: OfficerSystem): OfficerSystem class internal
---@overload fun(): OfficerSystem class external
local OfficerSystem = Class("OfficerSystem", function(self)
    self.config = Config.game.officers
    self.rng = SimRandom.get("OfficerSystem")
    self.profiler = QuickProfiler("OfficerSystem", false, false)
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    WorldEvents:subscribe("PersonDied", function(e) self:onDied(e) end)
    WorldEvents:subscribe("ProjectEnded", function(e) self:onProjectEnded(e) end)
end)

---@alias Office "Leader"|"Governor" A post at home

---Forgets everyone, for a new world. The deaths the history was not told of yet are kept through a jump.
---@param jump boolean|nil
function OfficerSystem:clear(jump)
    ---@type table<integer, Entity> History figure id -> the person they are here
    self.people = {}
    ---@type table<Office, table<integer, Entity>> Who holds an office, by history faction id
    self.homes = { Leader = {}, Governor = {} }
    ---@type table<string, number> "<office>:<faction>" -> when its next holder comes
    self.nextAt = {}
    ---@type { figureId: integer, place: integer|nil, by: integer|nil }[]
    self.deaths = jump and self.deaths or {}
    self.untilTick = 0
    self.arrived = false
end

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end

---Makes a person the figure of the history: their name, character, experience and standing.
---@param person Entity
---@param figure CivFigure
function OfficerSystem:cast(person, figure)
    local persona, career = person:get(People.Person), person:get(People.Career)
    persona.givenName, persona.familyName = figure.given, figure.family
    person:get(NameComponent):setName(persona:getFullName())
    for trait, value in pairs(Character.values(figure.traits)) do persona:setTrait(trait, value) end
    figure.experience = figure.experience or {}
    for field, amount in pairs(figure.experience) do career.experience[field] = amount end
    self:link(person, figure)
end

---@param person Entity
---@param figure CivFigure
function OfficerSystem:link(person, figure)
    local career = person:get(People.Career)
    career.figureId, career.trust, career.told = figure.id, figure.trust, career:getExperience("war")
    self.people[figure.id] = person
end

---Writes a person of the live game into the history, as an officer of their faction. Of the player it knows no
---character, and that nothing happens to them but in the live game.
---@param model CivModel
---@param faction CivFaction
---@param person Entity
---@return CivFigure
function OfficerSystem:enter(model, faction, person)
    local persona, career = person:get(People.Person), person:get(People.Career)
    local figure = model:newFigure(faction, "admiral")
    if persona then
        figure.given, figure.family = persona.givenName, persona.familyName
    else
        figure.given, figure.family = require("Modules.Factions.Managers.Commissions").nameOf(person), ""
    end
    figure.traits = persona and Character.words(persona.traits) or {}
    figure.experience, figure.trust = { war = career:getExperience("war") }, career.trust
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    if player and player.id == person.id then figure.player, figure.diesAt = true, nil end
    self:link(person, figure)
    return figure
end

---The officer the history has in charge of a faction's fleet here (of its goal, else of its home fleet), when they
---are not among the people here.
---@param leader Entity The faction's
---@return CivFigure|nil
function OfficerSystem:awaited(leader)
    local live = liveHistory()
    local model = live:model()
    local id = model and live.system and live:historyFaction(leader)
    local strategy = id and id > 0 and model:process("strategy")
    local goal = strategy and strategy.goalIn(model.factions[id], live.system)
    local figure = goal and goal.officer and model.figures[goal.officer]
        or strategy and strategy:homeOfficer(model, model.factions[id], live.system)
    if not figure or not model:living(figure) or Registry:alive(self.people[figure.id]) then return nil end
    return figure
end

---The character of a faction's leader, wherever they are; nil for a faction the history doesn't know.
---@param leader Entity The faction's
---@return table<string, number>|nil
function OfficerSystem:characterOf(leader)
    local live = liveHistory()
    local model = live:model()
    local id = model and live:historyFaction(leader) or 0
    local ruler = id > 0 and model.figures[model.factions[id].ruler]
    return ruler and Character.values(ruler.traits) or nil
end

---Who governs a faction's stations here, or nil.
---@param leader Entity The faction's
---@return Entity|nil
function OfficerSystem:governorOf(leader)
    return Registry:alive(self.homes.Governor[liveHistory():historyFaction(leader)])
end

---How much more than most a faction here spends on its guards: a careful governor more, a bold one less.
---@param leader Entity The faction's
---@return number factor
function OfficerSystem:guardFactor(leader)
    local governor = self:governorOf(leader)
    local persona = governor and governor:get(People.Person)
    return persona and 1 - self.config.guardShift * Character.boldness(persona.traits) or 1
end

-- What happens to them -----------------------------------------------------------------------------

---@param e { person: Entity, figureId: integer|nil, by: Entity|nil }
function OfficerSystem:onDied(e)
    if not e.figureId then return end
    local live = liveHistory()
    self.people[e.figureId] = nil
    self.deaths[#self.deaths + 1] = { figureId = e.figureId, place = live.system,
        by = e.by and live.factionOf[e.by.id] or nil }
end

---A governor learns from what is built and kept under them.
---@param e { project: Entity, status: string }
function OfficerSystem:onProjectEnded(e)
    if e.status ~= "done" then return end
    local data = require("Modules.Projects.Managers.ProjectManager"):dataOf(e.project)
    local leader = data and not data.parentId and Registry:alive(data.ownerId)
    local governor = leader and self:governorOf(leader)
    if governor then governor:get(People.Career):addExperience("industry", 1) end
end

---Tells the history who died here since.
---@param model CivModel
function OfficerSystem:tellDeaths(model)
    local strategy = model:process("strategy")
    for _, death in ipairs(self.deaths) do
        local figure = model.figures[death.figureId]
        local faction = figure and model.factions[figure.faction]
        if faction and not figure.died then
            if faction.ruler == figure.id then
                strategy:leaderKilled(model, faction, death.place, death.by)
            else
                strategy:fallen(model, faction, figure, death.place, death.by)
            end
        end
    end
    self.deaths = {}
end

-- At home ------------------------------------------------------------------------------------------

---A station of the faction to live at: one nobody lives at yet, if there is one.
---@param entry SpawnedFaction
---@return Entity|nil
local function homeIn(entry)
    local any
    for _, station in ipairs(entry.stations) do
        if Registry:hasEntity(station) then
            if not PeopleManager:commanderOf(station) then return station end
            any = any or station
        end
    end
    return any
end

---Someone who left the system or whose time was up: gone from here, without a death to tell of.
---@param person Entity
local function gone(person)
    PeopleManager:unassign(person)
    Registry:destroyEntity(person)
end

---Sees to it that the holder of an office lives here.
---@param office Office
---@param id integer The history's faction id
---@param entry SpawnedFaction
---@param figure CivFigure|nil Who holds it; nil for nobody
---@param now number
function OfficerSystem:keep(office, id, entry, figure, now)
    local homes, key = self.homes[office], office .. ":" .. id
    local person = Registry:alive(homes[id])
    local home = figure and homeIn(entry)
    if person and (not home or person:get(People.Career).figureId ~= figure.id) then
        gone(person)
        homes[id], person = nil, nil
    end
    if not home or (person and PeopleManager:postOf(person)) then
        self.nextAt[key] = nil
        return
    end
    -- The first are here when the player comes; a later one, or one who lost their home, takes a while.
    if self.arrived then
        self.nextAt[key] = self.nextAt[key] or now + self.config.movesInS
        if now < self.nextAt[key] then return end
        self.nextAt[key] = nil
    end
    if not person then
        person = PeopleManager:create({ rng = self.rng, faction = entry.entity, employer = entry.leader })
        person:get(People.Career).office = office
        self:cast(person, figure)
        spawner():keepPerson(person)
        homes[id] = person
    end
    PeopleManager:assign(person, home, office)
    Log.Info("[Officers] %s, %s of %s, lives at %s", person:get(People.Person):getFullName(), office:lower(),
        tostring(entry.entity), tostring(home))
end

-- In command ---------------------------------------------------------------------------------------

---Sees that who leads a faction's fleet here is the officer the history has for it.
---@param model CivModel
---@param strategy CivStrategyProcess
---@param faction CivFaction
---@param entry SpawnedFaction
function OfficerSystem:seeCommand(model, strategy, faction, entry)
    local person = AdmiralSystem:admiralOf(entry)
    person = person and Registry:alive(person)
    if not person then return end
    local career = person:get(People.Career)
    local figure = career.figureId and model.figures[career.figureId]
    if figure and figure.relieved and AdmiralSystem:relieve(entry) then return end
    if not figure or figure.died or figure.faction ~= faction.id then figure = self:enter(model, faction, person) end
    strategy:enlist(model, faction, figure, liveHistory().system)
end

---What people learned here goes into the history, and what the history has of them comes back.
---@param model CivModel
function OfficerSystem:exchange(model)
    for id, person in pairs(self.people) do
        local figure, career = model.figures[id], Registry:alive(person) and person:get(People.Career)
        if not career or not figure then
            self.people[id] = nil
        else
            figure.experience = figure.experience or {}
            local learned = math.max(0, career:getExperience("war") - (career.told or 0))
            figure.experience.war = (figure.experience.war or 0) + learned
            career.experience.war, career.told = figure.experience.war, figure.experience.war
            figure.experience.industry = math.max(figure.experience.industry or 0, career:getExperience("industry"))
            -- What the player's orders came to is judged as they end (`Commissions`).
            if figure.player then figure.trust = career.trust else career.trust = figure.trust end
        end
    end
end

---An officer leads the faction's ships no more: the history gives their posts to others, and they are nobody it
---knows from now on.
---@param person Entity
function OfficerSystem:letGo(person)
    local career, model = person:get(People.Career), liveHistory():model()
    local figure = model and career and career.figureId and model.figures[career.figureId]
    if not career or not career.figureId then return end
    self.people[career.figureId] = nil
    career.figureId, career.told = nil, nil
    local strategy, faction = model and model:process("strategy"), figure and model.factions[figure.faction]
    if strategy and faction then strategy:discharge(model, faction, figure) end
end

---Finds the officers of a loaded game.
function OfficerSystem:findLoaded()
    for person, career in Registry:view(People.Career) do
        if career.figureId then self.people[career.figureId] = person end
        local employer = career.office and Registry:alive(career:getEmployer())
        local id = employer and liveHistory():historyFaction(employer) or 0
        if id > 0 then self.homes[career.office][id] = person end
    end
end

---The system the player came to is linked to the history: its officers are there from the first tick, those of a
---loaded game as they were.
function OfficerSystem:onLinked()
    self.arrived, self.untilTick = false, 0
end

---The player leaves: what is known here goes into the history before its people go.
function OfficerSystem:onLeaving()
    local live = liveHistory()
    local model = live:model()
    if not model or live:yearUnderWay() then return end
    self:tellDeaths(model)
    self:exchange(model)
end

function OfficerSystem:tick()
    local live = liveHistory()
    local model = live:model()
    -- Between two steps of the history only.
    if not model or not live.system or live:yearUnderWay() then return end
    local strategy = model:process("strategy")
    if not strategy then return end
    if not self.arrived then self:findLoaded() end
    self:tellDeaths(model)
    local now, ids = SimClock:now(), {}
    for id in pairs(live.liveOf) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local faction, entry = model.factions[id], live.liveOf[id]
        if faction and faction.alive and Registry:hasEntity(entry.entity) then
            self:keep("Leader", id, entry, faction.seat == live.system and model.figures[faction.ruler] or nil, now)
            self:keep("Governor", id, entry, strategy:governorOf(model, faction, live.system), now)
            self:seeCommand(model, strategy, faction, entry)
        end
    end
    self:exchange(model)
    self.arrived = true
end

---@param e EventData
function OfficerSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.config.tickS
    self.profiler:start()
    self:tick()
    self.profiler:stop()
end

return OfficerSystem()

local Registry = require("Core.ECS.Registry")
local TraitDefs = require("Shared.Definitions.TraitDefs")
local NameCulture = require("Shared.History.NameCulture")
local NameRandom = require("Shared.Names.NameRandom")
local CrewRoles = require("Shared.Definitions.CrewRoleDefs")
local Lawlessness = require("Shared.Law.Lawlessness")
local LifeEvents = require("Shared.Definitions.LifeEventDefs")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local Factions = require("Modules.Factions.Components")
local People = require("Modules.People.Components")
local NpcEntity = require("Modules.People.Entities.NpcEntity")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Careers = require("Shared.History.Careers")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/people.md

---People (NPCs) and the posts they man. Creates people, assigns them to posts in roles
---(`CrewRoleDefs`), passes command, pays their shares and tells them what happened to them
---(`LifeEventDefs`). A post is any entity people serve on: a ship now, a station later.
---
---The commander of a post carries its decision-making: the component types registered with
---`registerCommandComponent` (an economic AI, say) live on the commander, not on the post, and move
---with command. So the person decides, by what they are and what they lived through, and a new
---commander (promoted, or after a mutiny) decides from then on.
---@class PeopleManager
---@overload fun(self: PeopleManager): PeopleManager class internal
---@overload fun(): PeopleManager class external
local PeopleManager = Class("PeopleManager", function(self) end)

---@type table[] Component types that ride on a post's commander
local commandComponents = {}

---Simulated seconds, for careers and memories.
---@return number
local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---Makes a component type ride on a post's commander (it moves when command passes).
---@param componentType table
function PeopleManager:registerCommandComponent(componentType)
    for _, known in ipairs(commandComponents) do
        if known == componentType then return end
    end
    commandComponents[#commandComponents + 1] = componentType
end

-- The peoples whose names someone of no known people may have, made when first asked for.
local PEOPLES = 16
---@type table<integer, NameCulture>
local peoples = {}

---A name as one of a few peoples would give it, for someone of no people the history knows.
---@param rng RNG
---@return string givenName, string familyName
function PeopleManager:nameFor(rng)
    local i = rng:getInt(1, PEOPLES)
    peoples[i] = peoples[i] or NameCulture(NameRandom.of("people/" .. i))
    return peoples[i]:personName(rng)
end

---The naming rules (`NameCulture`) people of a system are called by: those of the realm that holds it. Nil for a
---system no realm holds, and without a history.
---@param systemId integer|nil
---@return NameCulture|nil
local function cultureOf(systemId)
    local last = require("Modules.History").Genesis.last
    local model = last and last.model
    local system = model and systemId and model.systems[systemId]
    local realm = system and system.owner and model.factions[system.owner]
    return realm and realm.culture or nil
end

---A name as people of a system are called (`cultureOf`), else as anyone's is made (`nameFor`).
---@param systemId integer|nil
---@param rng RNG
---@param family string|nil The family they are of, a new one by default
---@return string givenName, string familyName
function PeopleManager:nameIn(systemId, rng, family)
    local culture = cultureOf(systemId)
    if culture then return culture:personName(rng, family) end
    local given, own = PeopleManager:nameFor(rng)
    return given, family or own
end

---The year someone grown up now was born in (`Config.game.people.grown`); nil without a history to count by.
---@param rng RNG
---@return integer|nil
function PeopleManager:bornFor(rng)
    local last = require("Modules.History").Genesis.last
    local year, grown = last and last.model and last.model.year, Config.game.people.grown
    if not year then return nil end
    return math.floor(year) - rng:getInt(grown.youngest, grown.oldest)
end

---Makes `entity` a person with a working life, who works for themselves.
---@param entity Entity
---@param who { given: string, family: string|nil, born: number|nil, home: integer|nil, traits: table<string, number>|nil }
---@return PersonComponent
function PeopleManager:embody(entity, who)
    for _, component in ipairs({ People.Person, People.Career }) do
        if entity:get(component) then entity:remove(component) end
    end
    local person = entity:add(People.Person(who.given, who.family or "", who.traits))
    person.born, person.home = who.born, who.home
    entity:add(People.Career())
    return person
end

---Makes a person.
---@param spec { rng: RNG, faction: Entity|nil, employer: Entity|nil, credits: number|nil }
---@return Entity person
function PeopleManager:create(spec)
    local given, family = PeopleManager:nameFor(spec.rng)
    local person = NpcEntity(given, family, spec.credits, spec.employer and spec.employer.id or nil)
    if spec.rng then
        local persona = person:get(People.Person)
        for id, value in pairs(TraitDefs.draw(spec.rng)) do persona:setTrait(id, value) end
    end
    if spec.faction then person:add(Factions.FactionMembership(spec.faction.id)) end
    if spec.employer then PeopleManager:experience(person, "Hired", spec.employer.id) end
    return person
end

---Tells a person what happened to them: their morale and their opinion of `subjectId` move by the
---event's definition, and an event that counts is remembered. Nothing while `Config.game.people.morale`
---is off.
---@param person Entity
---@param eventId string A `LifeEventDefs` id
---@param subjectId integer|nil
function PeopleManager:experience(person, eventId, subjectId)
    if not Config.game.people.morale then return end
    local event = LifeEvents[eventId]
    if not event or not Registry:alive(person) then return end
    local persona = person:get(People.Person)
    if persona then persona:setMorale(persona:getMorale() + event.morale) end
    local memory = person:get(People.Memory)
    if not memory then return end
    if subjectId and event.opinion ~= 0 then
        memory:setOpinion(subjectId, memory:getOpinion(subjectId) + event.opinion)
    end
    if event.remember then memory:remember({ event = eventId, subjectId = subjectId, at = now() }) end
end

---Tells everyone on a post what happened to them.
---@param post Entity
---@param eventId string
---@param subjectId integer|nil
function PeopleManager:experienceAll(post, eventId, subjectId)
    for _, entry in ipairs(PeopleManager:membersOf(post)) do
        PeopleManager:experience(entry.person, eventId, subjectId)
    end
end

-- Posts -------------------------------------------------------------------------------------------

---@param post Entity
---@return { person: Entity, role: string }[] members Highest rank first
function PeopleManager:membersOf(post)
    local crew = post and Registry:alive(post) and post:get(People.Crew)
    local list = {}
    if not crew then return list end
    for id, role in pairs(crew:getMembers()) do
        local person = Registry:alive(id)
        if person then list[#list + 1] = { person = person, role = role } end
    end
    table.sort(list, function(a, b)
        local ra = CrewRoles[a.role] and CrewRoles[a.role].rank or 0
        local rb = CrewRoles[b.role] and CrewRoles[b.role].rank or 0
        if ra ~= rb then return ra > rb end
        return a.person.id < b.person.id
    end)
    return list
end

---@param post Entity|nil
---@return Entity|nil commander
function PeopleManager:commanderOf(post)
    local crew = post and Registry:alive(post) and post:get(People.Crew)
    return crew and Registry:alive(crew:getCommander()) or nil
end

---A component of the post's commander: the decision-making the post runs on.
---@param post Entity|nil
---@param componentType table
---@return table|nil
function PeopleManager:commandOf(post, componentType)
    local commander = PeopleManager:commanderOf(post)
    return commander and commander:get(componentType) or nil
end

---@param person Entity
---@return Entity|nil post
function PeopleManager:postOf(person)
    local assignment = Registry:alive(person) and person:get(People.Assignment)
    return assignment and Registry:alive(assignment:getPost()) or nil
end

---Puts a person on a post in a role. A commanding role takes command when the post has no commander.
---@param person Entity
---@param post Entity
---@param role string A `CrewRoleDefs` id
function PeopleManager:assign(person, post, role)
    assert(CrewRoles[role], "PeopleManager: no crew role " .. tostring(role))
    if person:get(People.Assignment) then PeopleManager:unassign(person) end
    local crew = post:get(People.Crew) or post:add(People.Crew())
    crew:setMember(person.id, role)
    person:add(People.Assignment(post.id, role))
    local career = person:get(People.Career)
    if career then
        local history = career:getHistory()
        history[#history + 1] = { postId = post.id, role = role, employerId = career:getEmployer(), from = now() }
    end
    if CrewRoles[role].commands and not PeopleManager:commanderOf(post) then
        PeopleManager:setCommander(post, person)
    end
end

---Takes a person off their post. If they commanded it, command passes to the highest rank aboard.
---@param person Entity
function PeopleManager:unassign(person)
    local assignment = person:get(People.Assignment)
    if not assignment then return end
    local post = Registry:alive(assignment:getPost())
    local career = person:get(People.Career)
    local current = career and career:getCurrent()
    if current then current.to = now() end
    person:remove(People.Assignment)
    local crew = post and post:get(People.Crew)
    if crew then
        crew:setMember(person.id, nil)
        if crew:getCommander() == person.id then
            -- The highest rank aboard takes over, in the role the commander held.
            local successor = PeopleManager:membersOf(post)[1]
            PeopleManager:setCommander(post, successor and successor.person or nil, person)
            if successor and CrewRoles[assignment:getRole()] and CrewRoles[assignment:getRole()].commands then
                PeopleManager:promote(successor.person, assignment:getRole())
            end
        end
    end
    -- Off a post, nobody decides for it through them.
    for _, componentType in ipairs(commandComponents) do
        if person:get(componentType) then person:remove(componentType) end
    end
end

---Takes a post's whole crew off it, the lowest rank first so none is promoted on the way out. They stay
---employed, on no post: the next one their employer mans hires them first.
---@param post Entity
function PeopleManager:disembark(post)
    local members = PeopleManager:membersOf(post)
    for i = #members, 1, -1 do PeopleManager:unassign(members[i].person) end
end

---Gives command of the post to `person` (nil: nobody), moving the decision-making components from
---the commander before (or `from`, one just taken off the post) to them. Everyone aboard learns of it.
---@param post Entity
---@param person Entity|nil
---@param from Entity|nil
function PeopleManager:setCommander(post, person, from)
    local crew = post:get(People.Crew) or post:add(People.Crew())
    local before = from or Registry:alive(crew:getCommander())
    if before and person and before.id == person.id then return end
    crew:setCommander(person and person.id or nil)
    for _, componentType in ipairs(commandComponents) do
        local component = before and before:get(componentType)
        if component then
            before:remove(componentType)
            if person and not person:get(componentType) then person:add(component) end
        end
    end
    if person then PeopleManager:experienceAll(post, "CommandChanged", person.id) end
end

---Changes a person's role on their post (a promotion, say). A commanding role takes command.
---@param person Entity
---@param role string
function PeopleManager:promote(person, role)
    local post = PeopleManager:postOf(person)
    if not post or not CrewRoles[role] then return end
    post:get(People.Crew):setMember(person.id, role)
    person:get(People.Assignment):setRole(role)
    local employer = PeopleManager:employerOf(person)
    PeopleManager:experience(person, "Promoted", employer and employer.id)
    if CrewRoles[role].commands then PeopleManager:setCommander(post, person) end
end

---@class PeopleManSpec
---@field roles string[]
---@field rng RNG
---@field faction Entity|nil
---@field employer Entity|nil
---@field credits number|nil
---@field hire (fun(role: string): Entity|nil)|nil

---Mans a post: a person for each role, hired with `spec.hire` (someone available) or made new. The
---post's owner employs them, unless `spec.selfEmployed` (the commander then owns the post).
---@param post Entity
---@param spec PeopleManSpec
---@return Entity|nil commander
function PeopleManager:man(post, spec)
    for _, role in ipairs(spec.roles) do
        local person = spec.hire and spec.hire(role)
        if person then
            person:get(People.Career):setEmployer(spec.employer and spec.employer.id or nil)
            if spec.employer then PeopleManager:experience(person, "Hired", spec.employer.id) end
        else
            person = PeopleManager:create({ rng = spec.rng, faction = spec.faction, employer = spec.employer,
                credits = spec.credits })
        end
        PeopleManager:assign(person, post, role)
    end
    return PeopleManager:commanderOf(post)
end

---Mans a post as an independent: its commander owns it (the caller gives the post its ownership),
---starts with `credits` in their wallet and employs the rest of the crew.
---@param post Entity
---@param spec { roles: string[], rng: RNG, credits: number|nil }
---@return Entity commander
function PeopleManager:manIndependent(post, spec)
    local commander = assert(PeopleManager:man(post, { roles = spec.roles, rng = spec.rng }),
        "PeopleManager:manIndependent: no commanding role")
    AccountManager:deposit(commander:get(Economy.PlayerBankAccount), spec.credits or 0)
    for _, member in ipairs(PeopleManager:membersOf(post)) do
        if member.person.id ~= commander.id then member.person:get(People.Career):setEmployer(commander.id) end
    end
    return commander
end

-- Work and pay ------------------------------------------------------------------------------------

---@param person Entity
---@return Entity|nil employer
function PeopleManager:employerOf(person)
    local career = Registry:alive(person) and person:get(People.Career)
    return career and Registry:alive(career:getEmployer()) or nil
end

---People an employer has on its books but on no post.
---@param employer Entity
---@return Entity[]
function PeopleManager:unassigned(employer)
    local list = {}
    for person, career in Registry:view(People.Career) do
        if career:getEmployer() == employer.id and not person:get(People.Assignment) then list[#list + 1] = person end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---The share of what their post earns that an employed person is paid: their role's, with hazard pay for the
---lawlessness of the system they were hired in. It is agreed the first time it is asked for after the
---hiring, since a system's first crews are hired before its history is known.
---@param person Entity
---@param roleId string A `CrewRoleDefs` id
---@return number
function PeopleManager:shareOf(person, roleId)
    local role, career = CrewRoles[roleId], person:get(People.Career)
    if not role or not role.share then return 0 end
    if not career:getHazard() then
        career:setHazard(require("Modules.Factions.Systems.LawlessnessSystem"):systemLevel())
    end
    return role.share * Lawlessness.hazardPay(career:getHazard())
end

---The one an employer gives a post to, of the people on its books that have none: the best for the role by what
---they did, the trust in them and what they think of the employer, as its leader weighs these (`Careers.pick`).
---@param employer Entity
---@param role string A `Careers.Posts` id
---@param character table<string, number>|nil The leader's
---@return Entity|nil
function PeopleManager:pickFor(employer, role, character)
    return (Careers.pick(PeopleManager:unassigned(employer), Careers.Posts[role] and role or "Hand", character,
        function(person)
            local career = person:get(People.Career)
            if career.office then return nil end
            local record, memory = career:getRecord(), person:get(People.Memory)
            record.loyalty = memory and (memory:getOpinion(employer.id) + 1) / 2 or nil
            return record
        end))
end

---Someone dies. What they had on their account goes to their employer. One who worked for themselves leaves
---what they own (ships, credits, projects, a crew) to an heir of their name, who starts anew.
---@param person Entity
---@param rng RNG
---@param by Entity|nil The faction whose attack it was
function PeopleManager:die(person, rng, by)
    local persona, career = person:get(People.Person), person:get(People.Career)
    local employer = PeopleManager:employerOf(person)
    WorldEvents:report("PersonDied", { person = person, name = persona:getFullName(), figureId = career.figureId,
        by = by })
    if not employer then
        persona.givenName = PeopleManager:nameFor(rng)
        persona.traits, persona.morale = TraitDefs.draw(rng), 0.6
        person:get(NameComponent):setName(persona:getFullName())
        career.history, career.experience, career.earned = {}, {}, 0
        career.figureId, career.trust, career.told = nil, nil, nil
        person:remove(People.Memory)
        person:add(People.Memory())
        PeopleManager:unassign(person)
        return
    end
    local credits = AccountManager:balanceOf(person)
    if credits > 0 then
        AccountManager:transfer(person:get(Economy.PlayerBankAccount), AccountManager:accountOf(employer), credits,
            "estate")
    end
    PeopleManager:unassign(person)
    Registry:destroyEntity(person)
end

---What a post earned on a job of `activity`: everyone aboard gains experience, and each employed
---member gets their role's share, paid by the post's owner when it can (while `Config.game.people.wages`
---is on). A self-employed member (an owner-captain) keeps what the post earns in their own account already.
---@param post Entity
---@param activity string "trade", "mining", "patrol", "bounty"...
---@param credits number
function PeopleManager:reportEarnings(post, activity, credits)
    local ownerAccount = AccountManager:accountOf(post)
    local commander = PeopleManager:commanderOf(post)
    for _, entry in ipairs(PeopleManager:membersOf(post)) do
        local person, role = entry.person, CrewRoles[entry.role]
        local career = person:get(People.Career)
        career:addExperience(activity, 1)
        local employer = PeopleManager:employerOf(person)
        local wallet = person:get(Economy.PlayerBankAccount)
        if Config.game.people.wages and employer and role and credits > 0 and wallet ~= ownerAccount then
            local share = math.floor(credits * PeopleManager:shareOf(person, entry.role))
            if share > 0 and AccountManager:transfer(ownerAccount, wallet, share, "wages", { actor = post.id }) then
                career:addEarned(share)
                PeopleManager:experience(person, "Paid", employer.id)
            end
        end
        if commander and commander.id ~= person.id then PeopleManager:experience(person, "JobDone", commander.id) end
    end
end

return PeopleManager()

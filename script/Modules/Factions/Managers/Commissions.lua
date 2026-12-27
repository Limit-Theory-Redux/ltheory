local Registry = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local BattleGroups = require("Shared.Definitions.BattleGroupDefs")
local HunterWaveDefs = require("Shared.Definitions.HunterWaveDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local EntityName = require("Shared.Helpers.EntityName")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Careers = require("Shared.History.Careers")

-- Design: doc/script/careers.md ("In a realm's service")

---Captains in a realm's service: the player and the independent captains alike. A commission is a project of the
---realm's leader (`Commission`), whose account it is paid from.
---
--- - **Pilot**: flies in the realm's fleet here by its admiral's orders, and is paid for each one carried out and
---   for each enemy destroyed.
--- - **Wing leader**, with the experience of war and the trust for it (`Config.game.commissions`): the realm lends
---   them ships of its fleet (`ServiceComponent`), which fly in their wing, and makes up for losses while it can.
--- - **Admiral**: the best of the fleet's captains, chosen by the same numbers as ever (`AdmiralSystem:choose`).
---
---Orders carried out and enemies destroyed raise the trust in them, orders failed or refused cost it. Under the
---limit any officer is relieved at (`Careers.relieved`) each failure costs a rank, a pilot's the commission.
---
---What the realm can't pay it owes, and pays when it can.
---@class Commissions
local Commissions = Class("Commissions", function(self)
    self.config = Config.game.commissions
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("FleetOrderEnded", function(e) self:onFleetOrder(e) end)
end)

---@alias CommissionRank "Pilot"|"WingLeader"|"Admiral"

local KIND = "Commission"
-- What each rank is called.
Commissions.RANKS = { Pilot = "Pilot", WingLeader = "Wing leader", Admiral = "Admiral" }

ProjectMethods.register("Serve", {
    usable = function() return true end,
    start = function(_, data) data.note = "in service" end,
})

local function admirals() return require("Modules.Factions.Systems.AdmiralSystem") end
local function players() return require("Modules.Player.Managers.PlayerManager") end
local function playerCommission() return require("Modules.Player.Managers.PlayerCommission") end
local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end

-- Who serves -----------------------------------------------------------------------------------------

---Every commission here, the oldest first.
---@return { project: Entity, data: ProjectComponent }[]
function Commissions:all()
    local list = {}
    for project, data in Registry:view(ProjectComponent) do
        if data.kind == KIND and data:isOpen() then list[#list + 1] = { project = project, data = data } end
    end
    table.sort(list, function(a, b) return a.project.id < b.project.id end)
    return list
end

---A person's commission, or nil.
---@param person Entity|nil
---@return Entity|nil project, ProjectComponent|nil data
function Commissions:of(person)
    if not person then return nil end
    for project, data in Registry:view(ProjectComponent) do
        if data.kind == KIND and data.target.person == person.id and data:isOpen() then return project, data end
    end
    return nil
end

---@param person Entity
---@return boolean
local function isPlayer(person)
    local player = players():getPlayer()
    return player ~= nil and player.id == person.id
end

---The ship a person commands: the one the player flies, or a captain's.
---@param person Entity
---@return Entity|nil
function Commissions:shipOf(person)
    if isPlayer(person) then return players():getShip() end
    return PeopleManager:postOf(person)
end

---@param person Entity
---@return CareerComponent
local function careerOf(person)
    return isPlayer(person) and players():career() or person:get(People.Career)
end

---@param person Entity
---@return string
function Commissions.nameOf(person)
    local persona = person:get(People.Person)
    return persona and persona:getFullName() or EntityName.of(person, "Captain")
end

---@param person Entity
---@return CommissionRank|nil nil for one in no service
function Commissions:rankOf(person)
    local _, data = self:of(person)
    if not data then return nil end
    local command = admirals():commandOf(data.ownerId)
    if command and command.person and command.person.id == person.id then return "Admiral" end
    return data.target.rank
end

---The ships that fly in a person's wing, their own aside.
---@param person Entity
---@return Entity[] In the order they were built
function Commissions:wingOf(person)
    local list, own = {}, self:shipOf(person)
    for ship, service in Registry:view(Factions.Service) do
        if service.wing == person.id and not (own and ship.id == own.id) then list[#list + 1] = ship end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---The limit of what a realm bears, by its leader's character.
---@param leader Entity
---@param trust number|nil
---@return boolean
local function distrusts(leader, trust)
    return Careers.relieved(trust, require("Modules.Factions.Systems.OfficerSystem"):characterOf(leader))
end

-- Joining and leaving --------------------------------------------------------------------------------

---Why a faction would not take a person into its service, or nil when it would.
---@param entry SpawnedFaction
---@param person Entity
---@param trust number|nil What they think of them
---@return string|nil
function Commissions:whyNot(entry, person, trust)
    if self:of(person) then return "already in service" end
    if FactionManager:isMarauders(entry.entity) then return "raiders give no commissions" end
    if distrusts(entry.leader, trust) then return "they don't trust you" end
    return nil
end

---Takes a person into a faction's service. An independent captain is its member from now on, and their ship one of
---its fleet's; the player stays their own.
---@param entry SpawnedFaction
---@param person Entity
---@param rank CommissionRank|nil "Pilot" for one who starts
---@param due number|nil Pay they are owed already
---@return Entity|nil project
function Commissions:join(entry, person, rank, due)
    local project = ProjectManager:create({ kind = KIND, ownerId = entry.leader.id,
        target = { person = person.id, rank = rank or "Pilot", due = due or 0 } })
    if not project or isPlayer(person) then return project end
    local ship = self:shipOf(person)
    person:add(Factions.FactionMembership(entry.entity.id))
    if ship then
        ship:add(Factions.Service(entry.leader.id, person.id))
        FactionManager:enlistAll(person)
        admirals():join(entry, { ship })
    end
    Log.Info("[Commissions] %s takes service with %s", self.nameOf(person), tostring(entry.entity))
    return project
end

---Ends a person's service: the ships lent to them go back to the fleet, what is owed is paid as far as it can be,
---and an independent captain is one again.
---@param person Entity
---@param status "cancelled"|"failed"|"died" Whether they resigned, were discharged, or died
---@return boolean ended
function Commissions:leave(person, status)
    local project, data = self:of(person)
    if not project then return false end
    self:release(person)
    self:settle(project, data)
    local leader, own = Registry:alive(data.ownerId), not isPlayer(person) and self:shipOf(person)
    ProjectManager:finish(project, status == "died" and "cancelled" or status)
    if isPlayer(person) then
        playerCommission():onEnded(status)
        return true
    end
    if own then
        admirals():leave(own)
        if own:get(Factions.Service) then own:remove(Factions.Service) end
    end
    if person:get(Factions.Admiral) then
        person:remove(Factions.Admiral)
        PeopleManager:promote(person, "Captain")
    end
    if person:get(Factions.FactionMembership) then person:remove(Factions.FactionMembership) end
    FactionManager:enlistAll(person)
    Log.Info("[Commissions] %s leaves the service of %s (%s)", self.nameOf(person), tostring(leader), status)
    return true
end

-- Pay ------------------------------------------------------------------------------------------------

---What a realm owes someone in its service from now on.
---@param person Entity
---@param amount number
function Commissions:credit(person, amount)
    local project, data = self:of(person)
    if not project then return end
    data.target.due = (data.target.due or 0) + math.floor(amount)
    self:settle(project, data)
end

---Pays what is owed, as far as the realm's account has it.
---@param project Entity
---@param data ProjectComponent
---@return number paid
function Commissions:settle(project, data)
    local target = data.target
    local person = Registry:alive(target.person)
    if not person or (target.due or 0) < 1 then return 0 end
    ProjectManager:fund(project, target.due - data.escrow)
    local paid = ProjectManager:pay(project, person, target.due, "commission")
    target.due = target.due - paid
    if paid > 0 and isPlayer(person) then playerCommission():onPaid(paid, target.due) end
    return paid
end

-- What they do ---------------------------------------------------------------------------------------

---Whether the trust in someone follows from how the history's goals end: a captain it knows as an officer.
---@param person Entity
---@return boolean
local function historys(person)
    return not isPlayer(person) and careerOf(person).figureId ~= nil
end

---An order was carried out: they are paid by their rank, and trusted more.
---@param person Entity
function Commissions:carriedOut(person)
    local rank = self:rankOf(person)
    if not rank then return end
    local career = careerOf(person)
    if not historys(person) then career.trust = Careers.settle(career.trust, "reached") end
    self:credit(person, self.config.pay[rank])
end

---An order failed, or was refused: it costs trust, and past the limit a rank, or the commission. An admiral leads
---a wing again.
---@param person Entity
---@return "rank"|"commission"|nil lost
function Commissions:failed(person)
    local _, data = self:of(person)
    if not data then return nil end
    local career, leader = careerOf(person), Registry:alive(data.ownerId)
    career.trust = Careers.settle(career.trust, "failed")
    if not leader or not distrusts(leader, career.trust) then return nil end
    if self:rankOf(person) == "Admiral" and admirals():relieve({ leader = leader }) then return "rank" end
    if data.target.rank == "Pilot" then
        self:leave(person, "failed")
        return "commission"
    end
    data.target.rank = "Pilot"
    self:release(person)
    return "rank"
end

---An order of the admiral's to a fleet came to an end: the captains in its realm's service are paid for it, or
---trusted less. The player has orders of their own (`PlayerCommission`) until they lead the fleet.
---@param e { leader: Entity, outcome: "reached"|"failed" }
function Commissions:onFleetOrder(e)
    for _, commission in ipairs(self:all()) do
        local person = Registry:alive(commission.data.target.person)
        local mine = person and commission.data.ownerId == e.leader.id
        if mine and (not isPlayer(person) or self:rankOf(person) == "Admiral") then
            if e.outcome == "reached" then
                self:carriedOut(person)
            elseif not historys(person) then
                self:failed(person)
            end
        end
    end
end

---A ship was destroyed. If it was of an enemy the realm is at war with, who did it has a share of its worth and more
---trust; if one of a captain's wing did it, the captain learns from it.
---@param e table
function Commissions:onShipLost(e)
    local record = e.record or {}
    local killer, victims = record.killer and Registry:alive(record.killer.id), record.faction
    if not killer then return end
    local worth, service = HullClasses:weightOf(record.kind), killer:get(Factions.Service)
    local flown = players():getShip()
    local person = flown and flown.id == killer.id and players():getPlayer()
        or service and Registry:alive(service.wing)
    local _, data = self:of(person)
    if not data then return end
    local own = self:shipOf(person)
    if not own or own.id ~= killer.id then
        careerOf(person):addExperience("war", worth * Config.game.admirals.crewLearns)
        return
    end
    local realm, victim = FactionManager:factionOf(Registry:alive(data.ownerId)), Registry:alive(victims)
    if not realm or not victim or FactionManager:isMarauders(victim) or not FactionManager:isHostile(realm, victim) then
        return
    end
    -- What the player's kills do for them with every realm is `PlayerCommission`'s.
    if not isPlayer(person) and not historys(person) then
        careerOf(person).trust = Careers.earn(careerOf(person).trust, worth)
    end
    self:credit(person, HunterWaveDefs.worthOf(record.kind) * self.config.killShare)
end

-- The lent wing --------------------------------------------------------------------------------------

---The ships a wing leader is to have: by kind and count.
---@param person Entity
---@return { kind: string, count: integer }[]
function Commissions:wingFor(person)
    local war = careerOf(person):getRecord().experience.war or 0
    return war >= self.config.squadronAt and BattleGroups.Squadron.ships or self.config.wing
end

---Lends a wing leader the ships they are short of, out of their realm's fleet here: none its admiral flies or a
---captain has, never more than half of the fleet, and none while it goes home.
---@param person Entity
---@param data ProjectComponent
---@return Entity[] lent
function Commissions:lend(person, data)
    local command = admirals():commandOf(data.ownerId)
    if not command or command.admiral.plan == "withdraw" then return {} end
    local kinds, have, free, out = {}, {}, {}, 0
    for _, agent in ipairs(spawner():getAgents()) do kinds[agent.entity.id] = agent.kind end
    for _, ship in ipairs(self:wingOf(person)) do
        local kind = kinds[ship.id]
        if kind then have[kind] = (have[kind] or 0) + 1 end
    end
    local flagship = command.person and self:shipOf(command.person)
    for _, id in ipairs(command.order) do
        local ship = Registry:alive(id)
        if ship and ship:get(Factions.Service) then
            out = out + 1
        elseif ship and not (flagship and flagship.id == id) and PeopleManager:commanderOf(ship) then
            free[#free + 1] = ship
        end
    end
    -- Those of the war fleet before those that lie at home.
    table.sort(free, function(a, b)
        local homeA, homeB = a:get(Factions.HomeFleet) ~= nil, b:get(Factions.HomeFleet) ~= nil
        if homeA ~= homeB then return homeB end
        return a.id < b.id
    end)
    local lent, most = {}, math.floor(#command.order / 2) - out
    for _, wanted in ipairs(self:wingFor(person)) do
        local short = wanted.count - (have[wanted.kind] or 0)
        for _, ship in ipairs(free) do
            if short > 0 and #lent < most and kinds[ship.id] == wanted.kind then
                lent[#lent + 1], short = ship, short - 1
            end
        end
    end
    if #lent == 0 then return lent end
    local from = isPlayer(person) and person.id or data.ownerId
    for _, ship in ipairs(lent) do
        local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
        if agent then AgentCommands:lift(ship, agent) end
        ship:add(Factions.Service(from, person.id))
        command.given[ship.id] = nil
    end
    command.wings = nil
    if isPlayer(person) then playerCommission():onLent(lent) end
    return lent
end

---A ship serves its owner alone again.
---@param ship Entity
function Commissions:recall(ship)
    local FleetGroup = require("Modules.Player.Components").FleetGroup
    local ownership = ship:get(Economy.Ownership)
    local command = ownership and admirals():commandOf(ownership:getOwner())
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if agent then AgentCommands:lift(ship, agent) end
    ship:remove(Factions.Service)
    if ship:get(FleetGroup) then ship:remove(FleetGroup) end
    if command then command.given[ship.id], command.wings = nil, nil end
end

---The ships lent to a person go back to their realm's fleet.
---@param person Entity
function Commissions:release(person)
    for _, ship in ipairs(self:wingOf(person)) do self:recall(ship) end
end

---Whoever led a wing is gone: its ships are the realm's again, and one of them that has another owner by now leaves the
---realm's fleet.
---@param personId integer
function Commissions:disband(personId)
    local ships = {}
    for ship, service in Registry:view(Factions.Service) do
        if service.wing == personId then ships[#ships + 1] = ship end
    end
    for _, ship in ipairs(ships) do
        local ownership = ship:get(Economy.Ownership)
        if not (ownership and admirals():commandOf(ownership:getOwner())) then admirals():leave(ship) end
        self:recall(ship)
    end
end

-- The realm's part -----------------------------------------------------------------------------------

---Looks at one commission: pays what is owed, makes a pilot who has earned it a wing leader, and sees to their wing.
---@param project Entity
---@param data ProjectComponent
function Commissions:review(project, data)
    local person, leader = Registry:alive(data.target.person), Registry:alive(data.ownerId)
    if not person or not leader then
        self:disband(data.target.person)
        ProjectManager:finish(project, "failed")
        return
    end
    -- A captain who lost their ship has nothing left to serve with.
    if not isPlayer(person) and not self:shipOf(person) then
        self:leave(person, "cancelled")
        return
    end
    self:settle(project, data)
    local record = careerOf(person):getRecord()
    local war = record.experience.war or 0
    if data.target.rank == "Pilot" and war >= self.config.wingAt
        and (record.trust or Careers.START_TRUST) >= self.config.wingTrust then
        data.target.rank = "WingLeader"
        Log.Info("[Commissions] %s leads a wing of %s", self.nameOf(person), tostring(leader))
        if isPlayer(person) then playerCommission():onRank() end
    end
    if data.target.rank ~= "WingLeader" then return end
    self:lend(person, data)
    if war >= self.config.admiralAt and self:rankOf(person) ~= "Admiral" then admirals():compete(leader, person) end
end

---Whether a faction is at war with another that is here, raiders aside.
---@param entry SpawnedFaction
---@return boolean
function Commissions:atWar(entry)
    for _, other in ipairs(spawner():getFactions()) do
        if other ~= entry and Registry:hasEntity(other.entity) and not FactionManager:isMarauders(other.entity)
            and FactionManager:isHostile(entry.entity, other.entity) then
            return true
        end
    end
    return false
end

---The independent captains here who could take service: in command of an armed ship of their own, and bold enough.
---@return Entity[] The boldest first
function Commissions:volunteers()
    local list, bold = {}, {}
    for _, agent in ipairs(spawner():getAgents()) do
        local ship = agent.entity
        local captain = Registry:hasEntity(ship) and PeopleManager:commanderOf(ship)
        local ownership = captain and ship:get(Economy.Ownership)
        if ownership and ownership:getOwner() == captain.id and ship:get(ConstructComponents.WeaponControl)
            and not isPlayer(captain) and not FactionManager:factionOf(captain) and not self:of(captain) then
            local aggression = captain:get(People.Person):getTrait("aggression") or 0.5
            if aggression >= self.config.signUpBold then
                list[#list + 1], bold[captain.id] = captain, aggression
            end
        end
    end
    table.sort(list, function(a, b)
        if bold[a.id] ~= bold[b.id] then return bold[a.id] > bold[b.id] end
        return a.id < b.id
    end)
    return list
end

---Independent captains take service with the realms at war here, one with each at a time, and leave it with the war.
function Commissions:signUp()
    local volunteers = self:volunteers()
    for _, entry in ipairs(spawner():getFactions()) do
        if Registry:hasEntity(entry.entity) and not FactionManager:isMarauders(entry.entity) then
            local command, war, serving = admirals():commandOf(entry.leader.id), self:atWar(entry), {}
            for _, commission in ipairs(self:all()) do
                local person = Registry:alive(commission.data.target.person)
                if person and commission.data.ownerId == entry.leader.id and not isPlayer(person) then
                    serving[#serving + 1] = person
                end
            end
            if not war or not command then
                for _, person in ipairs(serving) do self:leave(person, "cancelled") end
            elseif command.admiral.plan ~= "withdraw" and #serving < self.config.perRealm then
                for i, person in ipairs(volunteers) do
                    if not self:whyNot(entry, person, careerOf(person).trust) then
                        self:join(entry, person)
                        table.remove(volunteers, i)
                        break
                    end
                end
            end
        end
    end
end

---A fleet goes home through a gate: the ships it lent the player go with it, the independent captains stay here, in no
---one's service.
---@param leader Entity
function Commissions:onWithdraw(leader)
    for _, commission in ipairs(self:all()) do
        local person = Registry:alive(commission.data.target.person)
        if person and commission.data.ownerId == leader.id then
            if not isPlayer(person) then
                self:leave(person, "cancelled")
            elseif #self:wingOf(person) > 0 then
                self:release(person)
                playerCommission():onRecalled()
            end
        end
    end
end

return Commissions()

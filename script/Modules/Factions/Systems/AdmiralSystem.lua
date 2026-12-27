local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local BattleSystem = require("Modules.Factions.Systems.BattleSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local FleetOrders = require("Modules.Economy.Managers.FleetOrders")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local CombatPower = require("Shared.Combat.CombatPower")
local HullClasses = require("Shared.Economy.HullClasses")
local HomeFleets = require("Shared.History.HomeFleets")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SimClock = require("Shared.Helpers.SimClock")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local AdmiralPlan = require("Shared.Strategy.AdmiralPlan")
local Careers = require("Shared.History.Careers")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/factions.md ("Admirals")

---The admirals: each war fleet here is led by a person of its faction, one of its captains, as a player leads
---theirs. They know what the fleet and their faction's stations see (`look`) and what the history tells of the
---enemy's numbers, decide by it and by their character (`AdmiralPlan`), and give the fleet's captains the
---orders a player gives (`FleetOrders`): assault, guard, hold, jump. They call ships from next door through
---`WarFrontSystem`.
---
---One whose fleet has battle groups at home here (`HomeFleetSystem`) keeps them at anchor by the naval base, or on
---patrol round the faction's stations and to its gate, while there is no enemy. Each group flies as a wing of its
---own; with two, the first stays when the other goes.
---
---The officer the history has for the system leads, or whoever has fought best (`choose`): experience of war
---(`CareerComponent`) comes from kills, so a fighter pilot can rise to admiral. An admiral who loses their ship
---loses the fleet to the next captain, if not their life.
---
---Captains in the realm's service (`Commissions`) fly in its fleet: one with ships lent to them has a wing of their
---own. The player among them has no captain to order: what they are to do is theirs to ask for (`orderFor`). One who
---has earned it leads the fleet (`compete`); the player then chooses the plan (`direct`), and the fleet's captains
---have their orders by it as from any admiral.
---
---Cost: an admiral decides every `thinkS`, as a task spread over frames, one at a time; orders go out a wing a
---frame.
---@class AdmiralSystem
---@overload fun(self: AdmiralSystem): AdmiralSystem class internal
---@overload fun(): AdmiralSystem class external
local AdmiralSystem = Class("AdmiralSystem", function(self)
    self.config = Config.game.admirals
    self.profiler = QuickProfiler("AdmiralSystem", false, false)
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
end)

---@class FleetCommand A faction's war fleet here and who leads it
---@field leader Entity The faction's leader, who owns the ships
---@field admiral AdmiralComponent Passed from admiral to admiral
---@field person Entity|nil Who has the command now
---@field order integer[] The fleet's ship ids in the order they came: their place in it, and so their wing
---@field wings { ids: integer[], group: integer|nil }[]|nil Its wings (`wingsOf`), until its ships change
---@field thereAt number|nil Since when the group on patrol has been where it was sent
---@field given table<integer, integer> Ship id -> the number of the last orders it got
---@field number integer The number of the orders that stand
---@field at { x: number, y: number, z: number }|nil Where their target was when they were given
---@field seen table<integer, SeenEnemy> Enemy ships they know of, by id
---@field thinkAt number
---@field relieved table<integer, boolean>|nil Who had the command and lost it, by person id
---@field awaits boolean|nil A wing of theirs is on its way through a gate
---@field threat boolean|nil The station the player defends with it has been under threat since they chose to

---@class SeenEnemy: Combatant
---@field at number When it was seen last
---@field x number
---@field y number
---@field z number

---Forgets every fleet, for a new world.
function AdmiralSystem:clear()
    ---@type FleetCommand[]
    self.commands = {}
    ---@type table<integer, table> Ship or station id -> its `BattleSystem.weaponRate`, and `hit`, its `hitOn`
    self.rates = {}
    self.untilTick = 0
    self.next = 0
    ---@type FrameTask|nil The admiral's thought under way
    self.task = nil
end

---@param leaderId integer
---@return FleetCommand|nil
function AdmiralSystem:commandOf(leaderId)
    for _, command in ipairs(self.commands) do
        if command.leader.id == leaderId then return command end
    end
    return nil
end

---Who leads a faction's fleet here, or nil.
---@param entry SpawnedFaction
---@return Entity|nil
function AdmiralSystem:admiralOf(entry)
    local command = self:commandOf(entry.leader.id)
    return command and command.person
end

---Whether a ship is in a war fleet here.
---@param ship Entity
---@return boolean
function AdmiralSystem:leads(ship)
    for _, command in ipairs(self.commands) do
        if command.admiral.ships[ship.id] then return true end
    end
    return false
end

---@param leader Entity
---@param admiral AdmiralComponent
---@return FleetCommand
function AdmiralSystem:begin(leader, admiral)
    local command = { leader = leader, admiral = admiral, order = {}, given = {}, number = 1, seen = {}, thinkAt = 0 }
    for id in pairs(admiral.ships) do command.order[#command.order + 1] = id end
    table.sort(command.order)
    self.commands[#self.commands + 1] = command
    return command
end

---Ships join their faction's war fleet, under its admiral; the first ones found it.
---@param entry SpawnedFaction
---@param ships Entity[]
---@param more boolean|nil Others of their wing are still to come: the admiral decides when all are here (`complete`)
function AdmiralSystem:join(entry, ships, more)
    if #ships == 0 then return end
    local command = self:commandOf(entry.leader.id) or self:begin(entry.leader, Factions.Admiral(entry.leader.id))
    local kinds = {}
    for _, ship in ipairs(SpawnerSystem:getAgents()) do kinds[ship.entity.id] = ship.kind end
    for _, ship in ipairs(ships) do
        if not command.admiral.ships[ship.id] then
            command.admiral.ships[ship.id] = HullClasses:weightOf(kinds[ship.id])
            command.order[#command.order + 1] = ship.id
        end
    end
    -- With more ships they think again at once.
    command.wings, command.awaits, command.thinkAt = nil, more, 0
end

---The last ship of a wing is here: the admiral of its fleet decides again.
---@param entry SpawnedFaction
function AdmiralSystem:complete(entry)
    local command = self:commandOf(entry.leader.id)
    if command then command.awaits, command.thinkAt = nil, 0 end
end

---A ship leaves its faction's fleet: its captain has no order of the admiral's any more.
---@param ship Entity
function AdmiralSystem:leave(ship)
    for _, command in ipairs(self.commands) do
        if command.admiral.ships[ship.id] then
            command.admiral.ships[ship.id], command.given[ship.id], command.wings = nil, nil, nil
            for i, id in ipairs(command.order) do
                if id == ship.id then table.remove(command.order, i) break end
            end
            FleetOrders.give(command.leader, { ship }, "resume")
        end
    end
end

---The live faction whose leader this is, or nil.
---@param leader Entity
---@return SpawnedFaction|nil
local function entryOf(leader)
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if entry.leader.id == leader.id then return entry end
    end
    return nil
end

---Takes ships that are gone out of the fleet.
---@param command FleetCommand
local function muster(command)
    local kept, ships = {}, command.admiral.ships
    for _, id in ipairs(command.order) do
        if Registry:alive(id) then
            kept[#kept + 1] = id
        else
            ships[id], command.given[id] = nil, nil
        end
    end
    command.order, command.wings = kept, nil
end

---The fleet's wings: each battle group (`HomeFleetSystem:groupOf`) is one, by its number, then those of the captains
---in the realm's service (`ServiceComponent`), each behind their own ship, then the rest by `wingSize`.
---@param command FleetCommand
---@param wingSize integer
---@return { ids: integer[], group: integer|nil }[]
local function wingsOf(command, wingSize)
    if command.wings then return command.wings end
    local HomeFleetSystem = require("Modules.Factions.Systems.HomeFleetSystem")
    local wings, groups, most, rest, served, captains = {}, {}, 0, {}, {}, {}
    for _, id in ipairs(command.order) do
        local ship = Registry:alive(id)
        local service = ship and ship:get(Factions.Service)
        local group = ship and not service and HomeFleetSystem:groupOf(ship)
        if service then
            local ids = served[service.wing]
            if not ids then
                ids = {}
                served[service.wing], captains[#captains + 1] = ids, ids
            end
            local ownership = ship:get(Economy.Ownership)
            table.insert(ids, ownership and ownership:getOwner() == service.wing and 1 or #ids + 1, id)
        elseif group then
            groups[group], most = groups[group] or {}, math.max(most, group)
            table.insert(groups[group], id)
        else
            rest[#rest + 1] = id
        end
    end
    -- A group's largest ship leads it.
    local worth = command.admiral.ships
    for group = 1, most do
        local ids = groups[group]
        if ids then
            table.sort(ids, function(a, b)
                if worth[a] ~= worth[b] then return worth[a] > worth[b] end
                return a < b
            end)
            wings[#wings + 1] = { ids = ids, group = group }
        end
    end
    for _, ids in ipairs(captains) do wings[#wings + 1] = { ids = ids } end
    for first = 1, #rest, wingSize do
        local ids = {}
        for i = first, math.min(first + wingSize - 1, #rest) do ids[#ids + 1] = rest[i] end
        wings[#wings + 1] = { ids = ids }
    end
    command.wings = wings
    return wings
end

---The battle group that goes on patrol: the last. Nil without any here.
---@param command FleetCommand
---@param wingSize integer
---@return { ids: integer[], group: integer|nil }|nil
local function patrolOf(command, wingSize)
    local last = nil
    for _, wing in ipairs(wingsOf(command, wingSize)) do
        if wing.group then last = wing end
    end
    return last
end

---The battle groups of a faction's fleet here, by their number: their ships, the leading one first, and whether they
---lie at their base, are on patrol from it, or see to an enemy.
---@param entry SpawnedFaction
---@return { group: integer, ids: integer[], work: "anchor"|"patrol"|"battle" }[]
function AdmiralSystem:groupsOf(entry)
    local command, groups = self:commandOf(entry.leader.id), {}
    if not command then return groups end
    local plan, patrol = command.admiral.plan, patrolOf(command, self.config.wingSize)
    for _, wing in ipairs(wingsOf(command, self.config.wingSize)) do
        local work = plan == "patrol" and (wing == patrol and "patrol" or "anchor")
            or plan == "anchor" and "anchor" or "battle"
        if wing.group then groups[#groups + 1] = { group = wing.group, ids = wing.ids, work = work } end
    end
    return groups
end

---@param person Entity
---@return string
local function nameOf(person)
    return require("Modules.Factions.Managers.Commissions").nameOf(person)
end

---Whether a person is the player.
---@param person Entity|nil
---@return boolean
local function isPlayer(person)
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    return player ~= nil and person ~= nil and person.id == player.id
end

---The player, when they serve under a leader and fly a ship.
---@param leader Entity
---@return Entity|nil
local function playerUnder(leader)
    local players = require("Modules.Player.Managers.PlayerManager")
    local player = players:getShip() and players:getPlayer()
    local _, data = require("Modules.Factions.Managers.Commissions"):of(player)
    return data and data.ownerId == leader.id and player or nil
end

---The captain to lead the fleet. One that comes in is led by the officer the history gave the system to, on its
---largest ship, or from the player's own when they are that officer. Later the best of its captains takes over
---(`Careers.pick`), of equals the one with the largest ship; one who was relieved only when there is no other.
---@param command FleetCommand
---@return Entity|nil
function AdmiralSystem:choose(command)
    local captains, worth = {}, {}
    for _, id in ipairs(command.order) do
        local captain = PeopleManager:commanderOf(Registry:alive(id))
        if captain then
            captains[#captains + 1] = captain
            worth[captain.id] = command.admiral.ships[id] or 0
        end
    end
    table.sort(captains, function(a, b)
        if worth[a.id] ~= worth[b.id] then return worth[a.id] > worth[b.id] end
        return a.id < b.id
    end)
    local OfficerSystem = require("Modules.Factions.Systems.OfficerSystem")
    local player = playerUnder(command.leader)
    if not command.admiral.plan and captains[1] and not captains[1]:get(People.Career).figureId then
        local officer = OfficerSystem:awaited(command.leader)
        if officer and officer.player then
            if player then return player end
        elseif officer then
            OfficerSystem:cast(captains[1], officer)
            return captains[1]
        end
    end
    local relieved = command.relieved or {}
    if player and player:get(People.Career):getExperience("war") >= Config.game.commissions.admiralAt then
        captains[#captains + 1] = player
    end
    return Careers.pick(captains, "Admiral", OfficerSystem:characterOf(command.leader), function(captain)
        return not relieved[captain.id] and captain:get(People.Career):getRecord() or nil
    end) or captains[1]
end

---Takes the command from who leads a faction's fleet here: they stay the captain of their ship. Not when there is
---no other captain to take it.
---@param entry SpawnedFaction
---@return boolean relieved
function AdmiralSystem:relieve(entry)
    local command = self:commandOf(entry.leader.id)
    local person = command and Registry:alive(command.person)
    if not person or #command.order < 2 then return false end
    command.relieved = command.relieved or {}
    command.relieved[person.id] = true
    self:standDown(command)
    Log.Info("[Admiral] %s is relieved of the fleet of %s", nameOf(person),
        tostring(FactionManager:factionOf(command.leader)))
    self:keepLed(command)
    return true
end

---Who leads the fleet leads it no more: they are a captain again.
---@param command FleetCommand
function AdmiralSystem:standDown(command)
    local person = Registry:alive(command.person)
    command.person = nil
    if not person then return end
    if person:get(Factions.Admiral) then person:remove(Factions.Admiral) end
    PeopleManager:promote(person, "Captain")
    if isPlayer(person) then
        require("Modules.Factions.Systems.OfficerSystem"):letGo(person)
        require("Modules.Player.Managers.PlayerCommission"):onRank()
    end
end

---Gives a fleet to a person.
---@param command FleetCommand
---@param person Entity
function AdmiralSystem:appoint(command, person)
    command.person = person
    person:add(command.admiral)
    PeopleManager:promote(person, "Admiral")
    -- A new admiral makes up their own mind.
    command.thinkAt = 0
    Log.Info("[Admiral] %s leads the fleet of %s (%d ships)", nameOf(person),
        tostring(FactionManager:factionOf(command.leader)), #command.order)
    if isPlayer(person) then require("Modules.Player.Managers.PlayerCommission"):onRank() end
end

---Sees to it that a captain of the fleet leads it, or the player in its realm's service from their own ship.
---@param command FleetCommand
function AdmiralSystem:keepLed(command)
    local person = Registry:alive(command.person)
    if person and isPlayer(person) then
        if playerUnder(command.leader) then return end
    else
        local ship = person and PeopleManager:postOf(person)
        local commander = PeopleManager:commanderOf(ship)
        if ship and command.admiral.ships[ship.id] and commander and commander.id == person.id then return end
    end
    if person and person:get(Factions.Admiral) then person:remove(Factions.Admiral) end
    local captain = self:choose(command)
    command.person = nil
    if captain then self:appoint(command, captain) end
end

---One in a realm's service has the experience to lead its fleet here: they get it when they are clearly the better
---choice (`Careers.score`) than who has it.
---@param leader Entity The realm's
---@param person Entity
---@return boolean appointed
function AdmiralSystem:compete(leader, person)
    local command = self:commandOf(leader.id)
    local current = command and Registry:alive(command.person)
    if not current or current.id == person.id or (command.relieved or {})[person.id] then return false end
    local character = require("Modules.Factions.Systems.OfficerSystem"):characterOf(leader)
    local theirs = Careers.score(person:get(People.Career):getRecord(), "Admiral", character)
    local now = Careers.score(current:get(People.Career):getRecord(), "Admiral", character)
    if theirs < now * self.config.betterBy then return false end
    self:standDown(command)
    self:appoint(command, person)
    return true
end

---The crew of a ship that destroyed another has that much more experience of war, its captain the most. The ship
---the player flies has no crew: they learn as its captain.
---@param e table
function AdmiralSystem:onShipLost(e)
    local record = e.record or {}
    local ship = record.killer and Registry:alive(record.killer.id)
    if not ship then return end
    local worth = HullClasses:weightOf(record.kind)
    local players = require("Modules.Player.Managers.PlayerManager")
    if ship == players:getShip() then
        players:career():addExperience("war", worth)
        return
    end
    local captain = PeopleManager:commanderOf(ship)
    if not captain then return end
    for _, member in ipairs(PeopleManager:membersOf(ship)) do
        local career = member.person:get(People.Career)
        career:addExperience("war", member.person.id == captain.id and worth or worth * self.config.crewLearns)
    end
end

-- What they know -----------------------------------------------------------------------------------

---What an armed ship or station brings to a fight, and where it is; nil for one that brings nothing.
---@param entity Entity|nil
---@return table|nil
function AdmiralSystem:measure(entity)
    if not entity or not entity:get(ConstructComponents.WeaponControl) then return nil end
    local staying, hull, shield = BattleSystem.stayingOf(entity)
    if not staying then return nil end
    local targetable = entity:get(ConstructComponents.Targetable)
    local size = targetable and targetable:getSizeClass() or "small"
    local rates = self.rates[entity.id]
    if not rates then
        rates = { BattleSystem.weaponRate(entity) }
        rates.hit = BattleSystem.hitOn(entity, size)
        self.rates[entity.id] = rates
    end
    local at = EntityPosition.Get(entity)
    local droneRate, droneStaying = BattleSystem.dronesOf(entity)
    return { rate = rates[1] + droneRate, light = rates[2], lightGun = rates[3], staying = staying + droneStaying,
        hull = hull, shield = shield, size = size, hit = rates.hit, x = at.x, y = at.y, z = at.z }
end

---A station in a fight: its guns, and the part of its hull they last for.
---@param station Entity
---@return table|nil
function AdmiralSystem:measureStation(station)
    local measured = self:measure(station)
    if measured then measured.staying = measured.staying * self.config.stationShare end
    return measured
end

---@param a { x: number, y: number, z: number }
---@param b { x: number, y: number, z: number }
---@return number Metres
local function metres(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return ScaleConfig:toRealMeters(math.sqrt(dx * dx + dy * dy + dz * dz), "starSystem")
end

---Whether a faction is one the admirals of `own` fight: at war with theirs, and no marauders, whom the
---security ships see to.
---@param own Entity
---@param other Entity|nil
---@return boolean
local function atWar(own, other)
    return other ~= nil and other.id ~= own.id and FactionManager:isHostile(own, other)
        and not FactionManager:isMarauders(other)
end

---The factions with stations here: the spawner's, and the player's own.
---@return { entity: Entity, leader: Entity, stations: Entity[], history: integer|nil }[]
local function factionsHere()
    local list = { unpack(SpawnerSystem:getFactions()) }
    local faction = require("Modules.Player.Managers.PlayerFaction"):get()
    if faction then
        list[#list + 1] = { entity = faction, leader = require("Modules.Player.Managers.PlayerManager"):getPlayer(),
            stations = require("Modules.Player.Managers.PlayerStations").here() }
    end
    return list
end

---The stations a fleet watches over: its faction's, then those of the factions sworn to it.
---@param own Entity The faction
---@param entry SpawnedFaction Its entry
---@return Entity[] stations, table<integer, boolean> sworn By station id
local function postsOf(own, entry)
    local posts, sworn = {}, {}
    for _, station in ipairs(entry.stations) do
        if Registry:hasEntity(station) then posts[#posts + 1] = station end
    end
    for _, other in ipairs(factionsHere()) do
        local liege = Registry:hasEntity(other.entity) and FactionManager:liegeOf(other.entity)
        if liege and liege.id == own.id and not FactionManager:isHostile(own, other.entity) then
            for _, station in ipairs(other.stations) do
                if Registry:hasEntity(station) then posts[#posts + 1], sworn[station.id] = station, true end
            end
        end
    end
    return posts, sworn
end

---Looks for the enemy's ships from the fleet's wings and the faction's stations, and remembers them.
---@param command FleetCommand
---@param own Entity The faction
---@param eyes Position[]
---@param now number
function AdmiralSystem:look(command, own, eyes, now)
    local range, looked = ScaleConfig:toGameUnits(self.config.sightM, "starSystem"), {}
    for _, eye in ipairs(eyes) do
        -- Two that see nearly the same count as one.
        local near = false
        for _, other in ipairs(looked) do near = near or metres(eye, other) < self.config.sightM * 0.4 end
        if not near then
            looked[#looked + 1] = eye
            local rows = {}
            ContactIndex:visit(eye.x, eye.y, eye.z, range, function(row)
                if row.source == "body" then rows[#rows + 1] = row.entity end
            end)
            for _, entity in ipairs(rows) do
                local known = Registry:hasEntity(entity) and command.seen[entity.id]
                if Registry:hasEntity(entity) and not (known and known.at == now)
                    and entity:get(ConstructComponents.ShipData)
                    and FactionManager:engages(own, entity)
                    and not FactionManager:isMarauders(FactionManager:factionOf(entity)) then
                    local measured = self:measure(entity)
                    if measured then
                        measured.at = now
                        command.seen[entity.id] = measured
                    end
                    FrameScheduler:checkpoint()
                end
            end
        end
    end
    for id, seen in pairs(command.seen) do
        if not Registry:alive(id) or now - seen.at > self.config.memoryS then command.seen[id] = nil end
    end
    command.eyes = looked
end

---The enemies they know of near a place.
---@param command FleetCommand
---@param at { x: number, y: number, z: number }
---@param rangeM number
---@return SeenEnemy[]
local function enemiesNear(command, at, rangeM)
    local ids, near = {}, {}
    for id, seen in pairs(command.seen) do
        if metres(seen, at) <= rangeM then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for i, id in ipairs(ids) do near[i] = command.seen[id] end
    return near
end

---What the enemy has here by the news, for a place nobody has looked at: its fleet's strength, spread over its
---stations.
---@param entry SpawnedFaction The enemy
---@param perHull number A solo hull's strength
---@return number
local function byTheNews(entry, perHull)
    local LiveHistorySystem = require("Modules.Strategy.Systems.LiveHistorySystem")
    local model, here = LiveHistorySystem:model(), LiveHistorySystem.system
    local holding = model and here and entry.history and model:holding(model.systems[here], entry.history)
    if not holding then return 0 end
    local home = HomeFleets.worthAt(holding)
    local hulls = math.max(0, holding.fleet - home) / LiveHistorySystem:shipRatio(entry.history) + home
    return hulls / math.max(1, #entry.stations) * perHull
end

---Whether somebody of theirs looked there now.
---@param command FleetCommand
---@param at Position
---@param sightM number
---@return boolean
local function inSight(command, at, sightM)
    for _, eye in ipairs(command.eyes) do
        if metres(eye, at) <= sightM then return true end
    end
    return false
end

---@param command FleetCommand
---@param own Entity The faction
---@param entry SpawnedFaction Their faction
---@param now number
---@return AdmiralSituation|nil nil with no fleet to lead
function AdmiralSystem:situation(command, own, entry, now)
    local cfg = self.config
    local fleet, eyes, worth = {}, {}, 0
    local x, y, z = 0, 0, 0
    for i, id in ipairs(command.order) do
        local ship = self:measure(Registry:alive(id))
        if ship then
            fleet[#fleet + 1], worth = ship, worth + (command.admiral.ships[id] or 0)
            x, y, z = x + ship.x, y + ship.y, z + ship.z
            if (i - 1) % cfg.wingSize == 0 then eyes[#eyes + 1] = ship end
        end
        FrameScheduler:checkpoint()
    end
    if #fleet == 0 then return nil end
    local centre = { x = x / #fleet, y = y / #fleet, z = z / #fleet }
    local posts, sworn = postsOf(own, entry)
    for _, station in ipairs(posts) do eyes[#eyes + 1] = EntityPosition.Get(station) end
    self:look(command, own, eyes, now)

    local s = { posts = {}, targets = {} }
    local function strength(side, enemies) return CombatPower.strength(side, enemies, Config.game.battles.hitBySize) end
    local perHull = strength(fleet, {}) / math.max(worth, 1)
    local valueOf = {}
    for _, station in ipairs(SpawnerSystem:getStations()) do
        valueOf[station.entity.id] = cfg.stationValue[station.kind] or 1
    end
    local close = enemiesNear(command, centre, cfg.fightM)
    if #close > 0 then s.fight = { own = strength(fleet, close), enemy = strength(close, fleet) } end

    for _, station in ipairs(posts) do
        if Registry:hasEntity(station) then
            local at = EntityPosition.Get(station)
            local enemies = enemiesNear(command, at, cfg.placeM)
            local side, guns = { unpack(fleet) }, self:measureStation(station)
            side[#side + 1] = guns
            local value = (valueOf[station.id] or 1) * (sworn[station.id] and cfg.swornValue or 1)
            s.posts[#s.posts + 1] = { id = station.id, value = value, own = strength(side, enemies),
                enemy = strength(enemies, side), distance = metres(centre, at), sworn = sworn[station.id] }
            FrameScheduler:checkpoint()
        end
    end
    -- The ones by no station of theirs are a fleet in the open; its largest ship stands for it.
    local open = {}
    for id, seen in pairs(command.seen) do open[id] = seen end
    for _, enemy in ipairs(factionsHere()) do
        if enemy ~= entry and Registry:hasEntity(enemy.entity) and atWar(own, enemy.entity) then
            for _, station in ipairs(enemy.stations) do
                if Registry:hasEntity(station) then
                    local at = EntityPosition.Get(station)
                    local enemies = enemiesNear(command, at, cfg.placeM)
                    for id, seen in pairs(open) do
                        if metres(seen, at) <= cfg.placeM then open[id] = nil end
                    end
                    enemies[#enemies + 1] = self:measureStation(station)
                    local theirs = strength(enemies, fleet)
                    if not inSight(command, at, cfg.sightM) then
                        theirs = math.max(theirs, byTheNews(enemy, perHull) + theirs * 0.5)
                    end
                    s.targets[#s.targets + 1] = { id = station.id, value = valueOf[station.id] or 1,
                        own = strength(fleet, enemies), enemy = theirs, distance = metres(centre, at) }
                    FrameScheduler:checkpoint()
                end
            end
        end
    end
    local flagship, most = nil, -1
    for id, seen in pairs(open) do
        if seen.staying > most or (seen.staying == most and id < flagship) then flagship, most = id, seen.staying end
    end
    if flagship then
        local at = command.seen[flagship]
        local enemies = enemiesNear(command, at, cfg.placeM)
        s.targets[#s.targets + 1] = { id = flagship, value = cfg.fleetValue, own = strength(fleet, enemies),
            enemy = strength(enemies, fleet), distance = metres(centre, at) }
    end
    return s
end

-- What they decide ---------------------------------------------------------------------------------

---How bold a person is, -1 (careful) to 1: their traits, and their spirits.
---@param person Entity
---@return number
local function boldnessOf(person)
    local p = person:get(People.Person)
    if not p then return 0 end
    local bold = (p:getTrait("aggression") or 0.5) - (p:getTrait("caution") or 0.5) + (p:getMorale() - 0.6) * 0.5
    return math.max(-1, math.min(1, bold))
end

---The naval base of a fleet with battle groups at home here, and what a patrol from it calls at: the faction's
---stations and those of the factions sworn to it, by their distance, one of several close together, the nearest gate,
---and the base again. Nil without any groups.
---@param command FleetCommand
---@param entry SpawnedFaction
---@param now number
---@return AdmiralBase|nil
function AdmiralSystem:baseFor(command, entry, now)
    local cfg, admiral = self.config, command.admiral
    local patrol = patrolOf(command, cfg.wingSize)
    local base = patrol and require("Modules.Factions.Systems.HomeFleetSystem"):baseOf(entry)
    if not patrol or not base then return nil end
    local from, stops = EntityPosition.Get(base), {}
    local places = {}
    local own = FactionManager:factionOf(command.leader)
    for _, station in ipairs(own and postsOf(own, entry) or {}) do
        if station.id ~= base.id then
            places[#places + 1] = { id = station.id, at = EntityPosition.Get(station) }
        end
    end
    for _, place in ipairs(places) do place.off = metres(from, place.at) end
    table.sort(places, function(a, b) return a.off < b.off or (a.off == b.off and a.id < b.id) end)
    local seen = { from }
    for _, place in ipairs(places) do
        local near = false
        for _, at in ipairs(seen) do near = near or metres(at, place.at) < cfg.stopsApartM end
        if not near and #stops < cfg.patrolStops then stops[#stops + 1], seen[#seen + 1] = place.id, place.at end
    end
    local gate, least = nil, math.huge
    for _, g in ipairs(require("Modules.Factions.Systems.WarFrontSystem"):gates()) do
        local off = metres(from, EntityPosition.Get(g.gate))
        if off < least then gate, least = g.gate, off end
    end
    if gate then stops[#stops + 1] = gate.id end
    -- Together to the base again, before each ship goes to its berth.
    if #stops > 0 then stops[#stops + 1] = base.id end

    local since, there = admiral.since, false
    if admiral.plan == "patrol" then
        local target, lead = Registry:alive(admiral.targetId), Registry:alive(patrol.ids[1])
        there = target ~= nil and lead ~= nil
            and metres(EntityPosition.Get(target), EntityPosition.Get(lead)) < cfg.placeM
        command.thereAt = there and (command.thereAt or now) or nil
        since = command.thereAt or now
    end
    return { id = base.id, stops = stops, there = there, sinceS = math.max(0, now - since) }
end

---Tells how the plan that stood came out, when another takes its place (`FleetOrderEnded`): "reached" once what they
---attacked is gone, or the station they defended is no longer threatened, "failed" when that one is lost.
---@param command FleetCommand
---@param s AdmiralSituation
function AdmiralSystem:tellEnd(command, s)
    local admiral, outcome = command.admiral, nil
    local gone = require("Modules.Economy.Managers.AgentCommands").targetGone(admiral.targetId)
    if admiral.plan == "attack" then
        outcome = gone and "reached" or nil
    elseif admiral.plan == "defend" then
        outcome = gone and "failed" or nil
        for _, post in ipairs(s.posts) do
            if post.id == admiral.targetId and post.enemy <= 0 then outcome = "reached" end
        end
    end
    if outcome then
        WorldEvents:report("FleetOrderEnded", { leader = command.leader, plan = admiral.plan, outcome = outcome })
    end
end

---The plan of a fleet from now on; its captains have their orders by it.
---@param command FleetCommand
---@param plan string
---@param targetId integer|nil
---@param since number When it was taken up
function AdmiralSystem:adopt(command, plan, targetId, since)
    local admiral, target = command.admiral, Registry:alive(targetId)
    admiral.plan, admiral.targetId, admiral.since, command.thereAt = plan, targetId, since, nil
    local at = target and EntityPosition.Get(target)
    command.at = at and { x = at.x, y = at.y, z = at.z } or nil
    command.number = command.number + 1
end

---The player's plan for the fleet they lead stands until they choose another, or it is over: they hold when what
---they attacked is gone, and a patrol goes on from stop to stop. What a station they defend is worth to those who
---serve with them is told once the threat to it is over.
---@param command FleetCommand
---@param s AdmiralSituation
---@param now number
function AdmiralSystem:follow(command, s, now)
    local admiral = command.admiral
    local plan, gone = admiral.plan, require("Modules.Economy.Managers.AgentCommands").targetGone(admiral.targetId)
    if plan == "patrol" and s.base then
        local stop = AdmiralPlan.nextStop(s.base, admiral.targetId, self.config)
        if stop ~= admiral.targetId then self:adopt(command, stop and "patrol" or "anchor", stop or s.base.id, now) end
        return
    end
    if plan == "defend" and not gone then
        for _, post in ipairs(s.posts) do
            if post.id == admiral.targetId then
                if command.threat and post.enemy <= 0 then self:tellEnd(command, s) end
                command.threat = post.enemy > 0
            end
        end
    end
    if plan and plan ~= "patrol" and not (gone and admiral.targetId) then
        -- The orders to attack a ship are for where it was: they are given anew as it moves off.
        local at = plan == "attack" and EntityPosition.Get(Registry:alive(admiral.targetId))
        if at and command.at and metres(at, command.at) > self.config.fightM / 3 then
            self:adopt(command, plan, admiral.targetId, admiral.since)
        end
        return
    end
    self:tellEnd(command, s)
    local post = s.posts[1]
    self:adopt(command, s.base and "anchor" or "hold", s.base and s.base.id or post and post.id, now)
end

---What the player tells the fleet they lead to do.
---@param plan "attack"|"defend"|"hold"|"patrol"
---@param target Entity|nil What to attack or defend; where to hold
---@return boolean taken False when they lead none, or have no base here to patrol from
function AdmiralSystem:direct(plan, target)
    for _, command in ipairs(self.commands) do
        if isPlayer(command.person) then
            local now, targetId = SimClock:now(), target and target.id or nil
            if plan == "patrol" then
                if not self:canPatrol(command) then return false end
                targetId = self:baseFor(command, entryOf(command.leader), now).stops[1]
            end
            command.threat = nil
            self:adopt(command, plan, targetId, now)
            return true
        end
    end
    return false
end

---Whether a fleet has a base here to patrol from.
---@param command FleetCommand
---@return boolean
function AdmiralSystem:canPatrol(command)
    local entry = entryOf(command.leader)
    local base = entry and self:baseFor(command, entry, SimClock:now())
    return base ~= nil and base ~= false and #base.stops > 0
end

---What a captain of the fleet who flies by no wing's orders, the player, is to do by the admiral's plan. Nil while
---there is nothing to do, or no one to say so.
---@param leader Entity The realm's
---@return { number: integer, order: string, target: Entity, battle: boolean, from: Entity }|nil
function AdmiralSystem:orderFor(leader)
    local command = self:commandOf(leader.id)
    local person, entry = command and Registry:alive(command.person), entryOf(leader)
    if not person or not entry or not command.admiral.plan then return nil end
    local plan, target = command.admiral.plan, Registry:alive(command.admiral.targetId)
    if plan == "withdraw" then
        target = require("Modules.Factions.Systems.WarFrontSystem"):gateOf(entry)
    elseif plan == "anchor" then
        target = require("Modules.Factions.Systems.HomeFleetSystem"):baseOf(entry)
    end
    if not target then return nil end
    return { number = command.number, order = plan, target = target, from = person,
        battle = plan == "attack" or plan == "defend" or plan == "withdraw" }
end

---An admiral looks at how things stand and decides; the orders follow (`giveOrders`).
---@param command FleetCommand
function AdmiralSystem:think(command)
    local person, admiral, now = command.person, command.admiral, SimClock:now()
    local WarFrontSystem = require("Modules.Factions.Systems.WarFrontSystem")
    local own, entry = FactionManager:factionOf(command.leader), entryOf(command.leader)
    if not own or not entry then return end
    -- On the way out there is nothing more to decide, unless a ship of their home fleet has joined them.
    if admiral.plan == "withdraw" and WarFrontSystem:homeOf(entry) and not self:baseFor(command, entry, now) then
        return
    end
    local s = self:situation(command, own, entry, now)
    if not s or not Registry:alive(person) or command.person ~= person then return end
    s.base = self:baseFor(command, entry, now)
    s.help, s.home = WarFrontSystem:helpFor(entry) ~= nil, WarFrontSystem:homeOf(entry) ~= nil
    s.boldness, s.plan, s.targetId = boldnessOf(person), admiral.plan, admiral.targetId
    local live = require("Modules.Strategy.Systems.LiveHistorySystem")
    local model, id = live:model(), live:historyFaction(command.leader)
    local goal = model and live.system and id > 0 and model:process("strategy").goalIn(model.factions[id], live.system)
    s.goal = goal and goal.kind or nil
    s.heldS = admiral.plan == "hold" and math.max(0, now - admiral.since) or 0
    local decision = AdmiralPlan.decide(s, self.config)
    command.decision = decision
    if decision.call and WarFrontSystem:callHelp(entry) then
        Log.Info("[Admiral] %s calls for ships from next door", nameOf(person))
    end
    if isPlayer(person) then return self:follow(command, s, now) end
    local target = decision.targetId
    if decision.plan == "hold" and not target then
        local gate = WarFrontSystem:gateOf(entry)
        target = gate and gate.id or nil
    end
    -- A target that flies: the orders stand while it is about where they send the fleet.
    local at = target and Registry:alive(target) and EntityPosition.Get(Registry:alive(target))
    local moved = at and command.at and decision.plan == "attack" and metres(at, command.at) > self.config.fightM / 3
    if decision.plan == admiral.plan and target == admiral.targetId and not moved then return end
    self:tellEnd(command, s)
    self:adopt(command, decision.plan, target, moved and admiral.since or now)
    Log.Info("[Admiral] %s: %s %s with %d ships (odds %.2f)", nameOf(person), decision.plan,
        target and tostring(Registry:alive(target)) or "", #command.order, decision.odds)
    if decision.plan == "withdraw" then
        require("Modules.Factions.Managers.Commissions"):onWithdraw(command.leader)
    end
end

-- What they order ----------------------------------------------------------------------------------

---The order the plan is for the captains of a wing: what a player would give (`FleetOrders`).
---@param command FleetCommand
---@param wing { ids: integer[], group: integer|nil }
---@param wingSize integer
---@return string kind, Entity|integer|nil target
---@return table<integer, { at: Position, by: Entity, holdFire: boolean }>|nil holds Where each ship holds, by its id
local function orderOf(command, wing, wingSize)
    local admiral = command.admiral
    local target = Registry:alive(admiral.targetId)
    local stays = admiral.plan == "anchor" or (admiral.plan == "patrol" and wing ~= patrolOf(command, wingSize))
    if stays then
        local entry = entryOf(command.leader)
        local HomeFleetSystem = require("Modules.Factions.Systems.HomeFleetSystem")
        local base = entry and HomeFleetSystem:baseOf(entry)
        if base and wing.group then return "hold", nil, HomeFleetSystem:berths(base, wing.group, wing.ids) end
        if base then return "guard", base end
    end
    if admiral.plan == "withdraw" then
        local entry = entryOf(command.leader)
        local home = entry and require("Modules.Factions.Systems.WarFrontSystem"):homeOf(entry)
        if home then return "jump", home end
    elseif admiral.plan == "attack" and target then
        return "assault", target
    elseif target then
        return "guard", target
    end
    return "hold", nil
end

---Gives the orders that stand to the ships that don't have them yet, one wing at a time.
---@param command FleetCommand
---@return boolean gave
function AdmiralSystem:giveOrders(command)
    local wingSize = self.config.wingSize
    for n, wing in ipairs(wingsOf(command, wingSize)) do
        local due = nil
        for _, id in ipairs(wing.ids) do
            local ship = Registry:alive(id)
            local agent = ship and FleetOrders.captainOf(command.leader, ship)
            -- One whose order ended by itself (its target is gone) gets it again.
            if agent and (command.given[id] ~= command.number or not agent.command) then
                due = due or {}
                due[#due + 1] = ship
            end
        end
        if due then
            local kind, target, holds = orderOf(command, wing, wingSize)
            local waiting = {}
            -- Each one's berth is by who lies next to it: they all get theirs anew.
            if holds then
                due = {}
                for _, id in ipairs(wing.ids) do due[#due + 1] = Registry:alive(id) end
            end
            local result = FleetOrders.give(command.leader, due, kind, target, wingSize, n - 1, holds)
            -- What can't be done any more (the way out gone, a peace made) is waited out until the next decision.
            for _, cant in ipairs(result.cant) do waiting[#waiting + 1] = cant.ship end
            FleetOrders.give(command.leader, waiting, "hold")
            for _, id in ipairs(wing.ids) do command.given[id] = command.number end
            return true
        end
    end
    return false
end

---Finds the admirals of a loaded game, whose fleets this system has not yet.
function AdmiralSystem:findLoaded()
    for person, admiral in Registry:view(Factions.Admiral) do
        local leader = Registry:alive(admiral.leaderId)
        if leader and not self:commandOf(leader.id) then self:begin(leader, admiral).person = person end
    end
end

function AdmiralSystem:tick()
    self:findLoaded()
    for i = #self.commands, 1, -1 do
        local command = self.commands[i]
        muster(command)
        if #command.order == 0 or not Registry:alive(command.leader) then
            local person = Registry:alive(command.person)
            if person and person:get(Factions.Admiral) then person:remove(Factions.Admiral) end
            table.remove(self.commands, i)
        else
            self:keepLed(command)
        end
    end
    for id in pairs(self.rates) do
        if not Registry:alive(id) then self.rates[id] = nil end
    end
end

---@private
---@param command table
function AdmiralSystem:startThinking(command)
    self.task = FrameScheduler:spawn("admiral", function() self:think(command) end)
end

---@param e EventData
function AdmiralSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.profiler:start()
    self.untilTick = self.untilTick - dt
    if self.untilTick <= 0 then
        self.untilTick = self.config.tickS
        self:tick()
    end
    if self.task and self.task:isDone() then self.task = nil end
    local n = #self.commands
    if n > 0 then
        self.next = self.next % n + 1
        local command, now = self.commands[self.next], SimClock:now()
        if not self.task and command.person and not command.awaits and now >= command.thinkAt then
            command.thinkAt = now + self.config.thinkS
            self:startThinking(command)
        end
        -- One wing a frame, of the fleets in turn. None before they have a plan.
        for i = 0, n - 1 do
            local c = self.commands[(self.next + i - 1) % n + 1]
            if c.admiral.plan and self:giveOrders(c) then break end
        end
    end
    self.profiler:stop()
end

return AdmiralSystem()

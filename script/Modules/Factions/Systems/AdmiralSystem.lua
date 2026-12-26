local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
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
---The officer the history has for the system leads, or whoever has fought best (`choose`): experience of war (`CareerComponent`) comes from kills, so a fighter
---pilot can rise to admiral. An admiral who loses their ship loses the fleet to the next captain, if not
---their life.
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
---@field given table<integer, integer> Ship id -> the number of the last orders it got
---@field number integer The number of the orders that stand
---@field at { x: number, y: number, z: number }|nil Where their target was when they were given
---@field seen table<integer, SeenEnemy> Enemy ships they know of, by id
---@field thinkAt number
---@field relieved table<integer, boolean>|nil Who had the command and lost it, by person id
---@field awaits boolean|nil A wing of theirs is on its way through a gate

---@class SeenEnemy: Combatant
---@field at number When it was seen last
---@field x number
---@field y number
---@field z number

---Forgets every fleet, for a new world.
function AdmiralSystem:clear()
    ---@type FleetCommand[]
    self.commands = {}
    ---@type table<integer, number> Ship or station id -> its weapons' damage a second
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
    command.awaits, command.thinkAt = more, 0
end

---The last ship of a wing is here: the admiral of its fleet decides again.
---@param entry SpawnedFaction
function AdmiralSystem:complete(entry)
    local command = self:commandOf(entry.leader.id)
    if command then command.awaits, command.thinkAt = nil, 0 end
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
    command.order = kept
end

---The captain to lead the fleet. One that comes in is led by the officer the history gave the system to, on its
---largest ship. Later the best of its captains takes over (`Careers.pick`), of equals the one with the largest
---ship; one who was relieved only when there is no other.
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
    if not command.admiral.plan and captains[1] and not captains[1]:get(People.Career).figureId then
        local officer = OfficerSystem:awaited(command.leader)
        if officer then
            OfficerSystem:cast(captains[1], officer)
            return captains[1]
        end
    end
    local relieved = command.relieved or {}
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
    if person:get(Factions.Admiral) then person:remove(Factions.Admiral) end
    PeopleManager:promote(person, "Captain")
    command.person = nil
    Log.Info("[Admiral] %s is relieved of the fleet of %s", person:get(People.Person):getFullName(),
        tostring(FactionManager:factionOf(command.leader)))
    self:keepLed(command)
    return true
end

---Sees to it that a captain of the fleet leads it.
---@param command FleetCommand
function AdmiralSystem:keepLed(command)
    local person = Registry:alive(command.person)
    local ship = person and PeopleManager:postOf(person)
    local commander = PeopleManager:commanderOf(ship)
    if ship and command.admiral.ships[ship.id] and commander and commander.id == person.id then return end
    if person and person:get(Factions.Admiral) then person:remove(Factions.Admiral) end
    local captain = self:choose(command)
    command.person = captain
    if not captain then return end
    captain:add(command.admiral)
    PeopleManager:promote(captain, "Admiral")
    -- A new admiral makes up their own mind.
    command.thinkAt = 0
    Log.Info("[Admiral] %s leads the fleet of %s (%d ships)", captain:get(People.Person):getFullName(),
        tostring(FactionManager:factionOf(command.leader)), #command.order)
end

---The crew of a ship that destroyed another has that much more experience of war, its captain the most.
---@param e table
function AdmiralSystem:onShipLost(e)
    local record = e.record or {}
    local ship = record.killer and Registry:alive(record.killer.id)
    local captain = ship and PeopleManager:commanderOf(ship)
    if not captain then return end
    local worth = HullClasses:weightOf(record.kind)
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
    local staying = BattleSystem.stayingOf(entity)
    if not staying then return nil end
    local rate = self.rates[entity.id]
    if not rate then
        rate = BattleSystem.weaponRate(entity)
        self.rates[entity.id] = rate
    end
    local at, targetable = EntityPosition.Get(entity), entity:get(ConstructComponents.Targetable)
    return { rate = rate, staying = staying, size = targetable and targetable:getSizeClass() or "small",
        x = at.x, y = at.y, z = at.z }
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
    for _, station in ipairs(entry.stations) do
        if Registry:hasEntity(station) then eyes[#eyes + 1] = EntityPosition.Get(station) end
    end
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

    for _, station in ipairs(entry.stations) do
        if Registry:hasEntity(station) then
            local at = EntityPosition.Get(station)
            local enemies = enemiesNear(command, at, cfg.placeM)
            local side, guns = { unpack(fleet) }, self:measureStation(station)
            side[#side + 1] = guns
            s.posts[#s.posts + 1] = { id = station.id, value = valueOf[station.id] or 1, own = strength(side, enemies),
                enemy = strength(enemies, side), distance = metres(centre, at) }
            FrameScheduler:checkpoint()
        end
    end
    -- The ones by no station of theirs are a fleet in the open; its largest ship stands for it.
    local open = {}
    for id, seen in pairs(command.seen) do open[id] = seen end
    for _, enemy in ipairs(SpawnerSystem:getFactions()) do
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
    local bold = (p:getTrait("aggression") or 0.5) - (p:getTrait("caution") or 0.5) + (p:getMorale() - 0.6) * 0.5
    return math.max(-1, math.min(1, bold))
end

---Whether a home fleet (`HomeFleetSystem`) is in the fleet, with a base here to stay at.
---@param command FleetCommand
---@param entry SpawnedFaction
---@return boolean
local function atHome(command, entry)
    local HomeFleetSystem = require("Modules.Factions.Systems.HomeFleetSystem")
    if not HomeFleetSystem:baseOf(entry) then return false end
    for _, id in ipairs(command.order) do
        local ship = Registry:alive(id)
        if ship and HomeFleetSystem:has(ship) then return true end
    end
    return false
end

---An admiral looks at how things stand and decides; the orders follow (`giveOrders`).
---@param command FleetCommand
function AdmiralSystem:think(command)
    local person, admiral, now = command.person, command.admiral, SimClock:now()
    local WarFrontSystem = require("Modules.Factions.Systems.WarFrontSystem")
    local own, entry = FactionManager:factionOf(command.leader), entryOf(command.leader)
    if not own or not entry then return end
    -- On the way out there is nothing more to decide, unless a ship of their home fleet has joined them.
    if admiral.plan == "withdraw" and WarFrontSystem:homeOf(entry) and not atHome(command, entry) then return end
    local s = self:situation(command, own, entry, now)
    if not s or not Registry:alive(person) or command.person ~= person then return end
    s.help = WarFrontSystem:helpFor(entry) ~= nil
    s.home = WarFrontSystem:homeOf(entry) ~= nil and not atHome(command, entry)
    s.boldness, s.plan, s.targetId = boldnessOf(person), admiral.plan, admiral.targetId
    local live = require("Modules.Strategy.Systems.LiveHistorySystem")
    local model, id = live:model(), live:historyFaction(command.leader)
    local goal = model and live.system and id > 0 and model:process("strategy").goalIn(model.factions[id], live.system)
    s.goal = goal and goal.kind or nil
    s.heldS = admiral.plan == "hold" and math.max(0, now - admiral.since) or 0
    local decision = AdmiralPlan.decide(s, self.config)
    command.decision = decision
    if decision.call and WarFrontSystem:callHelp(entry) then
        Log.Info("[Admiral] %s calls for ships from next door", person:get(People.Person):getFullName())
    end
    local target = decision.targetId
    if decision.plan == "hold" and not target then
        local gate = WarFrontSystem:gateOf(entry)
        target = gate and gate.id or nil
    end
    -- A target that flies: the orders stand while it is about where they send the fleet.
    local at = target and Registry:alive(target) and EntityPosition.Get(Registry:alive(target))
    local moved = at and command.at and decision.plan == "attack" and metres(at, command.at) > self.config.fightM / 3
    if decision.plan == admiral.plan and target == admiral.targetId and not moved then return end
    if not moved then admiral.since = now end
    admiral.plan, admiral.targetId = decision.plan, target
    command.at = at and { x = at.x, y = at.y, z = at.z } or nil
    command.number = command.number + 1
    Log.Info("[Admiral] %s: %s %s with %d ships (odds %.2f)", person:get(People.Person):getFullName(), decision.plan,
        target and tostring(Registry:alive(target)) or "", #command.order, decision.odds)
end

-- What they order ----------------------------------------------------------------------------------

---The order the plan is for a captain: what a player would give (`FleetOrders`).
---@param command FleetCommand
---@return string kind, Entity|integer|nil target
local function orderOf(command)
    local admiral = command.admiral
    local target = Registry:alive(admiral.targetId)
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
    local kind, target
    for first = 1, #command.order, wingSize do
        local due = {}
        for i = first, math.min(first + wingSize - 1, #command.order) do
            local id = command.order[i]
            local ship = Registry:alive(id)
            local agent = ship and FleetOrders.captainOf(command.leader, ship)
            -- One whose order ended by itself (its target is gone) gets it again.
            if agent and (command.given[id] ~= command.number or not agent.command) then due[#due + 1] = ship end
        end
        if #due > 0 then
            if not kind then kind, target = orderOf(command) end
            local wing = math.floor((first - 1) / wingSize)
            local result = FleetOrders.give(command.leader, due, kind, target, wingSize, wing)
            -- What can't be done any more (the way out gone, a peace made) is waited out until the next decision.
            local waiting = {}
            for _, cant in ipairs(result.cant) do waiting[#waiting + 1] = cant.ship end
            FleetOrders.give(command.leader, waiting, "hold")
            for _, ship in ipairs(due) do command.given[ship.id] = command.number end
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
            self.task = FrameScheduler:spawn("admiral", function() self:think(command) end)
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

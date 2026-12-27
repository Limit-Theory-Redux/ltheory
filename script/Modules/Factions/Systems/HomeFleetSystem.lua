local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local Physics = require("Modules.Physics.Components")
local BattleGroups = require("Shared.Definitions.BattleGroupDefs")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local ShipRepair = require("Modules.Docking.Managers.ShipRepair")

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function projects() return require("Modules.Projects.Managers.ProjectManager") end

-- Design: doc/script/history.md ("Home fleets")

---The home fleets here: the battle groups the history has a faction keep in the system (`CivHomeFleetProcess`), its
---ships in the scene. They lie by the faction's naval base and are led by its admiral (`AdmiralSystem`), with its war
---fleet if there is one. Each of their ships knows its group (`HomeFleetComponent`).
---
---A ship a group has lost is ordered at the shipyard, one at a time, the largest first, for what the realm sets
---aside for it: the history replaces the ships of its fleet out of its treasury (`CivInvestmentProcess`). Ships of a
---group the realm no longer keeps are the rest of its fleet's.
---
---A ship that comes back to its anchorage damaged is mended there by the base, for its owner's credits
---(`ShipRepair`), until its group sails.
---
---Cost: a pass over the ships of the groups every `tickS`.
---@class HomeFleetSystem
---@overload fun(self: HomeFleetSystem): HomeFleetSystem class internal
---@overload fun(): HomeFleetSystem class external
local HomeFleetSystem = Class("HomeFleetSystem", function(self)
    self.config = Config.game.homeFleets
    self.profiler = QuickProfiler("HomeFleetSystem", false, false)
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    WorldEvents:subscribe("ProjectEnded", function(e) self:onProjectEnded(e) end)
end)

---Forgets what it was about to do, for a new world.
function HomeFleetSystem:clear()
    self.untilTick = 0
end

---Whether a ship is of a home fleet.
---@param ship Entity
---@return boolean
function HomeFleetSystem:has(ship)
    return ship:get(Factions.HomeFleet) ~= nil
end

---The battle group a ship is of, or nil: of a home fleet, by its number, or the one a faction keeps out of its
---defense budget (a `BattleGroup` project), the first.
---@param ship Entity
---@return integer|nil
function HomeFleetSystem:groupOf(ship)
    local member = ship:get(Factions.HomeFleet)
    if member then return member.group end
    local agent = require("Modules.People.Managers.PeopleManager"):commandOf(ship, Economy.EconomyAgent)
    local data = agent and agent.projectId and projects():dataOf(Registry:alive(agent.projectId))
    return data and data.kind == "BattleGroup" and data:isOpen() and 1 or nil
end

---What the history has a faction keep here, or nil.
---@param entry SpawnedFaction
---@return CivHomeFleet|nil
function HomeFleetSystem:homeOf(entry)
    local live = liveHistory()
    local model = live:model()
    if not model or not live.system or not entry.history then return nil end
    local holding = model:holding(model.systems[live.system], entry.history)
    return holding and holding.home
end

---What a battle group of a faction here is called, or nil.
---@param entry SpawnedFaction
---@param group integer
---@return string|nil
function HomeFleetSystem:nameOf(entry, group)
    local home = self:homeOf(entry)
    local id = home and home.groups[group]
    if not id then
        local open = projects():openOf(entry.leader.id, "BattleGroup")[1]
        id = open and projects():dataOf(open).target.group
    end
    return BattleGroups[id or ""] and BattleGroups[id].name
end

---What a ship leads: its battle group's name and ships, "Cruiser group: 1 Cruiser, 1 Corvette, 1 Fighter". Nil for
---one that leads no group.
---@param ship Entity
---@return string|nil words, SpawnedFaction|nil entry, "anchor"|"patrol"|"battle"|nil work
function HomeFleetSystem:briefOf(ship)
    local group = self:groupOf(ship)
    local ownership = group and ship:get(Economy.Ownership)
    local entry = ownership and spawner():factionEntryOf(Registry:alive(ownership:getOwner()))
    if not entry then return nil end
    for _, kept in ipairs(require("Modules.Factions.Systems.AdmiralSystem"):groupsOf(entry)) do
        local name = kept.group == group and self:nameOf(entry, group)
        if name then
            if kept.ids[1] ~= ship.id then return nil, entry, kept.work end
            local order, count = {}, {}
            for _, id in ipairs(kept.ids) do
                local agent = require("Modules.People.Managers.PeopleManager"):commandOf(Registry:alive(id),
                    Economy.EconomyAgent)
                local kind = agent and agent.kind
                if kind and not count[kind] then order[#order + 1] = kind end
                if kind then count[kind] = (count[kind] or 0) + 1 end
            end
            for i, kind in ipairs(order) do
                order[i] = string.format("%d %s%s", count[kind], kind, count[kind] == 1 and "" or "s")
            end
            return name .. ": " .. table.concat(order, ", "), entry, kept.work
        end
    end
    return nil
end

-- What the map says of a group.
local WORK = { anchor = "at anchor", patrol = "on patrol", battle = "against the enemy" }

---The naval bases here: what lies there, by the station's id.
---@return table<integer, string>
function HomeFleetSystem:bases()
    local bases = {}
    for _, entry in ipairs(spawner():getFactions()) do
        local groups, words = require("Modules.Factions.Systems.AdmiralSystem"):groupsOf(entry), {}
        for _, kept in ipairs(groups) do
            local name = self:nameOf(entry, kept.group)
            if name then words[#words + 1] = name .. ", " .. WORK[kept.work] end
        end
        local base = #words > 0 and self:baseOf(entry)
        if base then bases[base.id] = table.concat(words, "; ") end
    end
    return bases
end

---The ships of the home fleets here.
---@return table<integer, { group: integer, kind: string, ship: Entity }[]> By their owner's id, in ship order
function HomeFleetSystem:ships()
    local by = {}
    for ship, member in Registry:view(Factions.HomeFleet) do
        local ownership = ship:get(Economy.Ownership)
        local owner = ownership and ownership:getOwner()
        if owner then
            by[owner] = by[owner] or {}
            table.insert(by[owner], { group = member.group, kind = member.kind, ship = ship })
        end
    end
    for _, list in pairs(by) do table.sort(list, function(a, b) return a.ship.id < b.ship.id end) end
    return by
end

---The ships of the home fleets here by kind, for each faction the history has keep one: none for one whose ships
---are still to come (`CivHomeFleet.awaited`).
---@return table<integer, table<string, integer>> By the history's faction id
function HomeFleetSystem:count()
    local counts, by = {}, self:ships()
    for _, entry in ipairs(spawner():getFactions()) do
        local home = self:homeOf(entry)
        if home and not home.awaited then
            local kinds = {}
            for _, member in ipairs(by[entry.leader.id] or {}) do
                kinds[member.kind] = (kinds[member.kind] or 0) + 1
            end
            counts[entry.history] = kinds
        end
    end
    return counts
end

---A faction's naval base here: its shipyard, else its largest station, or nil with none.
---@param entry SpawnedFaction
---@return Entity|nil
function HomeFleetSystem:baseOf(entry)
    local own = {}
    for _, station in ipairs(entry.stations) do own[station.id] = true end
    local best, most = nil, -1
    for _, station in ipairs(spawner():getStations()) do
        if own[station.entity.id] and Registry:hasEntity(station.entity) then
            local size = station.entity:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
            if station.kind == "Shipyard" then size = size + 1e12 end
            if size > most then best, most = station.entity, size end
        end
    end
    return best
end

---Open space beside a station for a group: on the side farthest from the other stations, past its approaches.
---@param base Entity
---@param slot integer Which of the base's groups it is for
---@return Position at
---@return { x: number, z: number } along Unit length: the way its line runs
function HomeFleetSystem:berth(base, slot)
    local body = base:get(Physics.RigidBody):getRigidBody()
    local at, radius = EntityPosition.Get(base), body:getBoundingRadius()
    local off = radius * self.config.berthRadii + ScaleConfig:toGameUnits(self.config.berthOffM, "starSystem")
    local best, room = nil, -1
    for i = 0, 7 do
        local angle = i * math.pi / 4
        local x, z, near = math.cos(angle), math.sin(angle), math.huge
        local p = Position(at.x + x * off, at.y, at.z + z * off)
        for _, station in ipairs(spawner():getStations()) do
            if station.entity.id ~= base.id and Registry:hasEntity(station.entity) then
                near = math.min(near, EntityPosition.Get(station.entity):distance(p))
            end
        end
        if near > room then best, room = { x = x, z = z }, near end
    end
    local lift = ScaleConfig:toGameUnits(self.config.groupGapM, "starSystem") * (slot - 1)
    return Position(at.x + best.x * off, at.y + radius + lift, at.z + best.z * off), { x = -best.z, z = best.x }
end

---Where each ship of a group lies: in a line beside its base, each a hull's own width from the next.
---@param base Entity
---@param slot integer
---@param ships Entity[] In their order in the line
---@return Position[]
function HomeFleetSystem:line(base, slot, ships)
    local at, along = self:berth(base, slot)
    local places, edge = {}, 0
    for i, ship in ipairs(ships) do
        local room = ship:get(Physics.RigidBody):getRigidBody():getBoundingRadius() * (1 + self.config.gapRadii)
        local middle = i == 1 and 0 or edge + room
        edge = middle + room
        places[i] = Position(at.x + along.x * middle, at.y, at.z + along.z * middle)
    end
    return places
end

---The berths of a group's ships, as orders to hold there; at anchor they pick no fight.
---@param base Entity
---@param slot integer
---@param ids integer[] The ships, in the order they came
---@return table<integer, { at: Position, by: Entity, holdFire: boolean }> By ship id
function HomeFleetSystem:berths(base, slot, ids)
    local ships, holds = {}, {}
    for _, id in ipairs(ids) do ships[#ships + 1] = Registry:alive(id) end
    for i, at in ipairs(self:line(base, slot, ships)) do
        holds[ships[i].id] = { at = at, by = base, holdFire = true }
    end
    return holds
end

---Builds the ships of a planned faction's groups in lines beside its base, each a hull's own width from the next.
---@param entry SpawnedFaction
---@param groups { id: string, slot: integer, ships: { kind: string, seed: integer }[] }[]
---@param pause fun() Called after each ship
function HomeFleetSystem:settle(entry, groups, pause)
    local base = self:baseOf(entry)
    if not base then return end
    entry.homeShips = entry.homeShips or {}
    for _, group in ipairs(groups) do
        local at, ships = self:berth(base, group.slot), {}
        for _, planned in ipairs(group.ships) do
            local ship = spawner():spawnAgent({ kind = planned.kind, owner = entry.leader, seed = planned.seed,
                position = at, awaitsOrders = true })
            ships[#ships + 1] = ship
            local places = self:line(base, group.slot, ships)
            ship:get(Physics.RigidBody):getRigidBody():setPos(places[#places])
            ship:add(Factions.HomeFleet(group.slot, planned.kind))
            entry.homeShips[#entry.homeShips + 1] = ship
            pause()
        end
    end
end

---Hands the groups just built to their factions' admirals.
function HomeFleetSystem:enter()
    local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
    for _, entry in ipairs(spawner():getFactions()) do
        if entry.homeShips then
            AdmiralSystem:join(entry, entry.homeShips)
            entry.homeShips = nil
        end
    end
end

---A ship built for a group joins it.
---@param ship Entity
---@param owner Entity The faction's leader
---@param group integer
---@param kind string
function HomeFleetSystem:enlist(ship, owner, group, kind)
    local entry = spawner():factionEntryOf(owner)
    if not entry then return end
    local home = self:homeOf(entry)
    if home then home.chest = nil end
    ship:add(Factions.HomeFleet(group, kind))
    require("Modules.Factions.Systems.AdmiralSystem"):join(entry, { ship })
end

---Compares a faction's groups with what the history has it keep: ships over it go back to the rest of the fleet.
---@param home CivHomeFleet|nil
---@param members { group: integer, kind: string, ship: Entity }[]
---@return { group: integer, kind: string }|nil short The largest ship a group is short of, of the first such group
local function compare(home, members)
    local have = {}
    for _, member in ipairs(members) do
        local def = home and BattleGroups[home.groups[member.group] or ""]
        local key, most = member.group .. member.kind, 0
        for _, ships in ipairs(def and def.ships or {}) do
            if ships.kind == member.kind then most = ships.count end
        end
        if (have[key] or 0) < most then
            have[key] = (have[key] or 0) + 1
        else
            member.ship:remove(Factions.HomeFleet)
        end
    end
    for i, id in ipairs(home and home.groups or {}) do
        for _, ships in ipairs(BattleGroups[id].ships) do
            if (have[i .. ships.kind] or 0) < ships.count then return { group = i, kind = ships.kind } end
        end
    end
    return nil
end

---Orders a ship for a group at the shipyard, with the money the realm sets aside for it. Not while one is on order;
---one that could not be built leaves its money for the next (`CivHomeFleet.chest`).
---@param entry SpawnedFaction
---@param home CivHomeFleet
---@param short { group: integer, kind: string }
function HomeFleetSystem:order(entry, home, short)
    local ProjectManager = projects()
    for _, project in ipairs(ProjectManager:openOf(entry.leader.id, "BuildShip")) do
        if ProjectManager:dataOf(project).target.homeGroup then return end
    end
    local price = require("Modules.Projects.Managers.ProjectMethods").shipEstimate(short.kind)
    if not price then return end
    local budget = math.ceil(price * self.config.budgetFactor)
    if budget > (home.chest or 0) then
        AccountManager:deposit(AccountManager:accountOf(entry.leader), budget - (home.chest or 0), "war")
        home.chest = budget
    end
    ProjectManager:create({ kind = "BuildShip", ownerId = entry.leader.id, fundFromOwner = true,
        budget = budget, target = { role = short.kind, homeGroup = short.group },
        failIf = { "After", time = require("Modules.Economy.Systems").Marketplace:now() + self.config.orderS } })
end

---What a project and the ones under it have paid out.
---@param project Entity|nil
---@return number
local function spentOn(project)
    local data = projects():dataOf(project)
    local spent = data and data.spent or 0
    for _, id in ipairs(data and data.children or {}) do spent = spent + spentOn(Registry:alive(id)) end
    return spent
end

---An order that came to nothing leaves for the next what it has not paid out for parts.
---@param e { project: Entity, status: string }
function HomeFleetSystem:onProjectEnded(e)
    local data = projects():dataOf(e.project)
    if e.status == "done" or not data or not data.target.homeGroup then return end
    local owner = Registry:alive(data.ownerId)
    local entry = owner and spawner():factionEntryOf(owner)
    local home = entry and self:homeOf(entry)
    if home and home.chest then home.chest = math.max(0, home.chest - spentOn(e.project)) end
end

---Has the groups at anchor by a faction's base mended there, and ends the work on ships that sail.
---@param entry SpawnedFaction
function HomeFleetSystem:mend(entry)
    local base = self:baseOf(entry)
    if not base then return end
    local radius = base:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
    local reach = 2 * (radius * self.config.berthRadii + ScaleConfig:toGameUnits(self.config.berthOffM, "starSystem"))
    local at = EntityPosition.Get(base)
    for _, group in ipairs(require("Modules.Factions.Systems.AdmiralSystem"):groupsOf(entry)) do
        for _, id in ipairs(group.ids) do
            local ship = Registry:alive(id)
            local lies = ship and group.work == "anchor" and EntityPosition.Get(ship):distance(at) <= reach
            if lies and ShipRepair:wanted(ship, base) then
                ShipRepair:begin(ship, base)
            elseif ship and not lies and ShipRepair:isAnchored(ship) then
                ShipRepair:stop(ship)
            end
        end
    end
end

function HomeFleetSystem:tick()
    for _, entry in ipairs(spawner():getFactions()) do self:mend(entry) end
    local by, live = self:ships(), liveHistory()
    if not live.system or live:yearUnderWay() then return end
    for _, entry in ipairs(spawner():getFactions()) do
        local home = self:homeOf(entry)
        local short = compare(home, by[entry.leader.id] or {})
        if short and home and not home.awaited and self:baseOf(entry) then self:order(entry, home, short) end
        by[entry.leader.id] = nil
    end
    -- One that changed hands is of no home fleet any more.
    for _, members in pairs(by) do compare(nil, members) end
end

---@param e EventData
function HomeFleetSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.config.tickS
    self.profiler:start()
    self:tick()
    self.profiler:stop()
end

return HomeFleetSystem()

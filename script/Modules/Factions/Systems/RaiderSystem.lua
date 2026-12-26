local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.RaiderConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

-- Design: doc/script/factions.md ("Raiders")

---@class RaidPlace A place raiders lie in wait at, where ships slow down
---@field id integer A station's or a gate's entity id, or an ore field's (below 0)
---@field x number
---@field y number
---@field z number
---@field worth number What goes on there: the ships at work round it, less for the guards near it

---Where marauders' raiders live, and the places they lie in wait at.
---
---- **Home** is the nearest station of their own faction: a den, or a pirate realm's stations. Its captains go
---  there after a raid and dock as far as it has ports (`EconomyAgentSystem`); the others wait `holdM` off it.
---- **Places** (`places`): over the ore fields, on the gates' axes and at the ends of the lanes, a little off
---  each station. A ship under its travel drive can't be stopped, so a raider waits where it comes out of it.
---  The list is made again every `placesS`, for all raiders at once, and the captains choose from it as they
---  think (`JobPlanner`).
---- **Defence**: a hit on a home, or on one of its ships beside it, brings out the raiders that rest there,
---  until `defendS` after the last hit.
---@class RaiderSystem
---@overload fun(self: RaiderSystem): RaiderSystem class internal
---@overload fun(): RaiderSystem class external
local RaiderSystem = Class("RaiderSystem", function(self)
    self.reach = ScaleConfig:toGameUnits(Config.reachM, "starSystem")
    self:clear()
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end)

---Forgets the system (its scene goes).
function RaiderSystem:clear()
    ---@type RaidPlace[]|nil
    self.list = nil
    ---@type number|nil When the list was made
    self.listedAt = nil
    ---@type table<integer, number> Home id -> when its raiders were last called out
    self.calledAt = {}
end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---Whether a ship raids: a marauder's, armed.
---@param ship Entity
---@return boolean
function RaiderSystem:isRaider(ship)
    return ship:get(ConstructComponents.WeaponControl) ~= nil
        and FactionManager:isMarauders(FactionManager:factionOf(ship))
end

---Whether a station is a home of the marauders' of `faction`.
---@param station Entity
---@param faction Entity|nil
---@return boolean
local function isHome(station, faction)
    local own = FactionManager:factionOf(station)
    return own ~= nil and faction ~= nil and own.id == faction.id
end

---@param station Entity
---@param ship Entity
---@return boolean
function RaiderSystem:isHomeOf(station, ship)
    return self:isRaider(ship) and isHome(station, FactionManager:factionOf(ship))
end

---A raider's home: the nearest station of its faction, or nil without one.
---@param ship Entity
---@return Entity|nil
function RaiderSystem:homeOf(ship)
    local faction, at = FactionManager:factionOf(ship), EntityPosition.Get(ship)
    local home, nearest = nil, math.huge
    for station in Registry:view(Economy.Marketplace) do
        if isHome(station, faction) then
            local d = at:distance(EntityPosition.Get(station))
            if d < nearest or (d == nearest and station.id < home.id) then home, nearest = station, d end
        end
    end
    return home
end

---Whether a ship is in port at a station of its own faction.
---@param ship Entity
---@return boolean
function RaiderSystem:inHomePort(ship)
    if DockingSystem:phaseOf(ship) ~= Enums.DockingPhase.Docked then return false end
    local station = Registry:alive(ship:get(require("Modules.Docking.Components").Docking):getStation())
    return station ~= nil and isHome(station, FactionManager:factionOf(ship))
end

-- The golden angle, which spreads ships round a place by their ids.
local SPREAD = math.pi * (3 - math.sqrt(5))

---How far a ship is from a station's hull, in game units.
---@param ship Entity
---@param station Entity
---@return number
local function gapTo(ship, station)
    local radius = station:get(PhysicsComponents.RigidBody):getRigidBody():getBoundingRadius()
    return EntityPosition.Get(ship):distance(EntityPosition.Get(station)) - radius
end

---Where a ship without a port waits beside its home, in the home's radii off its middle.
---@param ship Entity
---@param home Entity
---@return ApproachOffset offsetRadii
function RaiderSystem:holdOffset(ship, home)
    local body = home:get(PhysicsComponents.RigidBody):getRigidBody()
    local radius = body:getBoundingRadius()
    local k = 1 + units(Config.holdM) / math.max(radius, 1e-9)
    local angle = (ship.id % 1024) * SPREAD
    return { right = math.cos(angle) * k, up = 0.2 * k, forward = math.sin(angle) * k }
end

-- Places -----------------------------------------------------------------------------------------------

---The places there are, by what stays put: none is worth anything yet.
---@return RaidPlace[]
local function findPlaces()
    local places = {}
    local function add(id, x, y, z) places[#places + 1] = { id = id, x = x, y = y, z = z, worth = 0 } end
    for index, field in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
        local c = field.centre
        add(-index, c[1], c[2] + units(Config.fieldM), c[3])
    end
    local GateManager = require("Modules.Travel.Managers.GateManager")
    for gate in Registry:view(require("Modules.Travel.Components").Gate) do
        local _, radius = GateManager:mouthOf(gate)
        local at = GateManager:pointOnAxis(gate, units(Config.gateM) / math.max(radius, 1e-9))
        add(gate.id, at.x, at.y, at.z)
    end
    local stations = {}
    for station in Registry:view(Economy.Marketplace) do
        if not FactionManager:isMarauders(FactionManager:factionOf(station)) then
            stations[#stations + 1] = { id = station.id, at = EntityPosition.Get(station) }
        end
    end
    table.sort(stations, function(a, b) return a.id < b.id end)
    for i, station in ipairs(stations) do
        local at, to = station.at, stations[i % #stations + 1].at
        local dx, dy, dz = to.x - at.x, to.y - at.y, to.z - at.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if d < 1e-9 then dx, dy, dz, d = 0, 1, 0, 1 end
        local k = units(Config.laneEndM) / d
        add(station.id, at.x + dx * k, at.y + dy * k, at.z + dz * k)
    end
    table.sort(places, function(a, b) return a.id < b.id end)
    return places
end

---Counts what goes on at each place: a ship at work counts at the places its job takes it to, one without a
---job where it is, each at the nearest place within reach; then the guards near it.
---@param places RaidPlace[]
local function weigh(places)
    local reach2 = units(Config.reachM) ^ 2
    local function count(at)
        local best, nearest = nil, reach2
        for _, place in ipairs(places) do
            local dx, dy, dz = place.x - at.x, place.y - at.y, place.z - at.z
            local d2 = dx * dx + dy * dy + dz * dz
            if d2 < nearest then best, nearest = place, d2 end
        end
        if best then best.worth = best.worth + 1 end
    end
    local ships = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do ships[#ships + 1] = { commander, agent } end
    for i, entry in ipairs(ships) do
        if i % 32 == 0 then FrameScheduler:checkpoint() end
        local ship = Registry:hasEntity(entry[1]) and PeopleManager:postOf(entry[1])
        if ship and Registry:hasEntity(ship) and not ship:get(ConstructComponents.WeaponControl) then
            local job = entry[2].job
            local from, to = job and Registry:alive(job.source), job and Registry:alive(job.destination)
            if from then count(EntityPosition.Get(from)) end
            if to then count(EntityPosition.Get(to)) end
            if not from and not to then count(EntityPosition.Get(ship)) end
        end
    end
    local guards2 = units(Config.guardsM) ^ 2
    local guards = {}
    for ship, combat in Registry:view(Factions.CombatAgent) do
        if combat.task ~= Enums.CombatTask.Raid and not FactionManager:isMarauders(FactionManager:factionOf(ship)) then
            guards[#guards + 1] = EntityPosition.Get(ship)
        end
    end
    for _, place in ipairs(places) do
        local near = 0
        for _, at in ipairs(guards) do
            local dx, dy, dz = place.x - at.x, place.y - at.y, place.z - at.z
            if dx * dx + dy * dy + dz * dz < guards2 then near = near + 1 end
        end
        place.worth = (Config.quiet + place.worth) / (1 + near)
    end
end

---The places raiders lie in wait at, made again once they are `placesS` old. Within a scheduler's task it
---spreads that over frames.
---@return RaidPlace[]
function RaiderSystem:places()
    local now = MarketplaceSystem:now()
    -- A loaded world's clock may be behind the last one's: that is due too.
    if self.list and now >= self.listedAt and now - self.listedAt < Config.placesS then return self.list end
    local places = findPlaces()
    weigh(places)
    self.list, self.listedAt = places, now
    return places
end

---The places a raider may choose now: while the guided start has not yet led the player to their first fight,
---none that has the player's ship in reach.
---@return RaidPlace[]
function RaiderSystem:openPlaces()
    local places = self:places()
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not flown or not require("Modules.Missions.Sources.GuideMissions").isAhead("GuideFight") then return places end
    local at, reach2 = EntityPosition.Get(flown), self.reach ^ 2
    local open = {}
    for _, place in ipairs(places) do
        local dx, dy, dz = place.x - at.x, place.y - at.y, place.z - at.z
        if dx * dx + dy * dy + dz * dz > reach2 then open[#open + 1] = place end
    end
    return open
end

---@param id integer|nil
---@return RaidPlace|nil
function RaiderSystem:place(id)
    for _, place in ipairs(id and self:places() or {}) do
        if place.id == id then return place end
    end
    return nil
end

---The place a point belongs to, or nil: the nearest one, if the point is on the circle flown there.
---@param at Position
---@return RaidPlace|nil
function RaiderSystem:placeAt(at)
    local best, nearest = nil, units(Config.arrivedM)
    for _, place in ipairs(self:places()) do
        local d = at:distance(Position(place.x, place.y, place.z))
        if d < nearest then best, nearest = place, d end
    end
    return best
end

-- Defence ----------------------------------------------------------------------------------------------

---The home a hit is an attack on: the marauders' station that was hit, or the one the ship of theirs that was
---hit is beside; nil for any other.
---@param victim Entity
---@return Entity|nil
function RaiderSystem:homeHit(victim)
    if not FactionManager:isMarauders(FactionManager:factionOf(victim)) then return nil end
    if victim:get(Economy.Marketplace) then return victim end
    if not victim:get(Economy.Ownership) or not victim:get(PhysicsComponents.RigidBody) then return nil end
    local home = self:homeOf(victim)
    if not home or gapTo(victim, home) > units(Config.defendM) then
        return nil
    end
    return home
end

---@param victim Entity
---@param source Entity|nil
function RaiderSystem:onHit(victim, source)
    if not source or not Registry:hasEntity(source) then return end
    local attacker = require("Modules.Factions.Systems.SelfDefenceSystem").launcherOf(source)
    local hit = DamageEvents:rootOf(victim)
    if not attacker or not hit or attacker.id == hit.id or FactionManager:inTruce(attacker.id) then return end
    local home = self:homeHit(hit)
    if not home or isHome(attacker, FactionManager:factionOf(home)) then return end
    local now = MarketplaceSystem:now()
    local called = self.calledAt[home.id]
    if called and now >= called and now - called < 2 then return end
    self.calledAt[home.id] = now
    self:callOut(home, attacker, now)
end

---Brings out the raiders that rest at a home, against whoever attacks it: each guards it until `defendS` from
---now, or from the next call. An attacker their guns would leave alone (the ship an independent player flies)
---is theirs to fire at from then on.
---@param home Entity
---@param attacker Entity
---@param now number
function RaiderSystem:callOut(home, attacker, now)
    local EconomyAgentSystem = require("Modules.Economy.Systems.EconomyAgentSystem")
    local faction = FactionManager:factionOf(home)
    local crews = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local ship = not agent.command and PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and isHome(ship, faction) and self:isRaider(ship) then
            crews[#crews + 1] = { ship = ship, agent = agent }
        end
    end
    table.sort(crews, function(a, b) return a.ship.id < b.ship.id end)
    local reach, foreign = units(Config.defendM), not FactionManager:engages(faction, attacker)
    for _, crew in ipairs(crews) do
        local ship, agent = crew.ship, crew.agent
        if gapTo(ship, home) <= reach
            and EconomyAgentSystem:defend(ship, agent, home, now, Config.defendS) and foreign then
            require("Modules.Factions.Systems.SelfDefenceSystem"):assail(ship, attacker, now)
        end
    end
end

return RaiderSystem()

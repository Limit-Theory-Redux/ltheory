local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.StationRaidConfig")
local ConvoyConfig = require("Config.Economy.ConvoyConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PhysicsComponents = require("Modules.Physics.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local StationRaids = require("Modules.Factions.Managers.StationRaids")
local SelfDefenceSystem = require("Modules.Factions.Systems.SelfDefenceSystem")
local CargoList = require("Shared.Helpers.CargoList")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/factions.md ("Raids on stations")

local function AgentCommands() return require("Modules.Economy.Managers.AgentCommands") end
local function CombatAgentSystem() return require("Modules.Factions.Systems.CombatAgentSystem") end
local function ConvoyRaiders() return require("Modules.Convoys.Managers.ConvoyRaiders") end
local function SpawnerSystem() return require("Modules.Spawning.Systems.SpawnerSystem") end

---Raids on stations: marauders hold a station up for part of its goods and leave. They never shoot at the station,
---and no raid destroys one. One raid is under way in the system at most, in these stages:
---
--- - `gather`: a band's ships fly to a place off the station, out of its guns' reach.
--- - `holdup`: they lie there. The station's guards go out to them, and whoever else fights them is fought. Once
---   nobody has stood up to them for `holdS`, the station gives in.
--- - `load`: its guns fall silent, and they come in and load. A fight near them ends that, and so does a hit on the
---   station by anyone but them (`onHit`): its guns fire again, and they are back at `holdup`.
--- - `leave`: they have what they asked for, and `leaveS` to get away; a hit on the station ends that too.
---
---It is beaten off when too few raiders are left, or when more ships stand against them than they are.
---
---Which station it is: while none is under way, one station is weighed every `weighS`, by the loot times the odds
---against its guards, as chiefs weigh convoys (`ConvoyRaiders.choose`); once all were, the raid worth most sets out.
---@class StationRaidSystem
---@overload fun(self: StationRaidSystem): StationRaidSystem class internal
---@overload fun(): StationRaidSystem class external
local StationRaidSystem = Class("StationRaidSystem", function(self)
    self.profiler = QuickProfiler("StationRaidSystem", false, false)
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end)

---@alias StationRaidStage "gather"|"holdup"|"load"|"leave"

---@class StationRaid
---@field station integer
---@field band integer The raiders' faction
---@field stage StationRaidStage
---@field since number When the stage began, economy seconds
---@field begunAt number|nil When the hold-up began
---@field heldAt number|nil When somebody last stood up to them
---@field hitAt number|nil When anyone but them last hit the station
---@field ships StationRaider[]
---@field gone { ship: integer }[] Those let go since: they still leave the station alone
---@field places { x: number, y: number, z: number }[] Where each lies
---@field took { item: integer, count: integer }[]|nil What is loaded, once something is
---@field loot { item: integer, count: integer }[]|nil What the station gives them, less what is loaded
---@field units integer Loaded so far
---@field worth number
---@field by integer|nil Who hit one of them last

---@class StationRaider
---@field ship integer
---@field slot integer Its place
---@field orderedAt number|nil When it got the order it flies for the raid

---Forgets the raid under way, for a new world. A station that outlives it fights again.
function StationRaidSystem:clear()
    if self.raid then self:standDown(self.raid) end
    ---@type StationRaid|nil
    self.raid = nil
    ---@type number|nil When stations are weighed again
    self.nextAt = nil
    ---@type { bands: RaiderBand[], stations: Entity[], index: integer, best: table|nil }|nil
    self.sweep = nil
    self.untilTick = 0
end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---@param station Entity
---@return SpawnedStation|nil
local function entryOf(station)
    for _, entry in ipairs(SpawnerSystem():getStations()) do
        if entry.entity.id == station.id then return entry end
    end
    return nil
end

---@param station Entity
---@return number radius In game units
local function radiusOf(station)
    return station:get(PhysicsComponents.RigidBody):getRigidBody():getBoundingRadius()
end

---@param entity Entity|nil
---@return boolean
local function lives(entity)
    if not entity or not Registry:hasEntity(entity) then return false end
    local health = entity:get(CoreComponents.Health)
    return not (health and health:isDestroyed())
end

---What a raider's weapons leave alone: the station it holds up, or nothing.
---@param ship Entity
---@param stationId integer|nil
local function spare(ship, stationId)
    local control = ship:get(Constructs.WeaponControl)
    if control then control:setSpared(stationId) end
end

-- Choosing -------------------------------------------------------------------------------------------

---The bands in the system, with their ships that are fit for a raid: whole, and with half their hold free.
---@param accepts (fun(band: Entity): boolean)|nil Which bands; all without it
---@return RaiderBand[]
local function bandsReady(accepts)
    local bands = {}
    for _, band in ipairs(ConvoyRaiders().freeBands(accepts)) do
        local ships = {}
        for _, ship in ipairs(band.ships) do
            local hold = ship:get(Economy.Inventory)
            if lives(ship) and hold and InventoryManager:getFreeMass(hold) >= (hold:getCapacity() or 0) / 2
                and not require("Modules.Factions.Systems.CombatTacticsSystem"):isSpent(ship) then
                ships[#ships + 1] = ship
            end
        end
        if #ships >= ConvoyConfig.raidersLeast then bands[#bands + 1] = { faction = band.faction, ships = ships } end
    end
    return bands
end

---What a band would make of a raid on a station.
---@param band RaiderBand
---@param station Entity
---@param guards integer
---@return integer count The ships it sends, 0: none
---@return number score The loot times the odds
local function weighFor(band, station, guards)
    local own, owner = band.faction, FactionManager:factionOf(station)
    if not FactionManager:isHostile(own, owner)
        or require("Modules.Factions.Systems.PirateRealmSystem"):spares(own, station) then
        return 0, 0
    end
    -- As many go as it takes to win and to carry it all.
    local _, all, mass = StationRaids.lootOf(station, math.huge)
    if all <= 0 then return 0, 0 end
    local ships, room = 0, 0
    for i = 1, math.min(#band.ships, ConvoyConfig.raidersMost) do
        if i > guards + 2 and room >= mass then break end
        local hold = Registry:hasEntity(band.ships[i]) and band.ships[i]:get(Economy.Inventory)
        if hold then room = room + InventoryManager:getFreeMass(hold) end
        ships = i
    end
    local _, worth = StationRaids.lootOf(station, room)
    return ConvoyRaiders().choose(ConvoyRaiders().boldnessOf(own), #band.ships, guards, worth, ships)
end

---Weighs the next station, and has the raid worth most set out once all were weighed.
---@param now number
function StationRaidSystem:weigh(now)
    local sweep = self.sweep
    if not sweep then
        -- The player's first fight is the guide's.
        if require("Modules.Missions.Sources.GuideMissions").isAhead("GuideFight") then return end
        local bands, stations = bandsReady(), {}
        if #bands == 0 then return end
        for _, entry in ipairs(SpawnerSystem():getStations()) do
            local station = entry.entity
            if lives(station) and StationRaids.mayRaid(station, now) then stations[#stations + 1] = station end
        end
        self.sweep = { bands = bands, stations = stations, index = 0 }
        return
    end
    sweep.index = sweep.index + 1
    local station = sweep.stations[sweep.index]
    if not station then
        self.sweep = nil
        if sweep.best then self:begin(sweep.best.station, sweep.best.band, now) end
        return
    end
    if not lives(station) then return end
    local guards = #StationRaids.guardsOf(station)
    for _, band in ipairs(sweep.bands) do
        local ships, score = weighFor(band, station, guards)
        if ships > 0 and (not sweep.best or score > sweep.best.score) then
            sweep.best = { station = station, band = band.faction, score = score }
        end
    end
end

-- The ways off a station that are tried for a place, in turns from the one the raiders come from.
local TURNS = { 0, 0.125, -0.125, 0.25, -0.25, 0.375, -0.375, 0.5 }

---Where raiders lie off a station: on the side they come from when it is clear there, out of the reach of its guns
---and of other stations.
---@param station Entity
---@param from Position
---@return Position|nil
local function placeOff(station, from)
    local isClear = require("Modules.Construction.Managers.ConstructionSites").isClear
    local at, entry = EntityPosition.Get(station), entryOf(station)
    local reach = entry and entry.battery and entry.battery.longestRange or 0
    local off = radiusOf(station) + math.max(units(Config.offM), reach * Config.beyondGuns)
    local angle = math.atan2(from.z - at.z, from.x - at.x)
    for _, turn in ipairs(TURNS) do
        local a = angle + turn * 2 * math.pi
        local place = Position(at.x + math.cos(a) * off, at.y, at.z + math.sin(a) * off)
        local clear = isClear(place, units(Config.apartM), Config.clearM, station)
        for _, other in ipairs(clear and SpawnerSystem():getStations() or {}) do
            clear = clear and (other.entity.id == station.id or not lives(other.entity)
                or EntityPosition.Get(other.entity):distance(place) >= radiusOf(other.entity) + units(Config.offM))
        end
        if clear then return place end
    end
    return nil
end

---Has a band's ships set out for a station.
---@param station Entity
---@param band Entity
---@param now number
---@return StationRaid|nil
function StationRaidSystem:begin(station, band, now)
    if not lives(station) or not lives(band) or not StationRaids.mayRaid(station, now) then return nil end
    local found = bandsReady(function(own) return own.id == band.id end)[1]
    if not found then return nil end
    -- The nearest go.
    local at, free = EntityPosition.Get(station), {}
    for i, ship in ipairs(found.ships) do free[i] = { ship = ship, d = EntityPosition.Get(ship):distance(at) } end
    table.sort(free, function(a, b)
        if a.d ~= b.d then return a.d < b.d end
        return a.ship.id < b.ship.id
    end)
    local ships = {}
    for i, f in ipairs(free) do ships[i] = f.ship end
    local guards = #StationRaids.guardsOf(station)
    local count = weighFor({ faction = band, ships = ships }, station, guards)
    local place = count > 0 and placeOff(station, EntityPosition.Get(ships[1]))
    if not place then return nil end
    ---@type StationRaid
    local raid = { station = station.id, band = band.id, stage = "gather", since = now, ships = {}, places = {},
        gone = {}, units = 0, worth = 0 }
    -- Beside each other, across the way to the station.
    local dx, dz = place.x - at.x, place.z - at.z
    local length = math.max(math.sqrt(dx * dx + dz * dz), 1e-9)
    for i = 1, count do
        local k = units(Config.apartM) * (i - (count + 1) / 2) / length
        raid.places[i] = { x = place.x - dz * k, y = place.y, z = place.z + dx * k }
        raid.ships[i] = { ship = ships[i].id, slot = i }
    end
    self.raid = raid
    station:get(Constructs.SpaceStation).raidedAt = now
    for _, raider in ipairs(raid.ships) do
        self:sendOut(raid, raider)
        spare(Registry:alive(raider.ship), raid.station)
    end
    Log.Info("[StationRaid] %d raiders of %s set out for %s (%d guards)", count, tostring(band), tostring(station),
        guards)
    return raid
end

-- The raiders ----------------------------------------------------------------------------------------

---@param ship Entity
---@param raider StationRaider
---@param at Position
---@param holdFire boolean|nil
local function send(ship, raider, at, holdFire)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    AgentCommands():issue(ship, agent, "hold", nil, nil, { at = at, holdFire = holdFire })
    raider.orderedAt = agent.commandIssuedAt
end

---Sends a raider to its place off the station, where it fights whoever comes armed.
---@param raid StationRaid
---@param raider StationRaider
function StationRaidSystem:sendOut(raid, raider)
    local place = raid.places[raider.slot]
    send(Registry:alive(raider.ship), raider, Position(place.x, place.y, place.z))
end

---Sends a raider in to load, holding its fire: on its own side of the station.
---@param raid StationRaid
---@param raider StationRaider
---@param station Entity
function StationRaidSystem:sendIn(raid, raider, station)
    local at, place = EntityPosition.Get(station), raid.places[raider.slot]
    local dx, dy, dz = place.x - at.x, place.y - at.y, place.z - at.z
    local k = (radiusOf(station) + units(Config.loadM)) / math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    -- As far apart there as where they lay.
    local mid = raid.places[math.ceil(#raid.places / 2)]
    send(Registry:alive(raider.ship), raider, Position(at.x + (mid.x - at.x) * k + place.x - mid.x,
        at.y + dy * k, at.z + (mid.z - at.z) * k + place.z - mid.z), true)
end

---Lets a raider go home, if it has one. Until the raid is over it leaves the station alone (`standDown`).
---@param raid StationRaid
---@param ship Entity
local function release(raid, ship)
    raid.gone[#raid.gone + 1] = { ship = ship.id }
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent then return end
    if agent.command then AgentCommands():lift(ship, agent) end
    agent.homeward = require("Modules.Factions.Systems.RaiderSystem"):homeOf(ship) ~= nil or nil
end

---The raiders still at it: those that live and fly the raid's order. One too damaged to fight goes home.
---@param raid StationRaid
---@return { ship: Entity, raider: StationRaider }[]
function StationRaidSystem:muster(raid)
    local left, list = {}, {}
    for _, raider in ipairs(raid.ships) do
        local ship = Registry:alive(raider.ship)
        local agent = lives(ship) and PeopleManager:commandOf(ship, Economy.EconomyAgent)
        if agent and agent.command == "hold" and agent.commandIssuedAt == raider.orderedAt then
            if require("Modules.Factions.Systems.CombatTacticsSystem"):isSpent(ship) then
                release(raid, ship)
            else
                left[#left + 1], list[#list + 1] = raider, { ship = ship, raider = raider }
                -- A raid is a hold-up: only armed ships are shot at.
                local combat = ship:get(Factions.CombatAgent)
                if combat then combat.armedOnly = true end
                spare(ship, raid.station)
            end
        elseif ship then
            -- It has another order now.
            spare(ship, nil)
        end
    end
    raid.ships = left
    return list
end

---Whether a raider is at a place.
---@param ship Entity
---@param place { x: number, y: number, z: number }
---@param metres number
---@return boolean
local function isAt(ship, place, metres)
    return EntityPosition.Get(ship):distance(Position(place.x, place.y, place.z)) <= units(metres)
end

---Has the station's guards go for the raiders, each for one, until it is down.
---@param station Entity
---@param raiders { ship: Entity }[]
---@return integer guards
local function rouse(station, raiders)
    local guards = StationRaids.guardsOf(station)
    for i, guard in ipairs(guards) do
        local combat = guard:get(Factions.CombatAgent)
        if combat and not lives(Registry:alive(combat.forcedTarget)) then
            combat.forcedTarget = raiders[(i - 1) % #raiders + 1].ship.id
        end
    end
    return #guards
end

---Whether the station's guns and drones fight, or are still while raiders load.
---@param station Entity
---@param fight boolean
local function setGuns(station, fight)
    local entry, bay = entryOf(station), station:get(Drones.DroneBay)
    if entry and entry.battery and entry.battery:isAIActive() ~= fight then entry.battery:setAIActive(fight) end
    if bay then bay.still = not fight or nil end
end

---The station fights again, and those who raided it may fire at it as at any other.
---@param raid StationRaid
function StationRaidSystem:standDown(raid)
    for _, list in ipairs({ raid.ships, raid.gone }) do
        for _, raider in ipairs(list) do
            local ship = Registry:alive(raider.ship)
            if ship then spare(ship, nil) end
        end
    end
    local station = Registry:alive(raid.station)
    if lives(station) then setGuns(station, true) end
end

-- While it lasts -------------------------------------------------------------------------------------

---@param raid StationRaid
---@param stage StationRaidStage
---@param now number
local function enter(raid, stage, now)
    raid.stage, raid.since = stage, now
end

---A raid's step.
---@param raid StationRaid
---@param now number
function StationRaidSystem:step(raid, now)
    local station = Registry:alive(raid.station)
    if not lives(station) or not station:get(Economy.Inventory) then return self:finish(raid, "givenUp", now) end
    for _, raider in ipairs(raid.gone) do
        local ship = Registry:alive(raider.ship)
        if ship then spare(ship, raid.station) end
    end
    if raid.stage == "leave" then
        if now - raid.since < Config.leaveS and not self:isHit(raid) then return setGuns(station, false) end
        return self:finish(raid, raid.units > 0 and "robbed" or "givenUp", now)
    end
    local raiders = self:muster(raid)
    if raid.stage == "load" then return self:loading(raid, station, raiders, now) end
    if #raiders < ConvoyConfig.raidersLeast then return self:finish(raid, "beatenOff", now) end
    if raid.stage == "gather" then return self:gathering(raid, station, raiders, now) end
    self:holdingUp(raid, station, raiders, now)
end

---Whether anyone but the raiders has hit the station since the stage began.
---@param raid StationRaid
---@return boolean
function StationRaidSystem:isHit(raid)
    return raid.hitAt ~= nil and raid.hitAt >= raid.since
end

---They are on their way; the hold-up begins once they are there, or as many as came in time.
---@param raid StationRaid
---@param station Entity
---@param raiders { ship: Entity, raider: StationRaider }[]
---@param now number
function StationRaidSystem:gathering(raid, station, raiders, now)
    local there = {}
    for _, r in ipairs(raiders) do
        if isAt(r.ship, raid.places[r.raider.slot], Config.thereM) then there[#there + 1] = r end
    end
    local late = now - raid.since >= Config.gatherMostS
    if #there < #raiders and not late then return end
    if #there < ConvoyConfig.raidersLeast then return self:finish(raid, "givenUp", now) end
    enter(raid, "holdup", now)
    raid.begunAt, raid.heldAt = now, now
    -- Word of it reaches the station's faction: it feels the danger, and hires guards.
    require("Modules.Factions.Systems.ThreatSystem"):reportRaid(station, there[1].ship)
    WorldEvents:report("StationRaidBegun", { station = station, by = there[1].ship, ships = #raiders })
    Log.Info("[StationRaid] %d raiders hold up %s", #raiders, tostring(station))
end

---Whoever stands up to them near where they are: how many, and who is nearest.
---@param raiders { ship: Entity }[]
---@return integer foes, Entity|nil guard
local function against(raiders)
    local lead = raiders[1].ship
    local combat = CombatAgentSystem()
    return combat:strengthNear(lead, EntityPosition.Get(lead), FactionManager:factionOf(lead), combat.guardsRange)
end

---@param raid StationRaid
---@param station Entity
---@param raiders { ship: Entity, raider: StationRaider }[]
---@param now number
function StationRaidSystem:holdingUp(raid, station, raiders, now)
    local guards = rouse(station, raiders)
    local foes, nearest = against(raiders)
    if foes > #raiders then
        raid.by = raid.by or nearest and nearest.id
        return self:finish(raid, "beatenOff", now)
    end
    if guards > 0 or foes > 0 then raid.heldAt = now end
    -- Nor does it give in while others attack it.
    raid.heldAt = math.max(raid.heldAt, raid.hitAt or raid.heldAt)
    if now - raid.heldAt >= Config.holdS then return self:giveIn(raid, station, raiders, now) end
    if now - raid.begunAt >= Config.mostS then self:finish(raid, "givenUp", now) end
end

---The station gives in: it holds its fire, and they come in for what it gives them.
---@param raid StationRaid
---@param station Entity
---@param raiders { ship: Entity, raider: StationRaider }[]
---@param now number
function StationRaidSystem:giveIn(raid, station, raiders, now)
    -- What it gives is settled once, so one interrupted while loading doesn't add to it.
    if not raid.loot then
        local room = 0
        for _, r in ipairs(raiders) do room = room + InventoryManager:getFreeMass(r.ship:get(Economy.Inventory)) end
        local loot = StationRaids.lootOf(station, room)
        raid.loot = {}
        for i, g in ipairs(loot) do raid.loot[i] = { item = g.item, count = g.count } end
    end
    if #raid.loot == 0 then return self:finish(raid, "givenUp", now) end
    enter(raid, "load", now)
    setGuns(station, false)
    for _, r in ipairs(raiders) do self:sendIn(raid, r.raider, station) end
    Log.Info("[StationRaid] %s gives in", tostring(station))
end

---They come in; each loads once it is there and goes. The raid is over when nothing is left to load, or nobody to
---load it.
---@param raid StationRaid
---@param station Entity
---@param raiders { ship: Entity, raider: StationRaider }[]
---@param now number
function StationRaidSystem:loading(raid, station, raiders, now)
    if #raiders == 0 then
        if raid.units == 0 then return self:finish(raid, "beatenOff", now) end
        return enter(raid, "leave", now)
    end
    if self:isHit(raid) or #StationRaids.guardsOf(station) > 0 or against(raiders) > 0 then
        -- Help is here, or another attacks it: the station fights again, and they have to win first.
        setGuns(station, true)
        enter(raid, "holdup", now)
        raid.heldAt = now
        for _, r in ipairs(raiders) do self:sendOut(raid, r.raider) end
        return
    end
    setGuns(station, false)
    local at, left = EntityPosition.Get(station), {}
    for _, r in ipairs(raiders) do
        local gap = EntityPosition.Get(r.ship):distance(at) - radiusOf(station)
        if gap <= units(Config.loadedM) and #raid.loot > 0 then
            self:take(raid, station, r.ship)
            release(raid, r.ship)
        elseif #raid.loot == 0 then
            release(raid, r.ship)
        else
            left[#left + 1] = r.raider
        end
    end
    raid.ships = left
    if #left == 0 or now - raid.since >= Config.loadMostS then
        for _, r in ipairs(left) do
            local ship = Registry:alive(r.ship)
            if ship then release(raid, ship) end
        end
        raid.ships = {}
        enter(raid, "leave", now)
    end
end

---A raider loads what its hold takes of what the station gives. What that means for its band is what robbing a ship
---does (`CombatAgentSystem:raid`).
---@param raid StationRaid
---@param station Entity
---@param ship Entity
function StationRaidSystem:take(raid, station, ship)
    local first, taken, left = raid.units == 0, 0, {}
    for _, g in ipairs(raid.loot) do
        local count = StationRaids.load(station, ship, g.item, g.count)
        if count > 0 then
            taken, raid.worth = taken + count, raid.worth + count * MarketplaceSystem:getStartPrice(g.item)
            raid.took = CargoList.add(raid.took or {}, g.item, count)
            require("Modules.Projects.Managers.ProjectMethods").payStolen(ship, g.item, count)
        end
        if count < g.count then left[#left + 1] = { item = g.item, count = g.count - count } end
    end
    raid.loot, raid.units = left, raid.units + taken
    if taken == 0 or not first then return end
    local owner, band = FactionManager:factionOf(station), FactionManager:factionOf(ship)
    if owner and band then FactionManager:adjust(owner, band, -CombatAgentSystem().raidPenalty) end
    require("Modules.Factions.Systems.LawSystem"):onRaid(station, ship)
end

---The raid is over: who is left of the raiders goes home, the station's guards go back to their rounds and its guns
---fire again. Whoever beat them off is thanked as for a ship they saved, unless it is their own.
---@param raid StationRaid
---@param outcome "robbed"|"beatenOff"|"givenUp"
---@param now number
function StationRaidSystem:finish(raid, outcome, now)
    self.raid, self.nextAt = nil, now + Config.restS
    local ids = {}
    for _, raider in ipairs(raid.ships) do
        ids[raider.ship] = true
        local ship = Registry:alive(raider.ship)
        local agent = lives(ship) and PeopleManager:commandOf(ship, Economy.EconomyAgent)
        if agent and agent.command == "hold" and agent.commandIssuedAt == raider.orderedAt then release(raid, ship) end
    end
    self:standDown(raid)
    local station = Registry:alive(raid.station)
    if not station then return end
    for _, guard in ipairs(StationRaids.guardsOf(station)) do
        local combat = guard:get(Factions.CombatAgent)
        local target = combat and Registry:alive(combat.forcedTarget)
        if combat and (not lives(target) or ids[target.id]) then combat.forcedTarget = nil end
    end
    if not lives(station) then return end
    -- Loot one got away with before the rest were beaten or gave up is loot all the same.
    if raid.units > 0 then outcome = "robbed" end
    local by = outcome == "beatenOff" and Registry:alive(raid.by) or nil
    if by then
        local mine, theirs = by:get(Economy.Ownership), station:get(Economy.Ownership)
        local same = mine and theirs and mine:getOwner() == theirs:getOwner()
        if not same and not (Reputation:isPlayersOwn(by) and Reputation:isPlayersOwn(station)) then
            require("Modules.Factions.Systems.RaidSystem"):thank(station, by)
        end
    end
    -- One given up on the way was no raid to the station.
    if raid.stage ~= "gather" then
        WorldEvents:report("StationRaidEnded", { station = station, outcome = outcome, by = by, units = raid.units,
            worth = raid.worth, cargo = raid.took })
    end
    Log.Info("[StationRaid] the raid on %s is over: %s (%d units worth %d)", tostring(station), outcome, raid.units,
        math.floor(raid.worth))
end

---@param raid StationRaid
---@param id integer|nil
---@return boolean
local function isRaider(raid, id)
    for _, list in ipairs({ raid.ships, raid.gone }) do
        for _, raider in ipairs(list) do
            if raider.ship == id then return true end
        end
    end
    return false
end

---A hit on a raider: who beats them off. One on the station by anyone else: its guns fire again at once.
---@param victim Entity
---@param attacker Entity|nil
function StationRaidSystem:onHit(victim, attacker)
    local raid = self.raid
    if not raid or not attacker or attacker.id == victim.id then return end
    if victim.id == raid.station then
        local by = SelfDefenceSystem.launcherOf(attacker)
        if not by or by.id == raid.station or isRaider(raid, by.id) then return end
        raid.hitAt = MarketplaceSystem:now()
        if raid.stage == "load" or raid.stage == "leave" then setGuns(victim, true) end
        return
    end
    for _, raider in ipairs(raid.ships) do
        if raider.ship == victim.id then
            local by = SelfDefenceSystem.launcherOf(attacker)
            raid.by = by and by.id ~= raid.station and by.id or raid.by
            return
        end
    end
end

---@param e EventData
function StationRaidSystem:onPreSim(e)
    self.untilTick = self.untilTick - e:deltaTime()
    if self.untilTick > 0 then return end
    self.untilTick = self.raid and Config.tickS or Config.weighS
    local now = MarketplaceSystem:now()
    self.nextAt = self.nextAt or now + Config.graceS
    self.profiler:start()
    if self.raid then
        self:step(self.raid, now)
    elseif now >= self.nextAt then
        self:weigh(now)
    end
    self.profiler:stop()
end

return StationRaidSystem()

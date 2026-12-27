local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveGame = require("Core.Save.SaveGame")
local SaveContext = require("Core.Save.SaveContext")
local EntitySerializer = require("Core.Save.EntitySerializer")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Construction = require("Modules.Construction.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Contractors = require("Modules.Construction.Managers.Contractors")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SaveKeys = require("Core.Save.SaveKeys")
local FarStations = require("Modules.Player.Managers.FarStations")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/player.md

---The player's ships and stations in the star systems the player is not in. A jump tears down the
---system the player leaves (`LimitTheoryRedux:leaveSystem`); what the player owns there (their fleet
---but the ship they fly, and their stations, with their parts, cargo and crews) is first written into
---a record of that system, the way a save writes the world (`EntitySerializer`, of that part alone),
---and comes back from it when the player enters the system again (`enter`): where it was, with what
---it held and the orders it had. Each ship and station is a record of its own (with its parts, cargo
---and crew), so each can be ordered on its own.
---
---Orders: the player may send a far ship to another system (`order`; `recall` sends every ship of a
---system to the player's). An order goes by data link through the gates: it reaches the ship
---`linkS` seconds a jump after it is given. Then the ship flies the route the player knows
---(`GalaxyRoute.plan`), `jumpS` seconds a jump, earning nothing on the way. It arrives in the player's
---system at the edge toward where it came from (out of that gate's mouth), or, elsewhere, joins that
---system's records.
---
---While the player is away, each ship goes on earning at its own rate (`rateOf`): what it made for
---the player in the system, net of its purchases and its crew's wages, over the time it worked. The
---player's account gets it as the economy's clock runs (`settle`), and the ship's books show it when
---the player is back. A stranded escort, or a ship that earned nothing, earns nothing away.
---
---A far ship may be lost, as ships are in a live system: at the measured rate of the live economy's
---losses (`lossPerS`), the more where the history says the system is fought over (`danger`). Each ship
---has a hazard threshold drawn when the player leaves; once its summed hazard passes it, the ship is
---lost: it earns no more, the player is told (`losses`), and it and its crew are gone when the player
---comes back.
---
---A working station goes on trading into its own account, and raiders may rob it at the same risk (`FarStations`).
---
---Fleet jumps: ships of the player's following them (`AgentCommands`, "follow") within `carryM` go
---with them through a jump (`carry` as they leave, `landCarried` as they come out of the far gate),
---still following. A ship told to jump to another system (`AgentCommands`, "jump") flies to the gate
---toward it (`gateToward`) and goes on from there as a record in transit (`depart`), `jumpS` a jump. One that went
---through a wormhole a ship opened (`queueOwn`) comes out of one too; a ship that went before the player's keeps its
---order to follow, and stands at the far end when the player comes through (`landFleet`).
---
---What the player is building there, a new station's site or a station's extension, is kept with the
---project that pays for it and moved on by the time passed when they are back (`ConstructionSites`). So
---are the sites of the system's factions, in a list of their own (`sites`): theirs again when the
---faction is still there.
---
---A record refers to the player and the ship they fly by name (`game:player`, `game:ship`), so it
---outlives a save and a load (`player.farAssets`); a reference to anything else outside it (a station
---of the system, a ship it followed) is not kept, as a save keeps no reference to what it doesn't hold.
---@class FarAssets
---@field bySystem table<integer, FarAssetsRecord[]> Each system's records, a ship or station each
---@field sites table<integer, FarAssetsRecord[]> The unfinished stations and extensions others left in each system
---@field travelling FarAssetsTravel[] Ships flying between systems on an order
---@field notices string[] What the player is told: orders that reached a ship, arrivals, no routes
---@field game LimitTheoryRedux|nil The running game: its galaxy and the system the player is in
---@field carried FarAssetsRecord[] Ships going through the player's jump with them, until they land
---@field carriedFrom integer|nil The system they left
---@field awaited { record: FarAssetsRecord, ship: Entity|nil }|nil A ship to be known again once `enter` brings it back
local FarAssets = Class("FarAssets", function(self)
    self:clear()
end)

---@class FarAssetsRecord
---@field sections table<string, { version: integer, data: table }> As a save's (`EntitySerializer`)
---@field ships integer
---@field stations integer
---@field names string[] The ships' and stations' names, for the player's lists
---@field work FarAssetsWork[] Each ship's work while away
---@field rate number Credits a second the ships make together, net (negative: they cost)
---@field earned number Credits they made since the player left
---@field paidTo number The economy's time the player's account is paid to
---@field lost integer Ships lost since the player left
---@field root integer|nil The ship's or station's index in the record
---@field leftAt number|nil A station's or site's: the economy's time it was written down
---@field credits number|nil A working station's: what its account held when it was written down
---@field trade FarStationTrade|nil A working station's: what it makes, and what raiders take
---@field planet string|nil A station's or site's: the planet it is placed at, by its key (`SaveKeys`)
---@field holder integer|nil A site that is not the player's: its faction in the history
---@field extends { kind: string, recipe: string, x: number, y: number, z: number }|nil Such an extension's station
---@field order { to: integer, reachAt: number }|nil An order on its way by data link

---@class FarAssetsTravel
---@field record FarAssetsRecord
---@field from integer The system it left
---@field to integer
---@field path integer[] The systems on its route, `from` and `to` included
---@field arriveAt number The economy's time it arrives
---@field wormhole number|nil It went through a wormhole a ship opened, of this radius: it comes out of one
---@field isLed boolean|nil It went before the player's ship through theirs, and waits for it at the far end

---@class FarAssetsWork
---@field index integer The ship's commander's index in the record (`EntitySerializer`)
---@field name string
---@field rate number Credits a second, net
---@field keep number The share of what it earns the owner keeps, after wages
---@field earned number Credits made since the player left
---@field hazard number Summed loss hazard since the player left
---@field threshold number The hazard at which it is lost (-log of a uniform draw)
---@field lost boolean|nil
---@field moored boolean|nil Left docked while the player flies another of theirs: no risk of loss (`PlayerShipSwap`)
---@field unmoored boolean|nil Sent off since: it arrives without the mark

-- A ship is judged by its own books after this many economy seconds of work; a younger one by the
-- others of its kind in the system.
FarAssets.minAge = 600
-- What a far ship's books go under.
FarAssets.category = "far fleet"
-- A ship's chance of being lost a second of game time in a system at peace: the live economy's losses
-- a day over its fleet (`CivRates.measured`, 24-hour `Testbeds/EconomySim` runs).
do
    local measured = require("Shared.History.CivRates").measured
    FarAssets.lossPerS = measured.shipsLostPerDay / measured.fleetPerSystem / 86400
end
-- How much likelier a loss is in a system the history says is contested, or that no faction holds.
FarAssets.dangerContested = 3
FarAssets.dangerUnheld = 2
-- How often the history is asked to take a ship that is through a wormhole nobody saw it go into, once a step.
local OWN_TRIES = 3600
-- Seconds of game time an order takes to reach a far ship, a jump between the player and it.
FarAssets.linkS = 20
-- Seconds of game time a far ship takes for a jump on an order: flying to the gate and the lane.
FarAssets.jumpS = 180
-- Metres from the player's ship a follower may be and still go through the player's jump with them.
FarAssets.carryM = 30000
-- How far apart the followers come out of the gate, in their hull radii.
FarAssets.landSpacing = 8
-- Losses the player has not been told of yet, the oldest first.
---@type { name: string, system: integer, at: number }[]
FarAssets.losses = {}

---How much likelier than at peace a far ship is lost in a system (`lossPerS`), from the history.
---@param systemId integer
---@return number
function FarAssets:danger(systemId)
    local genesis = require("Modules.History").Genesis.last
    local system = genesis and genesis.model and genesis.model.systems[systemId]
    if not system then return 1 end
    if system.contested then return self.dangerContested end
    if not system.owner then return self.dangerUnheld end
    return 1
end

-- A uniform draw in (0, 1) from a seed (a Lehmer step), for the loss thresholds: the same record
-- gives the same thresholds.
local STREAM_M = 2147483647
local function uniform(seed)
    local x = math.floor(seed) % (STREAM_M - 1) + 1
    for _ = 1, 3 do x = (x * 48271) % STREAM_M end
    return x / STREAM_M
end

---Forgets every record (a game ended or another starts).
function FarAssets:clear()
    self.bySystem = {}
    self.sites = {}
    self.travelling = {}
    self.carried = {}
    self.departing = {}
    self.losses = {}
    self.notices = {}
    self.awaited = nil
end

---The game the records belong to (its galaxy, the system the player is in).
---@param game LimitTheoryRedux
function FarAssets:setGame(game)
    self.game = game
end

---The names that stand for the entities a record may refer to outside itself: the player and the
---ship they fly, kept through a jump.
---@return table<integer, string> byId
local function gameNames()
    local names = {}
    local player, ship = PlayerManager:getPlayer(), PlayerManager:getShip()
    if player then names[player.id] = "game:player" end
    if ship then names[ship.id] = "game:ship" end
    return names
end

---Adds an entity with its parts and cargo stacks, and theirs, to a set.
---@param entity Entity|nil
---@param only table<integer, boolean>
local function take(entity, only)
    if not entity or only[entity.id] or not Registry:hasEntity(entity) then return end
    only[entity.id] = true
    local children = entity:get(CoreComponents.Children)
    if children then
        for child in children:iterChildren() do take(child, only) end
    end
    local inventory = entity:get(Economy.Inventory)
    if inventory then
        for _, stacks in pairs(inventory:getInventory()) do
            for _, stack in pairs(stacks) do take(stack, only) end
        end
    end
end

---What the player owns in the system they are in, but the ship they fly: their ships' and stations'
---roots, each with every entity that goes with it (parts, cargo stacks, crew).
---@param roots table<integer, boolean>|nil Only these ships and stations (by id), when given
---@param skip table<integer, boolean>|nil Not these
---@param pack boolean|nil They are about to go with their system: a station is made ready for it, with what is being built there (`ConstructionSites.packUp`)
---@return { root: Entity, only: table<integer, boolean> }[]
function FarAssets:collect(roots, skip, pack)
    local player, flown = PlayerManager:getPlayer(), PlayerManager:getShip()
    local out = {}
    if not player then return out end
    local function owned(entity)
        local ownership = entity:get(Economy.Ownership)
        return ownership and ownership:getOwner() == player.id and entity ~= flown
    end
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local seen = {}
    local function root(entity)
        if seen[entity.id] or not Registry:hasEntity(entity) or not owned(entity) then return end
        if (roots and not roots[entity.id]) or (skip and skip[entity.id]) then return end
        seen[entity.id] = true
        local only = {}
        local parts = pack and entity:get(ConstructComponents.SpaceStation) and ConstructionSites.packUp(entity) or {}
        take(entity, only)
        for _, part in ipairs(parts) do take(part, only) end
        for _, member in ipairs(PeopleManager:membersOf(entity)) do take(member.person, only) end
        out[#out + 1] = { root = entity, only = only }
    end
    if roots then
        -- The ships asked for, wherever they came from (one brought in by `load` too).
        for id in pairs(roots) do
            local entity = Registry:alive(id)
            if entity then root(entity) end
        end
        return out
    end
    for _, entry in ipairs(spawner:getAgents()) do root(entry.entity) end
    for station in Registry:view(ConstructComponents.SpaceStation) do
        -- A building depot goes with its site.
        if not station:get(Construction.Depot) then root(station) end
    end
    return out
end

---The share of what a ship earns its owner keeps: what is left after its employed crew's wages.
---@param ship Entity
---@return number
local function keepOf(ship)
    local keep = 1
    if Config.game.people.wages then
        for _, member in ipairs(PeopleManager:membersOf(ship)) do
            if PeopleManager:employerOf(member.person) then
                keep = keep - PeopleManager:shareOf(member.person, member.role)
            end
        end
    end
    return math.max(0, keep)
end

---A ship's net credits a second for its owner, from its books (`EconomyAgentComponent`): earned less
---wages and purchases, over the time it worked; nil while it has worked less than `minAge`.
---@param agent EconomyAgentComponent
---@param keep number
---@param now number
---@return number|nil
local function ownRate(agent, keep, now)
    local age = agent.joined and now - agent.joined or 0
    if age < FarAssets.minAge then return nil end
    return (agent.earned * keep - agent.spent) / age
end

---What a ship of the player's has made a second by its own books, or nil while it has worked too short a time.
---@param ship Entity
---@param now number The economy's time
---@return number|nil
function FarAssets:ownRateOf(ship, now)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    return agent and ownRate(agent, keepOf(ship), now) or nil
end

---What a ship of the player's makes a second while away: its own rate, or, new, the mean of the
---system's ships of its kind that have worked long enough (theirs with this ship's wages); 0 without.
---@param ship Entity
---@param now number
---@return number rate, number keep
function FarAssets:rateOf(ship, now)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent then return 0, 1 end
    local keep = keepOf(ship)
    if agent.orders == "escort" or agent.moored then return 0, keep end
    local own = ownRate(agent, keep, now)
    if own then return own, keep end
    local sum, n = 0, 0
    for _, other in Registry:view(Economy.EconomyAgent) do
        if other ~= agent and other.kind == agent.kind then
            local r = ownRate(other, keep, now)
            if r then sum, n = sum + r, n + 1 end
        end
    end
    return n > 0 and sum / n or 0, keep
end

---Pays the player what their far ships made since the last payment (or takes what they cost, while
---the account holds it).
---@param now number|nil The economy's time; its clock's by default
function FarAssets:settle(now)
    now = now or require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local player = PlayerManager:getPlayer()
    local account = player and player:get(Economy.PlayerBankAccount)
    for system, records in pairs(self.bySystem) do
        for _, record in ipairs(records) do self:pay(system, record, account, now) end
    end
    -- On the way, a ship earns nothing; it runs the risk of a system at peace.
    for _, t in ipairs(self.travelling) do
        local dt = now - (t.record.paidTo or now)
        if dt > 0 then self:risk(nil, t.record, dt, now) end
        t.record.paidTo = now
    end
    self:advance(now)
end

---Pays the player what one record's ships made since its last payment, and sums their risk; a station's takings stay
---its own.
---@param system integer
---@param record FarAssetsRecord
---@param account PlayerBankAccount|nil
---@param now number
function FarAssets:pay(system, record, account, now)
    local dt = now - (record.paidTo or now)
    if dt > 0 and record.rate and record.rate ~= 0 then
        local credits = record.rate * dt
        local AccountManager = require("Modules.Economy.Managers.AccountManager")
        local paid = credits > 0 and AccountManager:deposit(account, credits, FarAssets.category)
            or credits < 0 and AccountManager:withdraw(account, -credits, FarAssets.category)
        if paid then
            record.earned = (record.earned or 0) + credits
            for _, w in ipairs(record.work or {}) do
                if not w.lost then w.earned = w.earned + w.rate * dt end
            end
        end
    end
    if dt > 0 then self:risk(system, record, dt, now) end
    if dt > 0 and record.trade then self:trade(system, record, dt, now) end
    record.paidTo = now
end

---The hazard at which raiders come to a far station, drawn anew for each raid.
---@param system integer
---@param index integer The station's
---@param now number
---@return number
local function raidThreshold(system, index, now)
    return -math.log(uniform(system * 7919 + index * 104729 + now * 1000))
end

---Moves a far station on by `dt` (`FarStations`), and tells the player when it was robbed.
---@param system integer
---@param record FarAssetsRecord
---@param dt number
---@param now number
function FarAssets:trade(system, record, dt, now)
    local taken = FarStations.settle(record.trade, dt, now, self.lossPerS * self:danger(system),
        function() return raidThreshold(system, record.root or 0, now) end)
    if not taken then return end
    self.notices[#self.notices + 1] = format("Raiders robbed %s in %s of %d cr of goods and takings",
        record.names[1] or "a station", self:systemName(system), math.floor(taken))
    Log.Info("FarAssets: raiders robbed %s in system %d (%d credits)", record.names[1] or "?", system, math.floor(taken))
end

---Sums each far ship's loss hazard over `dt` and loses those past their threshold.
---@param system integer|nil Nil between systems: the risk of a system at peace
---@param record FarAssetsRecord
---@param dt number
---@param now number
function FarAssets:risk(system, record, dt, now)
    local hazard = self.lossPerS * (system and self:danger(system) or 1) * dt
    for _, w in ipairs(record.work or {}) do
        -- A moored ship sits in its port.
        if not w.lost and w.threshold and not w.moored then
            w.hazard = w.hazard + hazard
            if w.hazard >= w.threshold then
                w.lost = true
                record.rate = record.rate - w.rate
                record.lost = (record.lost or 0) + 1
                self.losses[#self.losses + 1] = { name = w.name, system = system, at = now }
                WorldEvents:report("FarShipLost", { name = w.name, system = system })
                Log.Info("FarAssets: %s was lost in system %s", w.name, tostring(system))
            end
        end
    end
end

---The name of the galaxy's system `id`, from the history (or its number).
---@param id integer
---@return string
function FarAssets:systemName(id)
    local genesis = require("Modules.History").Genesis.last
    local system = genesis and genesis.model and genesis.model.systems[id]
    return system and system.name or ("System " .. tostring(id))
end

---How many ships and stations the player has away, in how many systems.
---@return integer ships, integer stations, integer systems
function FarAssets:counts()
    local ships, stations, systems, onWay = 0, 0, 0, 0
    for _, records in pairs(self.bySystem) do
        if #records > 0 then systems = systems + 1 end
        for _, r in ipairs(records) do
            ships, stations = ships + r.ships - (r.lost or 0), stations + r.stations
        end
    end
    for _, t in ipairs(self.travelling) do onWay = onWay + t.record.ships - (t.record.lost or 0) end
    return ships + onWay, stations, systems, onWay
end

---The losses the player has not been told of, taken off the list.
---@return { name: string, system: integer, at: number }[]
function FarAssets:takeLosses()
    local list = self.losses
    self.losses = {}
    return list
end

---Writes one ship's or station's record (`leave`): its entities, and its work while away.
---@param systemId integer
---@param root Entity
---@param only table<integer, boolean>
---@param now number
---@param names table<integer, string>|nil What the entities outside it are called, `gameNames` without
---@return FarAssetsRecord record, SaveContext ctx
function FarAssets:write(systemId, root, only, now, names)
    local ctx = SaveContext("save")
    local list = EntitySerializer.save(ctx, Registry, { only = only, names = names or gameNames() })
    local sections = {}
    for _, s in ipairs(list) do sections[s.id] = { version = s.version, data = s.data } end
    local NameComponent = require("Modules.Core.Components.NameComponent")
    local name = root:get(NameComponent)
    name = name and name:getTrueName() or tostring(root)
    local record = { sections = sections, ships = 0, stations = 0, names = { name }, work = {}, rate = 0, earned = 0,
        paidTo = now, lost = 0, root = ctx.indexOf[root.id] }
    if root:get(ConstructComponents.SpaceStation) then
        record.stations, record.leftAt = 1, now
        local AccountManager = require("Modules.Economy.Managers.AccountManager")
        record.credits = root:get(Economy.Production) and AccountManager:balanceOf(root) or nil
        local planet = require("Modules.Factions.Managers.TerritoryManager"):planetOf(root)
        record.planet = planet and SaveKeys.keyOf(planet.id) or nil
    else
        record.ships = 1
        local commander = PeopleManager:commanderOf(root)
        local index = commander and ctx.indexOf[commander.id]
        if index then
            local r, keep = self:rateOf(root, now)
            local u = uniform(systemId * 7919 + root.id * 104729 + now * 1000)
            local agent = commander:get(Economy.EconomyAgent)
            record.work[1] = { index = index, name = name, rate = r, keep = keep, earned = 0, hazard = 0,
                threshold = -math.log(u), moored = agent and agent.moored or nil }
            record.rate = r
        end
    end
    return record, ctx
end

---Writes what the player owns in the system they are leaving into its records, a ship or station
---each; the teardown then destroys it with the system.
---@param systemId integer
---@param game LimitTheoryRedux|nil
---@param skip table<integer, boolean>|nil Ships not to keep here (by id): they go along (`carry`)
---@return integer count The ships and stations written
function FarAssets:leave(systemId, game, skip)
    if game then self:setGame(game) end
    if not systemId then return 0 end
    SaveGame.loadSchemas()
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    self:leaveSites(systemId, now)
    -- What guards the player's stations, while their guards are still hired.
    local guards = {}
    for _, station in ipairs(require("Modules.Player.Managers.PlayerStations").here()) do
        guards[station.id] = #require("Modules.Factions.Managers.StationRaids").guardsOf(station)
    end
    -- Before their projects are written down, which end with the system here.
    require("Modules.Player.Managers.PlayerOperations"):leave(systemId)
    local roots = self:collect(nil, skip, true)
    if #roots == 0 then return 0 end
    local records = self.bySystem[systemId] or {}
    self.bySystem[systemId] = records
    local ships, stations, entities, dangling, rate = 0, 0, 0, 0, 0
    for _, r in ipairs(roots) do
        local record, ctx = self:write(systemId, r.root, r.only, now)
        if guards[r.root.id] then
            record.trade = FarStations.begin(r.root, guards[r.root.id], self.minAge,
                raidThreshold(systemId, r.root.id, now))
        end
        records[#records + 1] = record
        ships, stations, rate = ships + record.ships, stations + record.stations, rate + record.rate
        entities = entities + record.sections[EntitySerializer.ENTITIES].data.count
        dangling = dangling + ctx.report.dangling
    end
    Log.Info("FarAssets: %d ships and %d stations of the player's kept in system %d (%d entities, %d references let go), making %.2f credits a second",
        ships, stations, systemId, entities, dangling, rate)
    return #roots
end

-- What a record of someone else's site calls its owner, and the station it extends.
local OWNER, STATION = "site:owner", "site:station"

---The station an extension is built at, as its record names it (`ConstructionSites.stationFor`): it is made anew
---from the history, so the record holds only what to find it by.
---@param station Entity|nil
---@param recipe string
---@return { kind: string, recipe: string, x: number, y: number, z: number }|nil
local function stationOf(station, recipe)
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        if station and entry.entity.id == station.id then
            local at = EntityPosition.Get(station)
            return { kind = entry.kind, recipe = recipe, x = at.x, y = at.y, z = at.z }
        end
    end
    return nil
end

---Writes the new stations and the extensions the system's factions are building into its records (`sites`), each
---under its faction in the history. One of a faction the history doesn't know ends with the system
---(`ConstructionSites.clear`).
---@param systemId integer
---@param now number
function FarAssets:leaveSites(systemId, now)
    local spawner, player = require("Modules.Spawning.Systems.SpawnerSystem"), PlayerManager:getPlayer()
    local records, sites = {}, {}
    for site in Registry:view(Construction.ConstructionSite) do sites[#sites + 1] = site end
    table.sort(sites, function(a, b) return a.id < b.id end)
    for _, site in ipairs(sites) do
        local data, ownership = site:get(Construction.ConstructionSite), site:get(Economy.Ownership)
        local owner = ownership and Registry:alive(ownership:getOwner())
        local faction = owner and owner ~= player and spawner:factionEntryOf(owner)
        local extended = data.extends and stationOf(Registry:alive(data.extends), data.recipe)
        if faction and (faction.history or 0) > 0 and (extended or not data.extends) then
            local only = {}
            local parts = ConstructionSites.packUp(site)
            take(site, only)
            for _, part in ipairs(parts) do take(part, only) end
            local names = gameNames()
            names[owner.id] = OWNER
            if extended then names[data.extends] = STATION end
            local record = self:write(systemId, site, only, now, names)
            record.holder = faction.history
            if extended then record.extends, record.ships, record.leftAt = extended, 0, now end
            records[#records + 1] = record
        end
    end
    self.sites[systemId] = #records > 0 and records or nil
    if #records > 0 then Log.Info("FarAssets: %d building sites of others kept in system %d", #records, systemId) end
end

---Brings back what others were building in the system (`leaveSites`), each to its faction's leader, an extension at
---its station; one whose faction holds nothing there any more is gone, and so is an extension with no station of its
---kind to go on at.
---@param systemId integer
---@param now number
function FarAssets:enterSites(systemId, now)
    local records = self.sites[systemId]
    if not records then return end
    self.sites[systemId] = nil
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    for _, record in ipairs(records) do
        local leader = nil
        for _, faction in ipairs(spawner:getFactions()) do
            if faction.history == record.holder and Registry:hasEntity(faction.leader) then leader = faction.leader end
        end
        local station, moved = nil, false
        if leader and record.extends then station, moved = ConstructionSites.stationFor(leader, record.extends) end
        if not leader then
            Log.Info("FarAssets: %s was given up: its faction left the system", record.names[1] or "a site")
        elseif not record.extends then
            self:load(record, now, { [OWNER] = leader.id })
        elseif not station then
            Log.Info("FarAssets: %s was given up: its station is gone", record.names[1] or "an extension")
        else
            local site = self:load(record, now, { [OWNER] = leader.id, [STATION] = station.id })
            local ship, contract = nil, nil
            if site and moved then ship, contract = ConstructionSites.shipOf(site) end
            if ship then Contractors.moveTo(ship, contract, station) end
            if site then ConstructionSites.unpack(site, math.max(0, now - record.leftAt)) end
        end
    end
end

---Takes a station or site that is back up again: its team, its planet's space, what it made and lost, and what was
---being built there, moved on by the time passed.
---@param root Entity
---@param record FarAssetsRecord
---@param now number
local function resumeStation(root, record, now)
    require("Modules.Factions.Managers.FactionManager"):enlist(root)
    local planet = record.planet and Registry:alive(SaveKeys.idOf(record.planet))
    if planet then require("Modules.Factions.Managers.TerritoryManager"):place(root, planet) end
    if record.trade then FarStations.finish(root, record.trade, now) end
    ConstructionSites.unpack(root, math.max(0, now - (record.leftAt or now)))
end

---Loads one record into the live system: its entities, less a lost ship and its crew; its crew among
---the spawner's people again; what its ship made away on its books.
---@param record FarAssetsRecord
---@param now number|nil The economy's time; its clock's by default
---@param names table<string, integer>|nil The entities it names besides `gameNames`' (`write`)
---@return Entity|nil root The ship or station, unless lost
function FarAssets:load(record, now, names)
    SaveGame.loadSchemas()
    local ctx = SaveContext("load")
    for id, name in pairs(gameNames()) do ctx.byKey[name] = id end
    for name, id in pairs(names or {}) do ctx.byKey[name] = id end
    local entities = EntitySerializer.load(ctx, Registry, record.sections)
    -- A ship lost while the player was away goes, and its crew with it.
    for _, w in ipairs(record.work or {}) do
        local commander = w.lost and entities[w.index]
        local ship = commander and Registry:hasEntity(commander) and PeopleManager:postOf(commander)
        if ship then
            require("Modules.Economy.Managers.LaserDesigns").lose(ship)
            for _, member in ipairs(PeopleManager:membersOf(ship)) do Registry:destroyEntity(member.person) end
            Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        if commander and Registry:hasEntity(commander) then Registry:destroyEntity(commander) end
    end
    -- The crews are the spawner's people again (their needs and wages), as when they were hired.
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local People = require("Modules.People.Components")
    for _, e in pairs(entities) do
        if Registry:hasEntity(e) and e:get(People.Person) and not spawner.known[e.id] then
            spawner.known[e.id] = true
            spawner.people[#spawner.people + 1] = e
        end
    end
    -- What its ship made away goes on its books, as earned before wages, so its rate holds.
    for _, w in ipairs(record.work or {}) do
        local commander = not w.lost and entities[w.index]
        local agent = commander and Registry:hasEntity(commander) and commander:get(Economy.EconomyAgent)
        -- One sent off from its mooring takes its standing orders up again, not the order to stay docked.
        if agent and w.unmoored then
            require("Modules.Economy.Managers.AgentCommands"):lift(PeopleManager:postOf(commander), agent, true)
            agent.moored = nil
        end
        if agent and w.earned ~= 0 then
            if w.earned > 0 then
                agent:addEarnings("away", w.keep > 0 and w.earned / w.keep or w.earned)
            else
                agent.spent = agent.spent - w.earned
            end
        end
    end
    local lines = ctx:reportLines()
    if #lines > 0 then Log.Info("FarAssets: %s: %s", record.names[1] or "?", table.concat(lines, "; ")) end
    local root = record.root and entities[record.root]
    if not root or not Registry:hasEntity(root) then return nil end
    if record.stations > 0 then
        resumeStation(root, record, now or require("Modules.Economy.Systems.MarketplaceSystem"):now())
    end
    return root
end

---Brings back what the player left in the system they enter (`leave`), after its world is built:
---their ships and stations where they were, with their parts, cargo, crews and orders. An order on
---its way to one of them is dropped: the player is there to give it.
---@param systemId integer
---@param game LimitTheoryRedux|nil
---@return Entity[] roots The ships and stations back
function FarAssets:enter(systemId, game)
    if game then self:setGame(game) end
    if systemId then self:enterSites(systemId, require("Modules.Economy.Systems.MarketplaceSystem"):now()) end
    local records = systemId and self.bySystem[systemId]
    if not records then return {} end
    self:settle()
    records = self.bySystem[systemId] or {}
    self.bySystem[systemId] = nil
    local roots, ships, stations, lost, earned = {}, 0, 0, 0, 0
    for _, record in ipairs(records) do
        local root = self:load(record)
        if root then roots[#roots + 1] = root end
        if self.awaited and self.awaited.record == record then self.awaited.ship = root end
        ships, stations = ships + record.ships - (record.lost or 0), stations + record.stations
        lost, earned = lost + (record.lost or 0), earned + (record.earned or 0)
    end
    require("Modules.Player.Managers.PlayerOperations"):enter(systemId)
    Log.Info("FarAssets: %d ships and %d stations of the player's back in system %d (%d lost), %.0f credits made away",
        ships, stations, systemId, lost, earned)
    return roots
end

---@class FarCaptain
---@field record FarAssetsRecord Their ship's
---@field system integer Where the ship is, or is flying to
---@field from integer|nil The system before it on its way there; nil for one that is there
---@field given string
---@field family string
---@field experience number In all, as `CareerComponent` counts it
---@field ship string Its name
---@field kind string A key of `ShipKindDefs`

---A row's value in a component's section of a record, by the entity's index there; nil without one.
---@param record FarAssetsRecord
---@param class table The component's class
---@param index integer
---@param field string
---@return any
local function valueOf(record, class, index, field)
    local schema = require("Core.Save.SaveSchema").byClass[class]
    local section = schema and record.sections[EntitySerializer.PREFIX .. schema.id]
    for row, ref in ipairs(section and section.data.refs or {}) do
        if ref == index then
            local column = section.data.columns[field]
            return column and column[row]
        end
    end
    return nil
end

---Who commands the ship of a record, read without loading it; nil for a station, a lost ship and one without a
---commander.
---@param record FarAssetsRecord
---@param system integer
---@param from integer|nil
---@return FarCaptain|nil
local function captainOf(record, system, from)
    local work = record.stations == 0 and record.root and record.ships - (record.lost or 0) > 0 and record.work[1]
    local People = require("Modules.People.Components")
    local given = work and valueOf(record, People.Person, work.index, "givenName")
    if not given then return nil end
    local experience = 0
    for _, amount in pairs(valueOf(record, People.Career, work.index, "experience") or {}) do experience = experience + amount end
    local archetypes = record.sections[EntitySerializer.ENTITIES].data.recipes
    local recipe = archetypes and archetypes[record.root]
    return { record = record, system = system, from = from, given = given,
        family = valueOf(record, People.Person, work.index, "familyName") or "", experience = experience,
        ship = record.names[1], kind = recipe and recipe.kind or "Fighter" }
end

---The captains of the player's ships in other systems and between them.
---@return FarCaptain[]
function FarAssets:captains()
    local list = {}
    for system, records in pairs(self.bySystem) do
        for _, record in ipairs(records) do list[#list + 1] = captainOf(record, system) end
    end
    for _, t in ipairs(self.travelling) do list[#list + 1] = captainOf(t.record, t.to, t.path[#t.path - 1] or t.from) end
    return list
end

---Whether a far ship's record is still the player's, its ship not lost.
---@param record FarAssetsRecord
---@return boolean
function FarAssets:holds(record)
    for _, records in pairs(self.bySystem) do
        for _, other in ipairs(records) do
            if other == record then return record.ships - (record.lost or 0) > 0 end
        end
    end
    for _, t in ipairs(self.travelling) do
        if t.record == record then return record.ships - (record.lost or 0) > 0 end
    end
    return false
end

---Ends the flight of a record's ship between systems at once: it is among those where it was going. Whether it
---was under way.
---@param record FarAssetsRecord
---@return boolean
function FarAssets:endFlight(record)
    for i, t in ipairs(self.travelling) do
        if t.record == record then
            table.remove(self.travelling, i)
            record.paidTo = require("Modules.Economy.Systems.MarketplaceSystem"):now()
            self.bySystem[t.to] = self.bySystem[t.to] or {}
            table.insert(self.bySystem[t.to], record)
            return true
        end
    end
    return false
end

---Loads a record of `system` into the live system, which is that one; it is no far ship's any more.
---@param record FarAssetsRecord
---@param system integer
---@return Entity|nil root
function FarAssets:bringIn(record, system)
    local records = self.bySystem[system] or {}
    for i, other in ipairs(records) do
        if other == record then
            self:settle()
            table.remove(records, i)
            if #records == 0 then self.bySystem[system] = nil end
            return self:load(record)
        end
    end
    return nil
end

---The jumps between two systems on the player's known routes (`GalaxyRoute.plan`), or nil.
---@param from integer
---@param to integer
---@return integer[]|nil path
function FarAssets:route(from, to)
    local galaxy = self.game and self.game.galaxy
    if not galaxy then return nil end
    return require("Modules.Travel.Managers.GalaxyRoute").plan(galaxy, from, to)
end

---Sends the far ship of record `index` in `system` to system `to`. The order reaches it after the
---data link's delay (`linkS` a jump from the player's system); it flies once it has it (`advance`).
---Returns when it reaches the ship, or nil and why not.
---@param system integer
---@param index integer
---@param to integer
---@return number|nil reachAt, string|nil why
function FarAssets:order(system, index, to)
    local record = self.bySystem[system] and self.bySystem[system][index]
    if not record then return nil, "no such asset" end
    if record.stations > 0 then return nil, "a station stays where it is" end
    if not record.root then return nil, "kept with others (an older save's record)" end
    if record.ships - (record.lost or 0) <= 0 then return nil, "lost" end
    if to == system then return nil, "already there" end
    local here = self.game and self.game.galaxySystem
    local link = here and self:route(here, system)
    if not link then return nil, "no data link to it" end
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    record.order = { to = to, reachAt = now + self.linkS * (#link - 1) }
    require("Shared.Helpers.ScreenEvents"):report("orderGo")
    return record.order.reachAt
end

---Sends every far ship in `system` to the player's system (`order`). Returns how many were ordered
---and when the order reaches them.
---@param system integer
---@return integer count, number|nil reachAt
function FarAssets:recall(system)
    local here = self.game and self.game.galaxySystem
    if not here then return 0 end
    local count, reachAt = 0, nil
    for i in ipairs(self.bySystem[system] or {}) do
        local at = self:order(system, i, here)
        if at then count, reachAt = count + 1, at end
    end
    return count, reachAt
end

---The body of a ship just loaded into the system, for a place of its own there. One that left asleep is loaded asleep,
---where it was in the system it left: it wakes first, or it would go on from there.
---@param ship Entity|nil
---@return RigidBody|nil
local function bodyToPlace(ship)
    if not ship then return nil end
    require("Modules.Presence").DormantShips:wake(ship)
    local rb = ship:get(require("Modules.Physics.Components").RigidBody)
    return rb and rb:getRigidBody() or nil
end

---Puts a ship that came in on an order at the live system's edge toward the system it came from,
---before that gate's mouth when there is one, a little apart from others; it is seen to come out of it
---(`GatePassageSystem`).
---@param ship Entity
---@param from integer
---@param n integer How many came in before it
---@param exit OwnWormhole|nil The wormhole it comes out of instead
function FarAssets:placeArrival(ship, from, n, exit)
    local game = self.game
    local body = bodyToPlace(ship)
    if not body or not game then return end
    local at
    local gate = exit or game.gates and game.gates[from]
    if exit then
        -- Each has a place of its own, also those that come a little later.
        exit.came = exit.came + 1
        at = require("Modules.Travel.Systems.WormholeDriveSystem"):placeAt(exit.frame, exit.came,
            body:getBoundingRadius())
    elseif gate then
        local mouth, r, f, right = require("Modules.Travel.Managers.GateManager"):frameOf(gate)
        local out, side = r * (2 + math.floor(n / 3)), r * 0.8 * ((n + 1) % 3 - 1)
        at = Position(mouth.x + f.x * out + right.x * side, mouth.y + f.y * out + right.y * side,
            mouth.z + f.z * out + right.z * side)
    else
        local edge = game:systemEdgeToward(from)
        local r = math.max(1, body:getBoundingRadius())
        at = Position(edge.x + r * 4 * n, edge.y + r * 2, edge.z)
    end
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    require("Modules.Travel.Systems.GatePassageSystem"):come(ship, gate)
end

---Carries out the orders that reached their ships, and brings in the ships that arrived: into the
---live system when it is where they go (not while a jump builds it), into that system's records
---elsewhere.
---@param now number
function FarAssets:advance(now)
    for system, records in pairs(self.bySystem) do
        for i = #records, 1, -1 do
            local record = records[i]
            local order = record.order
            if order and order.reachAt <= now then
                record.order = nil
                local path = self:route(system, order.to)
                if path then
                    table.remove(records, i)
                    for _, w in ipairs(record.work or {}) do
                        if w.moored then w.moored, w.unmoored = nil, true end
                    end
                    self.travelling[#self.travelling + 1] = { record = record, from = system, to = order.to, path = path,
                        arriveAt = now + self.jumpS * (#path - 1) }
                    self.notices[#self.notices + 1] = format("%s left %s for %s", record.names[1], self:systemName(system),
                        self:systemName(order.to))
                else
                    self.notices[#self.notices + 1] = format("%s knows no route to %s", record.names[1],
                        self:systemName(order.to))
                end
            end
        end
        if #records == 0 then self.bySystem[system] = nil end
    end
    local game = self.game
    local jumping = game and game.loadJob and not game.loadJob.done
    local arrived = 0
    for i = #self.travelling, 1, -1 do
        local t = self.travelling[i]
        local live = game and game.galaxySystem == t.to
        local from = t.path[#t.path - 1] or t.from
        -- Where ships come out of a wormhole, it has to open first.
        local exit = t.wormhole and live and not jumping and t.arriveAt <= now
            and require("Modules.Travel.Systems.WormholeDriveSystem"):exitFrom(from, t.wormhole) or nil
        if t.arriveAt <= now and not (live and (jumping or t.wormhole and not exit)) then
            table.remove(self.travelling, i)
            t.record.paidTo = now
            if live then
                local ship = self:load(t.record)
                if ship then
                    self:placeArrival(ship, from, arrived, exit)
                    arrived = arrived + 1
                end
            else
                local records = self.bySystem[t.to] or {}
                self.bySystem[t.to] = records
                records[#records + 1] = t.record
            end
            if t.record.ships - (t.record.lost or 0) > 0 then
                self.notices[#self.notices + 1] = format("%s arrived in %s", t.record.names[1], self:systemName(t.to))
                Log.Info("FarAssets: %s arrived in system %d from %d", t.record.names[1], t.to, from)
            end
        end
    end
end

---Destroys a ship of the player's that went on as a record: it, its parts and cargo, and its crew.
---@param root Entity
---@param only table<integer, boolean>
local function removeLive(root, only)
    for _, member in ipairs(PeopleManager:membersOf(root)) do
        if Registry:hasEntity(member.person) then Registry:destroyEntity(member.person) end
    end
    -- Anyone else it carried that is no child of it (a commander not on the crew list).
    local Person = require("Modules.People.Components").Person
    for id in pairs(only) do
        local e = Entity(id)
        if id ~= root.id and Registry:hasEntity(e) and e:get(Person) then Registry:destroyEntity(e) end
    end
    if Registry:hasEntity(root) then Registry:destroyEntity(root, Enums.Registry.EntityDestroyMode.DestroyChildren) end
end

---Where the player's own journey to system `to` begins: the point at the gate its first jump takes
---(`GalaxyRoute.journey`, which leaves out the links they know to be closed). Nil with no such journey,
---`cut` then telling that the routes they know are all closed.
---@param to integer|nil
---@return Position|nil point, boolean cut
function FarAssets:journeyToward(to)
    local game = self.game
    local here = game and game.galaxySystem
    if not to or not here or to == here or not game.galaxy then return nil, false end
    local path = require("Modules.Travel.Managers.GalaxyRoute").journey(game.galaxy, here, to)
    if not path then return nil, self:route(here, to) ~= nil end
    return (self:departure(path[2])), false
end

---The point a ship flies to on its way to system `to` (in front of the gate toward the next system on
---the route, else the system's edge that way), how near it counts as there and the gate; nil when there is
---no route from the system the player is in.
---@param to integer|nil
---@return Position|nil point, number reach, Entity|nil gate
function FarAssets:gateToward(to)
    local next = self:nextToward(to)
    if not next then return nil, 0 end
    return self:departure(next)
end

---The system next door a ship jumps to first on its way to system `to`; nil when there is no route from the system
---the player is in.
---@param to integer|nil
---@return integer|nil
function FarAssets:nextToward(to)
    local game = self.game
    local here = game and game.galaxySystem
    if not to or not here or to == here then return nil end
    -- Next door there is a gate to: no route the player knows is needed.
    if game.gates and game.gates[to] then return to end
    local path = self:route(here, to)
    return path and path[2] or nil
end

---The point a ship flies to on its way out to the linked system `next` (in front of the gate there, else
---the system's edge that way), how near it counts as there and the gate.
---@param next integer
---@return Position point, number reach, Entity|nil gate
function FarAssets:departure(next)
    local game = self.game
    local gate = game.gates and game.gates[next]
    if gate and Registry:hasEntity(gate) then
        local GateManager = require("Modules.Travel.Managers.GateManager")
        local mouth, radius = GateManager:mouthOf(gate)
        local body = gate:get(require("Modules.Physics.Components").RigidBody):getRigidBody()
        local inward = body:getRot():getForward()
        local out = radius * 2
        return Position(mouth.x + inward.x * out, mouth.y + inward.y * out, mouth.z + inward.z * out), radius * 3, gate
    end
    local edge = game:systemEdgeToward(next)
    return edge, require("Config.Gen.UniverseScaleConfig"):toGameUnits(5000, "starSystem")
end

---A ship on a jump order is near the gate it goes through (nil: the system's edge): it flies into its mouth where that
---can be seen (`GatePassageSystem`), and goes on once it is through; else it goes on from where it is.
---@param gate Entity|nil
---@param ship Entity
---@param agent EconomyAgentComponent
---@param to integer
---@return boolean goes False while it still has to come round to the mouth, or wait for it
function FarAssets:leaveThrough(gate, ship, agent, to)
    local flies, waits = require("Modules.Travel.Systems.GatePassageSystem"):leave(ship, gate,
        function() return agent.command == "jump" and agent.commandSystem == to end,
        function() self:queueDeparture(ship, agent, to) end)
    if flies then agent.activity = "going through the gate" return true end
    if waits then return false end
    self:queueDeparture(ship, agent, to)
    return true
end

---A ship on a jump order reached the gate: it goes on at the next step of
---`FarAssetsSystem` (`departQueued`), not inside the economy's step that saw it there.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param to integer
function FarAssets:queueDeparture(ship, agent, to)
    for _, d in ipairs(self.departing) do if d.ship.id == ship.id then return end end
    self.departing[#self.departing + 1] = { ship = ship, agent = agent, to = to }
    agent.activity = "at the gate"
end

---The ships that reached their gate (`queueDeparture`) go on: the player's as records in transit (`depart`), a
---faction's into the history (`WarFrontSystem:departed`; one that has to wait is queued again by its order).
function FarAssets:departQueued()
    local list = self.departing
    self.departing = {}
    for _, d in ipairs(list) do
        if d.door then
            self:goOwn(d)
        elseif Registry:hasEntity(d.ship) and d.agent.command == "jump" and d.agent.commandSystem == d.to then
            local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
            local ownership = d.ship:get(require("Modules.Economy.Components").Ownership)
            if player and ownership and ownership:getOwner() == player.id then
                self:depart(d.ship, d.agent, d.to)
            else
                require("Modules.Factions.Systems.WarFrontSystem"):departed(d.ship, d.to)
            end
        end
    end
end

---@class FarAssetsDoor The wormhole a ship opened that others go through as well
---@field radius number
---@field leads boolean|nil Whether the player's ship opened it, and comes after them

---A ship is through a wormhole that one opened to the linked system `next`: it goes on at the next step, as one
---through a gate does (`queueDeparture`).
---@param ship Entity
---@param next integer
---@param door FarAssetsDoor
function FarAssets:queueOwn(ship, next, door)
    for _, d in ipairs(self.departing) do if d.ship.id == ship.id then return end end
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    self.departing[#self.departing + 1] = { ship = ship, agent = agent, to = next, door = door }
    if agent then agent.activity = "in the wormhole" end
end

---Takes a ship on that is through a wormhole (`queueOwn`): the player's as a record in transit, a faction's into the
---history, which may have it wait. One that has waited too long comes back out of the wormhole
---(`GatePassageSystem:sendBack`) and stays, its order standing.
---@param d { ship: Entity, agent: EconomyAgentComponent|nil, to: integer, door: FarAssetsDoor, tries: integer|nil }
function FarAssets:goOwn(d)
    if not Registry:hasEntity(d.ship) then return end
    local player = PlayerManager:getPlayer()
    local ownership = d.ship:get(Economy.Ownership)
    if player and ownership and ownership:getOwner() == player.id then
        if not d.agent then return end
        require("Modules.Travel.Systems.ExpeditionSystem"):sent(d.ship, d.to)
        self:depart(d.ship, d.agent, d.to, d.door)
        return
    end
    if require("Modules.Travel.Systems.ExpeditionSystem"):departed(d.ship) then return end
    if require("Modules.Factions.Systems.WarFrontSystem"):departed(d.ship, d.to) then return end
    d.tries = (d.tries or 0) + 1
    local isBack = require("Modules.Travel.Systems.GatePassageSystem"):comesTo(d.ship) ~= nil
    if not isBack and d.tries < OWN_TRIES then self.departing[#self.departing + 1] = d end
end

---The route of a ship that is through a wormhole to `next`: on to where its order says, when that is farther.
---@param here integer
---@param next integer
---@param agent EconomyAgentComponent
---@return integer[]
function FarAssets:routeOn(here, next, agent)
    local path, last = { here, next }, agent.command == "jump" and agent.commandSystem or next
    local rest = last ~= next and last ~= here and self:route(next, last)
    for i = 2, rest and #rest or 0 do path[#path + 1] = rest[i] end
    return path
end

---A ship of the player's on a jump order reached the gate: its order ends, and it goes on as a record
---in transit to system `to` (`jumpS` a jump of the route), live again when it arrives where the player
---is, among that system's records elsewhere (`advance`). Returns the journey, or nil with no route.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param to integer
---@param door FarAssetsDoor|nil The wormhole it went through instead of a gate, to the linked system `to`; it goes on
---from there on its order. One that went before the player's ship keeps its order to follow
---@return FarAssetsTravel|nil
function FarAssets:depart(ship, agent, to, door)
    local here = self.game and self.game.galaxySystem
    local path = here and (door and self:routeOn(here, to, agent) or self:route(here, to))
    if path then to = path[#path] end
    local isLed = door and door.leads and agent.command == "follow" or nil
    local found = path and self:collect({ [ship.id] = true })[1]
    local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
    if not isLed then AgentCommands:lift(ship, agent) end
    if not found then
        Log.Warn("FarAssets: %s can't jump for %s (%s)", tostring(ship), tostring(to), path and "not the player's" or "no route")
        return nil
    end
    SaveGame.loadSchemas()
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local record = self:write(here, found.root, found.only, now)
    local journey = { record = record, from = here, to = to, path = path, arriveAt = now + self.jumpS * (#path - 1),
        wormhole = door and door.radius, isLed = isLed }
    -- Each jump after the first takes it a full charge of its own.
    local drive = door and ship:get(require("Modules.Travel.Components").WormholeDrive)
    for leg = 2, drive and #path - 1 or 0 do
        journey.arriveAt = journey.arriveAt
            + require("Modules.Travel.Systems.WormholeDriveSystem").chargeOver(drive, path[leg], path[leg + 1])
    end
    self.travelling[#self.travelling + 1] = journey
    removeLive(found.root, found.only)
    self.notices[#self.notices + 1] = format("%s jumped for %s", record.names[1], self:systemName(to))
    Log.Info("FarAssets: %s left system %d for %d, arriving in %.0f s", record.names[1], here, to, journey.arriveAt - now)
    return journey
end

---Writes the ships of the player's that follow `leader` (the ship they fly) and are near enough to go
---through its jump with it (`carryM`), with their order, before the system they leave is torn down.
---Returns their ids, for `leave` to skip.
---@param leader Entity|nil
---@return table<integer, boolean> ids
function FarAssets:carry(leader)
    local ids = {}
    self.carried, self.carriedFrom = {}, self.game and self.game.galaxySystem
    if not leader or not Registry:hasEntity(leader) then return ids end
    -- Nobody follows a ship that is destroyed: its player goes on elsewhere (`Succession`).
    local health = leader:get(CoreComponents.Health)
    if health and health:isDestroyed() then return ids end
    local reach = require("Config.Gen.UniverseScaleConfig"):toGameUnits(self.carryM, "starSystem")
    local lp = EntityPosition.Get(leader)
    for _, r in ipairs(self:collect()) do
        local commander = PeopleManager:commanderOf(r.root)
        local agent = commander and commander:get(Economy.EconomyAgent)
        if agent and agent.command == "follow" and agent.commandTargetId == leader.id then
            local p = EntityPosition.Get(r.root)
            local dx, dy, dz = p.x - lp.x, p.y - lp.y, p.z - lp.z
            if dx * dx + dy * dy + dz * dz <= reach * reach then ids[r.root.id] = true end
        end
    end
    if not next(ids) then return ids end
    SaveGame.loadSchemas()
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    for _, r in ipairs(self:collect(ids)) do
        self.carried[#self.carried + 1] = (self:write(self.game and self.game.galaxySystem or 0, r.root, r.only, now))
    end
    Log.Info("FarAssets: %d ships follow the player through the jump", #self.carried)
    return ids
end

---Brings in the ships that went before the player's through the wormhole it opened, before the player sees the far
---end: they stand round the way out, still following.
---@param from integer
---@param frame GatePassageFrame
---@return integer count
function FarAssets:landFleet(from, frame)
    local here, now = self.game.galaxySystem, require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local WormholeDriveSystem = require("Modules.Travel.Systems.WormholeDriveSystem")
    local rot, count, waiting, landed = Quat.FromLookUp(frame.f, frame.u), 0, {}, {}
    for _, t in ipairs(self.travelling) do
        if t.isLed and t.from == from and t.to == here then
            t.record.paidTo = now
            local ship = self:load(t.record)
            local body = bodyToPlace(ship)
            if ship and body then
                count = count + 1
                body:setPos(WormholeDriveSystem:placeAt(frame, count, body:getBoundingRadius()))
                body:setRot(rot)
                body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
                landed[count] = ship
            end
        else
            waiting[#waiting + 1] = t
        end
    end
    self.travelling, self.landed = waiting, count
    if self.game.playerShip then WormholeDriveSystem:keepBeside(self.game.playerShip, landed) end
    if count > 0 then Log.Info("FarAssets: %d ships wait for the player at the far end of the wormhole", count) end
    return count
end

---Brings the ships that went through the jump with the player (`carry`) into the system they came
---to, after `leader` as it comes out of the gate: out of its mouth to their places behind it in a wedge, at its
---speed and heading, still following it (their order flies again on load).
---@param leader Entity
---@param exit OwnWormhole|nil The wormhole the leader came out of, instead of a gate
---@return Entity[] ships
function FarAssets:landCarried(leader, exit)
    local carried = self.carried or {}
    self.carried = {}
    local out = {}
    if #carried == 0 then return out end
    local PhysicsComponents = require("Modules.Physics.Components")
    local lead = leader:get(PhysicsComponents.RigidBody)
    local body = lead and lead:getRigidBody()
    if not body then return out end
    local p, rot = body:getPos(), body:getRot()
    local forward, right = rot:getForward(), rot:getRight()
    local v = body:getVelocity()
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
    local gates = self.game and self.game.gates
    local gate = gates and gates[self.carriedFrom]
    for i, record in ipairs(carried) do
        record.paidTo = now
        local ship = self:load(record)
        local sb = bodyToPlace(ship)
        if ship and sb then
            local gap = math.max(body:getBoundingRadius(), sb:getBoundingRadius()) * self.landSpacing
            local row, side = math.ceil(i / 2), (i % 2 == 1) and -1 or 1
            local back, across = gap * row, gap * row * side
            if exit then
                -- Beside the way out, after those that went first: the leader is too large to fly behind at once.
                back, across = 0, 0
                p = require("Modules.Travel.Systems.WormholeDriveSystem"):placeAt(exit.frame, (self.landed or 0) + i,
                    sb:getBoundingRadius())
            end
            sb:setPos(Position(p.x - forward.x * back + right.x * across, p.y - forward.y * back + right.y * across,
                p.z - forward.z * back + right.z * across))
            sb:setRot(rot)
            sb:setVelocity(v, Vec3f(0, 0, 0))
            GatePassageSystem:come(ship, exit or gate, nil, not exit and v or nil)
            out[#out + 1] = ship
        end
    end
    if exit then exit.came = (self.landed or 0) + #carried end
    self.landed = 0
    if exit then require("Modules.Travel.Systems.WormholeDriveSystem"):keepBeside(leader, out) end
    Log.Info("FarAssets: %d ships came through the jump with the player", #out)
    return out
end

---What the player is told of their far ships (orders carried out, arrivals), taken off the list.
---@return string[]
function FarAssets:takeNotices()
    local list = self.notices
    self.notices = {}
    return list
end

---Changes the fleet groups (`FleetGroupComponent`) of the ships kept in records: `change` gets each ship's mask
---and gives the one it has from then on.
---@param change fun(mask: integer): integer
function FarAssets:eachGroupMask(change)
    local id = EntitySerializer.PREFIX .. tostring(require("Modules.Player.Components").FleetGroup)
    local function visit(record)
        local section = record.sections and record.sections[id]
        local masks = section and section.data and section.data.columns and section.data.columns.mask
        for i, mask in pairs(masks or {}) do masks[i] = change(mask) end
    end
    for _, records in pairs(self.bySystem) do
        for _, record in ipairs(records) do visit(record) end
    end
    for _, travel in ipairs(self.travelling) do visit(travel.record) end
end

---What the player has in each system they are not in, for their lists.
---@return { system: integer, name: string, ships: integer, stations: integer, names: string[], rate: number, earned: number, lost: integer, ordered: integer, reachAt: number|nil }[]
function FarAssets:summary()
    local out = {}
    for system, records in pairs(self.bySystem) do
        local row = { system = system, name = self:systemName(system), ships = 0, stations = 0, names = {}, rate = 0,
            earned = 0, lost = 0, ordered = 0 }
        for _, r in ipairs(records) do
            row.ships, row.stations = row.ships + r.ships - (r.lost or 0), row.stations + r.stations
            local trade = r.trade
            row.rate, row.earned = row.rate + (r.rate or 0) + (trade and trade.rate or 0),
                row.earned + (r.earned or 0) + (trade and trade.made or 0)
            row.lost = row.lost + (r.lost or 0)
            for _, n in ipairs(r.names) do row.names[#row.names + 1] = n end
            if r.order then
                row.ordered = row.ordered + 1
                row.reachAt = math.max(row.reachAt or 0, r.order.reachAt)
            end
        end
        out[#out + 1] = row
    end
    table.sort(out, function(a, b) return a.system < b.system end)
    return out
end

---The player's working stations in the systems they are not in, by system: what each holds, and makes an hour.
---@return { name: string, where: string, credits: number, rate: number|nil }[]
function FarAssets:stations()
    local systems, out = {}, {}
    for system in pairs(self.bySystem) do systems[#systems + 1] = system end
    table.sort(systems)
    for _, system in ipairs(systems) do
        for _, record in ipairs(self.bySystem[system]) do
            if record.credits then
                out[#out + 1] = { name = record.names[1] or "Station", where = self:systemName(system),
                    credits = record.credits + (record.trade and math.floor(record.trade.made) or 0),
                    rate = record.trade and record.trade.rate * 3600 }
            end
        end
    end
    return out
end

---The far ships flying between systems on an order, the soonest to arrive first.
---@return { name: string, from: integer, to: integer, arriveAt: number }[]
function FarAssets:journeys()
    local out = {}
    for _, t in ipairs(self.travelling) do
        if t.record.ships - (t.record.lost or 0) > 0 then
            out[#out + 1] = { name = t.record.names[1], from = t.from, to = t.to, arriveAt = t.arriveAt }
        end
    end
    table.sort(out, function(a, b) return a.arriveAt < b.arriveAt end)
    return out
end

return FarAssets()

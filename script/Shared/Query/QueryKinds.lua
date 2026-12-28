-- The kinds of things the world query finds (`Query`): each says how to list its candidates cheaply,
-- how to key one (a stable number, for ordering them the same way every time), whether one still
-- exists, how to find one again by its key (`find`, for a saved role), and the properties a selector can test, each a typed getter with a cost (1 cheap, 2 reads a
-- hold or a log, 3 walks a market) so the cheap tests run first. A property with `params` takes
-- arguments from its clause (`buys` takes an `item`).
--
-- Kinds and properties are registered here; a kind's candidates are whatever its `list` gives (an
-- entity, or a plain record such as a danger hotspot).

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local EntityPosition = require("Shared.Helpers.EntityPosition")

---@alias QueryValueType "position"|"entity"|"number"|"string"|"boolean"|"items"|"item"

---@class QueryProperty
---@field type QueryValueType
---@field cost integer 1, 2 or 3
---@field params string[]|nil The clause fields it takes as arguments
---@field get fun(candidate: any, ctx: QueryContext, args: table|nil): any

---@class QueryKind
---@field name string
---@field list fun(ctx: QueryContext): any[]
---@field key fun(candidate: any): integer
---@field entities boolean Its candidates are entities (keyed by their id)
---@field exists fun(candidate: any): boolean
---@field find fun(key: integer): any|nil The candidate with this key, if it still exists
---@field props table<string, QueryProperty>

---@class QueryKinds
local QueryKinds = {}

---@type table<string, QueryKind>
local kinds = {}

-- Lazily: the modules require much of the game.
local function M(path) return require(path) end

---@param name string
---@param def table { list, key?, exists?, find?, props? } Without `key`, `exists` and `find` its candidates are entities
---@return QueryKind
function QueryKinds.register(name, def)
    assert(not kinds[name], "QueryKinds: " .. name .. " is registered already")
    local kind = {
        name = name, list = def.list, entities = def.key == nil,
        key = def.key or function(e) return e.id end,
        exists = def.exists or function(e) return Registry:hasEntity(e) end,
        find = def.find or function(id)
            local entity = Entity(id)
            return Registry:hasEntity(entity) and entity or nil
        end,
        props = {},
    }
    kinds[name] = kind
    for propName, prop in pairs(def.props or {}) do QueryKinds.addProperty(name, propName, prop) end
    return kind
end

---@param kindName string
---@param name string
---@param prop QueryProperty
function QueryKinds.addProperty(kindName, name, prop)
    local kind = assert(kinds[kindName], "QueryKinds: no kind " .. tostring(kindName))
    assert(not kind.props[name], "QueryKinds: " .. kindName .. "." .. name .. " is registered already")
    assert(prop.type and prop.get, "QueryKinds: " .. kindName .. "." .. name .. " needs a type and a getter")
    kind.props[name] = { type = prop.type, cost = prop.cost or 1, params = prop.params, get = prop.get }
end

---@param name string
---@return QueryKind|nil
function QueryKinds.get(name)
    return kinds[name]
end

---@return string[] names The registered kinds, sorted
function QueryKinds.names()
    local names = {}
    for name in pairs(kinds) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- Shared getters -------------------------------------------------------------------------------------

local function alive(entity)
    return entity ~= nil and Registry:hasEntity(entity) and entity or nil
end

local function aliveId(id)
    return id and alive(Entity(id)) or nil
end

local function nameOf(entity)
    local name = alive(entity) and entity:get(M("Modules.Core.Components.NameComponent"))
    return name and name:getName() or nil
end

---A place's name as the player knows it (`DiscoveryThings.shownName`): its own once surveyed, its kind
---once located, `unknown` before; its own with discovery off.
local function knownNameOf(unknown)
    return function(entity)
        local own = nameOf(entity)
        if not M("Modules.Discovery.Managers.Knowledge"):enabled() then return own end
        return M("Modules.Discovery.Managers.DiscoveryThings").shownName(entity, own or unknown) or unknown
    end
end

local function factionOf(entity)
    return M("Modules.Factions.Managers.FactionManager"):factionOf(entity)
end

---The faction whose enemies the player's are (`FactionManager:sideOf`), nil for an independent's.
local function playerFaction(ctx)
    return ctx.player and M("Modules.Factions.Managers.FactionManager"):sideOf(ctx.player) or nil
end

local function hostileToPlayer(faction, ctx)
    return M("Modules.Factions.Managers.FactionManager"):isHostile(faction, playerFaction(ctx))
end

---Where an entity is: a virtual thing (a wreck far from the camera) by its virtual body, else its
---rigid body or transform.
---@param entity Entity
---@return Position
function QueryKinds.positionOf(entity)
    local Presence = M("Modules.Presence")
    local virtual = entity:get(Presence.Components.VirtualBody)
    local body = virtual and Presence.System:bodyOf(entity)
    if body then return body:getPos() end
    if virtual then return virtual:getPosition() end
    return EntityPosition.Get(entity)
end

local function startPrice(itemId)
    return M("Shared.Economy.StartPrices"):of(itemId) or 0
end

local function cargoOfInventory(entity)
    local Economy = M("Modules.Economy.Components")
    local InventoryManager = M("Modules.Economy.Managers.InventoryManager")
    local inventory = entity:get(Economy.Inventory)
    local cargo = {}
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        local units = InventoryManager:count(inventory, itemId)
        if units > 0 then cargo[itemId] = units end
    end
    return cargo
end

local function valueOf(cargo)
    local value = 0
    for itemId, units in pairs(cargo) do value = value + units * startPrice(itemId) end
    return value
end

---The most valuable item in `cargo` by its whole value, nil when empty; ties by the lower id.
local function topOf(cargo)
    local best, bestValue = nil, -1
    for itemId, units in pairs(cargo) do
        local value = units * startPrice(itemId)
        if value > bestValue or (value == bestValue and itemId < best) then best, bestValue = itemId, value end
    end
    return best
end

local function agentOf(ship)
    return M("Modules.People.Managers.PeopleManager"):commandOf(ship, M("Modules.Economy.Components").EconomyAgent)
end

local function job(ship) local agent = agentOf(ship) return agent and agent.job end

local function marketOf(station)
    return station:get(M("Modules.Economy.Components").Marketplace)
end

---How many ships and stations hostile to the player are within `range` metres of `entity`, itself not counted.
local function hostilesNear(entity, range, ctx)
    local SpawnerSystem = M("Modules.Spawning.Systems.SpawnerSystem")
    local at = QueryKinds.positionOf(entity)
    local reach = M("Config.Gen.UniverseScaleConfig"):toGameUnits(range, "starSystem")
    local n = 0
    for _, list in ipairs({ SpawnerSystem:getAgents(), SpawnerSystem:getStations() }) do
        for _, other in ipairs(list) do
            local e = alive(other.entity)
            if e and e.id ~= entity.id and hostileToPlayer(factionOf(e), ctx)
                and QueryKinds.positionOf(e):distance(at) <= reach then
                n = n + 1
            end
        end
    end
    return n
end

---The best price `station`'s market bids (`side` "bids") or asks ("asks") for `item`, nil for none.
local function bestPrice(station, item, side)
    local market = marketOf(station)
    if not market or not item then return nil end
    local MarketplaceSystem = M("Modules.Economy.Systems.MarketplaceSystem")
    if side == "bids" then return MarketplaceSystem:getBestBidPrice(market:getBids(), item) end
    return MarketplaceSystem:getBestAskPrice(market:getAsks(), item)
end

local function logOf(wreck) return wreck:get(M("Modules.Salvage.Components").WreckLog) end

local function fromLog(field)
    return function(wreck) local log = logOf(wreck) return log and alive(log[field]) or nil end
end

local function hotspotPosition(spot) return Position(spot.x, spot.y, spot.z) end

-- The built-in kinds --------------------------------------------------------------------------------

QueryKinds.register("ship", {
    list = function()
        local out = {}
        for _, ship in ipairs(M("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
            if alive(ship.entity) then out[#out + 1] = ship.entity end
        end
        return out
    end,
    props = {
        position = { type = "position", get = QueryKinds.positionOf },
        name = { type = "string", get = nameOf },
        faction = { type = "entity", get = factionOf },
        kind = { type = "string", get = function(e) local a = agentOf(e) return a and a.kind end },
        armed = { type = "boolean", get = function(e)
            local a = agentOf(e)
            local def = a and M("Shared.Definitions.ShipKindDefs")[a.kind]
            return def ~= nil and def.armed == true
        end },
        miner = { type = "boolean", get = function(e)
            local a = agentOf(e)
            local def = a and M("Shared.Definitions.ShipKindDefs")[a.kind]
            return def ~= nil and def.miningLaser == true
        end },
        jobKind = { type = "string", get = function(e) local j = job(e) return j and j.kind end },
        jobItem = { type = "item", get = function(e) local j = job(e) return j and j.itemId end },
        jobFrom = { type = "entity", get = function(e) local j = job(e) return j and aliveId(j.source) end },
        jobTo = { type = "entity", get = function(e) local j = job(e) return j and aliveId(j.destination) end },
        cargo = { type = "items", cost = 2, get = cargoOfInventory },
        cargoValue = { type = "number", cost = 2, get = function(e) return valueOf(cargoOfInventory(e)) end },
        cargoTop = { type = "item", cost = 2, get = function(e) return topOf(cargoOfInventory(e)) end },
        laden = { type = "boolean", cost = 2, get = function(e) return next(cargoOfInventory(e)) ~= nil end },
        hostileToPlayer = { type = "boolean", get = function(e, ctx) return hostileToPlayer(factionOf(e), ctx) end },
        -- A marauder's, not a hostile realm's.
        pirate = { type = "boolean", get = function(e)
            local faction = factionOf(e)
            return faction ~= nil and M("Modules.Factions.Managers.FactionManager"):isMarauders(faction)
        end },
        -- A raider that stays where it is, for want of prey (`CombatAgentSystem:liesInWait`).
        inWait = { type = "boolean", get = function(e)
            return M("Modules.Factions.Systems.CombatAgentSystem"):liesInWait(e)
        end },
        waitLeftS = { type = "number", get = function(e)
            return M("Modules.Factions.Systems.CombatAgentSystem"):waitLeftS(e)
        end },
        -- Not shot down: a destroyed ship is still listed while it dies.
        intact = { type = "boolean", get = function(e)
            local health = e:get(M("Modules.Core.Components").Health)
            return not (health and health:isDestroyed())
        end },
        hostilesNear = { type = "number", cost = 3, params = { "range" },
            get = function(e, ctx, args) return hostilesNear(e, args.range, ctx) end },
    },
})

-- Each station's kind by its entity id, built again when the spawner's station list changes.
local stationKinds = { list = nil, count = -1, byId = {} }
local function stationKindOf(e)
    local stations = M("Modules.Spawning.Systems.SpawnerSystem"):getStations()
    if stationKinds.list ~= stations or stationKinds.count ~= #stations then
        stationKinds.list, stationKinds.count, stationKinds.byId = stations, #stations, {}
        for _, station in ipairs(stations) do stationKinds.byId[station.entity.id] = station.kind end
    end
    return stationKinds.byId[e.id]
end

QueryKinds.register("station", {
    list = function()
        local out = {}
        for _, station in ipairs(M("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
            if alive(station.entity) and marketOf(station.entity) then out[#out + 1] = station.entity end
        end
        return out
    end,
    props = {
        position = { type = "position", get = QueryKinds.positionOf },
        name = { type = "string", get = knownNameOf("an unknown station") },
        faction = { type = "entity", get = factionOf },
        kind = { type = "string", get = stationKindOf },
        threat = { type = "number", get = function(e) return M("Modules.Factions.Systems.ThreatSystem"):threatOf(e) end },
        hostileToPlayer = { type = "boolean", get = function(e, ctx) return hostileToPlayer(factionOf(e), ctx) end },
        -- The name of the faction it belongs to, nil for an independent's.
        realm = { type = "string", get = function(e) return nameOf(factionOf(e)) end },
        -- The credits of whoever pays its bills.
        funds = { type = "number", get = function(e)
            return M("Modules.Economy.Managers.AccountManager"):balanceOf(e)
        end },
        -- Of what the player's ship carries, the most valuable item it bids for, nil for none.
        buysHeld = { type = "item", cost = 3, get = function(e, ctx)
            local wanted = {}
            for itemId, units in pairs(ctx.player and cargoOfInventory(ctx.player) or {}) do
                if (bestPrice(e, itemId, "bids") or 0) >= 1 then wanted[itemId] = units end
            end
            return topOf(wanted)
        end },
        -- The best price it bids for an item (what it pays), nil when it bids none.
        buys = { type = "number", cost = 3, params = { "item" },
            get = function(e, _, args) return bestPrice(e, args.item, "bids") end },
        -- The best price it asks for an item (what it charges), nil when it sells none.
        sells = { type = "number", cost = 3, params = { "item" },
            get = function(e, _, args) return bestPrice(e, args.item, "asks") end },
    },
})

-- Where goods are hauled to: the stations, and the building sites that buy their material, themselves or at the depot
-- beside them. It reads as a station does.
QueryKinds.register("depot", {
    list = function()
        local spawner, out = M("Modules.Spawning.Systems.SpawnerSystem"), {}
        for _, list in ipairs({ spawner:getStations(), spawner.sites, spawner.depots }) do
            for _, station in ipairs(list) do
                if alive(station.entity) and marketOf(station.entity) then out[#out + 1] = station.entity end
            end
        end
        return out
    end,
    props = kinds.station.props,
})

QueryKinds.register("wreck", {
    list = function()
        local out = {}
        for _, wreck in ipairs(M("Modules.Salvage.Systems.WreckSystem"):getWrecks()) do
            if alive(wreck) then out[#out + 1] = wreck end
        end
        return out
    end,
    props = {
        position = { type = "position", get = QueryKinds.positionOf },
        name = { type = "string", get = nameOf },
        cargo = { type = "items", cost = 2, get = function(e)
            local cargo = {}
            for itemId, units in pairs(e:get(M("Modules.Salvage.Components").Wreck):getCargo()) do
                if units > 0 then cargo[itemId] = units end
            end
            return cargo
        end },
        hasLog = { type = "boolean", get = function(e) return logOf(e) ~= nil end },
        -- What its log tells of its ship (nil without a log).
        shipName = { type = "string", get = function(e) local log = logOf(e) return log and log.name end },
        victimFaction = { type = "entity", get = fromLog("faction") },
        killer = { type = "entity", get = fromLog("killer") },
        killerName = { type = "string", get = function(e) local log = logOf(e) return log and log.killerName end },
        killerFaction = { type = "entity", get = fromLog("killerFaction") },
        jobKind = { type = "string", get = function(e) local log = logOf(e) return log and log.jobKind end },
        jobItem = { type = "item", get = function(e) local log = logOf(e) return log and log.jobItem end },
        jobFrom = { type = "entity", get = fromLog("jobFrom") },
        jobTo = { type = "entity", get = fromLog("jobTo") },
        lostCargo = { type = "items", cost = 2, get = function(e) local log = logOf(e) return log and log.cargo or {} end },
        -- Of what its ship carried, what the wreck still holds (its log's cargo, not the hull's scrap).
        carried = { type = "items", cost = 2, get = function(e)
            local log, out = logOf(e), {}
            if not log then return out end
            local wreck = e:get(M("Modules.Salvage.Components").Wreck)
            for itemId in pairs(log.cargo or {}) do
                local units = wreck:countOf(itemId)
                if units > 0 then out[itemId] = units end
            end
            return out
        end },
        age = { type = "number", get = function(e)
            local log = logOf(e)
            return log and (M("Modules.Economy.Systems.MarketplaceSystem"):now() - log.lostAt) or nil
        end },
    },
})
-- Values over a wreck's hold, its cargo as it is now.
local wreckKind = kinds.wreck
QueryKinds.addProperty("wreck", "cargoValue", { type = "number", cost = 2,
    get = function(e, ctx) return valueOf(wreckKind.props.cargo.get(e, ctx)) end })
QueryKinds.addProperty("wreck", "cargoTop", { type = "item", cost = 2,
    get = function(e, ctx) return topOf(wreckKind.props.cargo.get(e, ctx)) end })
QueryKinds.addProperty("wreck", "carriedTop", { type = "item", cost = 2,
    get = function(e, ctx) return topOf(wreckKind.props.carried.get(e, ctx)) end })

QueryKinds.register("field", {
    list = function()
        local out = {}
        for index, spec in ipairs(M("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
            out[#out + 1] = { index = index, spec = spec }
        end
        return out
    end,
    key = function(field) return field.index end,
    exists = function(field)
        local fields = M("Modules.Spawning.Systems.SpawnerSystem").fields
        return fields ~= nil and fields[field.index] == field.spec
    end,
    find = function(index)
        local spec = (M("Modules.Spawning.Systems.SpawnerSystem").fields or {})[index]
        return spec and { index = index, spec = spec } or nil
    end,
    props = {
        -- Where its ore is.
        position = { type = "position", get = function(f) return M("Shared.Helpers.OreField").mark(f.spec) end },
        -- As the player knows it: the name it has (`NamedPlaces`) once surveyed.
        name = { type = "string", get = function(f)
            local known = QueryKinds.knownLevel("field", f) >= M("Shared.Definitions.DiscoveryDefs").Level.Surveyed
            return known and f.spec.name or "an ore field"
        end },
        item = { type = "item", get = function(f) return f.spec.item end },
        rocks = { type = "number", get = function(f) return f.spec.count end },
        -- Whether a station that is not hostile to the player bids for its ore.
        wanted = { type = "boolean", cost = 4, get = function(f, ctx)
            for _, station in ipairs(M("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
                local e = alive(station.entity)
                if e and (bestPrice(e, f.spec.item, "bids") or 0) >= 1 and not hostileToPlayer(factionOf(e), ctx) then
                    return true
                end
            end
            return false
        end },
    },
})

QueryKinds.register("hotspot", {
    list = function()
        local out = {}
        for _, spot in ipairs(M("Modules.Factions.Systems.ThreatSystem"):getHotspots()) do out[#out + 1] = spot end
        return out
    end,
    key = function(spot) return spot.id end,
    exists = function(spot)
        for _, other in ipairs(M("Modules.Factions.Systems.ThreatSystem"):getHotspots()) do
            if other == spot then return true end
        end
        return false
    end,
    find = function(id) return M("Modules.Factions.Systems.ThreatSystem"):getHotspot(id) end,
    props = {
        position = { type = "position", get = hotspotPosition },
        danger = { type = "number", get = function(s) return s.danger end },
        -- Whom it hurt (whose ships were attacked there).
        faction = { type = "entity", get = function(s) return alive(s.faction) end },
        incidents = { type = "number", get = function(s) return s.incidents or 0 end },
    },
})

-- A zone is a sphere of space (`ZoneSphere`): one riding on a star, planet or moon, a storm, or one
-- placed on its own. A zone of another shape is not listed, since nothing can be measured against it.
local function zoneRadius(zone) return M("Shared.Helpers.ZoneSphere").radius(zone) end
local function stormOf(zone) return zone:get(M("Modules.Weather.Components").Storm) end

-- What an admiral's order is about (`CommissionMissions`): a ship, a station or a gate. It is given, never looked
-- for, so none is listed.
QueryKinds.register("orderTarget", {
    list = function() return {} end,
    props = {
        position = { type = "position", get = QueryKinds.positionOf },
        name = { type = "string", get = nameOf },
    },
})

QueryKinds.register("zone", {
    list = function()
        local out = {}
        for zone in Registry:view(M("Modules.Spatial.Components").Zone) do
            if zoneRadius(zone) then out[#out + 1] = zone end
        end
        return out
    end,
    props = {
        position = { type = "position", get = function(z) return M("Shared.Helpers.ZoneSphere").centre(z) end },
        radius = { type = "number", get = zoneRadius },
        -- Its own name, else the name of what it rides on.
        name = { type = "string", get = function(z)
            return nameOf(z) or nameOf(M("Shared.Helpers.ZoneSphere").carrier(z))
        end },
        -- The star, planet or moon it rides on, nil for one placed on its own.
        carrier = { type = "entity", get = function(z) return alive(M("Shared.Helpers.ZoneSphere").carrier(z)) end },
        -- The extra path cost of each metre inside it, 0 for none.
        pathCost = { type = "number", get = function(z)
            local cost = z:get(M("Modules.Navigation.Components").PathCost)
            return cost and cost:getCost() or 0
        end },
        storm = { type = "boolean", get = function(z) return stormOf(z) ~= nil end },
        -- A storm's severity (0..1), nil for a zone that isn't a storm.
        severity = { type = "number", get = function(z) local s = stormOf(z) return s and s.severity end },
        -- Whether the player's ship is inside it now.
        holdsPlayer = { type = "boolean", get = function(z, ctx)
            local radius = zoneRadius(z)
            return ctx.player ~= nil and radius ~= nil
                and M("Shared.Helpers.ZoneSphere").contains(z, radius, QueryKinds.positionOf(ctx.player))
        end },
    },
})

QueryKinds.register("faction", {
    list = function() return M("Modules.Factions.Managers.FactionManager"):all() end,
    props = {
        name = { type = "string", get = function(f) return f:get(M("Modules.Factions.Components").Faction):getName() end },
        isMarauders = { type = "boolean", get = function(f) return M("Modules.Factions.Managers.FactionManager"):isMarauders(f) end },
        hostileToPlayer = { type = "boolean", get = function(f, ctx) return hostileToPlayer(f, ctx) end },
    },
})

-- A project with a contract on the job board (doc/script/projects.md): the work, its pay and where it is.
local function contractOf(project)
    local data = project:get(M("Modules.Projects.Components").Project)
    return data and data.contract, data
end

-- The entity a contract is about: a haul's or patrol's station, an escort's ward, a bounty's target.
local function contractTarget(project)
    local c = contractOf(project)
    return c and aliveId(c.station or c.ward or c.entity) or nil
end

QueryKinds.register("contract", {
    list = function()
        local out = {}
        for project, data in Registry:view(M("Modules.Projects.Components").Project) do
            if data.contract then out[#out + 1] = project end
        end
        return out
    end,
    props = {
        contractKind = { type = "string", get = function(p) local c = contractOf(p) return c and c.kind end },
        -- What it is, in a few words: "Patrol at Ceres Station", "Bounty on Kestrel".
        name = { type = "string", get = function(p)
            local c = contractOf(p)
            if not c then return nil end
            if c.kind == "photo" then
                return "Photo of " .. M("Modules.Missions.Sources.PhotoMissions").describe(c)
            end
            local target = contractTarget(p)
            local words = { haul = "Delivery to", bounty = "Bounty on", patrol = "Patrol at", escort = "Escort of",
                recover = "Recovery for", rescue = "Rescue of" }
            if words[c.kind] and target then
                return words[c.kind] .. " " .. M("Shared.Helpers.EntityName").within(target, "?")
            end
            return c.kind == "sweep" and "Sweep of a danger spot" or c.kind == "scout" and "Scouting a region" or c.kind
        end },
        open = { type = "boolean", get = function(p) local c, data = contractOf(p) return c ~= nil and data:isOpen() end },
        owner = { type = "entity", get = function(p) local _, data = contractOf(p) return data and aliveId(data.ownerId) end },
        pay = { type = "number", get = function(p) local c = contractOf(p) return c and (c.payout or c.fee) end },
        item = { type = "item", get = function(p) local c = contractOf(p) return c and c.item end },
        target = { type = "entity", get = contractTarget },
        -- A recovery's wreck.
        wreck = { type = "entity", get = function(p) local c = contractOf(p) return c and aliveId(c.wreck) end },
        -- The units still wanted: a haul's (`ProjectMethods.stillWanted`), a recovery's still to bring in.
        units = { type = "number", cost = 2, get = function(p)
            local c, data = contractOf(p)
            if not c then return nil end
            if c.kind == "haul" then return M("Modules.Projects.Managers.ProjectMethods").stillWanted(data) end
            if c.kind == "recover" then return data.target.quantity - (data.target.recovered or 0) end
            return nil
        end },
        -- A scouting or recovery region's radius, in game units.
        radius = { type = "number", get = function(p) local c = contractOf(p) return c and c.radius end },
        position = { type = "position", cost = 2, get = function(p)
            local c = contractOf(p)
            if not c then return nil end
            if c.spot then
                local spot = M("Modules.Factions.Systems.ThreatSystem"):getHotspot(c.spot)
                return spot and hotspotPosition(spot)
            end
            if c.x then return Position(c.x, c.y, c.z) end
            local target = contractTarget(p)
            return target and QueryKinds.positionOf(target)
        end },
    },
})

-- What the player knows of a thing (`Knowledge`), for the selector's `known` gate and the `known`
-- property: by its entity for the things discovery keeps, by its index for a field; mapped for
-- everything else (ships, wrecks, contracts) and with discovery off.
local KNOWN_SPACE = { station = "entity", body = "entity", zone = "entity", signal = "entity", field = "field" }

---How well the player knows `candidate` of `kindName`: a `DiscoveryDefs.Level`.
---@param kindName string
---@param candidate any
---@return integer
function QueryKinds.knownLevel(kindName, candidate)
    local Knowledge = M("Modules.Discovery.Managers.Knowledge")
    local space = KNOWN_SPACE[kindName]
    if not space or not Knowledge:enabled() then return M("Shared.Definitions.DiscoveryDefs").Level.Mapped end
    return Knowledge:levelOf(space, kinds[kindName].key(candidate))
end

---Tells the player of `candidate` of `kindName`: known as if surveyed from now on, if it is a kind of
---thing there is something to know of.
---@param kindName string
---@param candidate any
function QueryKinds.tell(kindName, candidate)
    local space = KNOWN_SPACE[kindName]
    if not space or candidate == nil then return end
    M("Modules.Discovery.Managers.Knowledge"):learn(space, kinds[kindName].key(candidate),
        M("Shared.Definitions.DiscoveryDefs").Level.Surveyed, "told", kindName)
end

QueryKinds.register("signal", {
    list = function()
        local out = {}
        for entity in Registry:view(M("Modules.Discovery.Components").Signal) do out[#out + 1] = entity end
        return out
    end,
    props = {
        position = { type = "position", get = function(e) return e:get(M("Modules.Discovery.Components").Signal):position() end },
        -- As the player knows it: its name once surveyed, its kind once located.
        name = { type = "string", get = function(e)
            return knownNameOf("an unknown signal")(e)
        end },
        -- "ruins", "wreckage", "battlefield", "cache", "beacon", "cradle", "capital", "fleet" or "distress".
        type = { type = "string", get = function(e) return e:get(M("Modules.Discovery.Components").Signal).kind end },
        radius = { type = "number", get = function(e) return e:get(M("Modules.Discovery.Components").Signal).radius end },
        strength = { type = "number", get = function(e) return e:get(M("Modules.Discovery.Components").Signal).strength end },
        transient = { type = "boolean", get = function(e) return e:get(M("Modules.Discovery.Components").Signal).endsAt ~= nil end },
        -- The legend of the past it is the place of (its id), nil for any other.
        legend = { type = "number", get = function(e)
            return e:get(M("Modules.Discovery.Components").Signal).legend
        end },
        examined = { type = "boolean", get = function(e) return e:get(M("Modules.Discovery.Components").Signal).examined end },
        -- A lasting one's key in its system (`DiscoveryDefs.FirstFind`: the game's first find), nil for a transient one.
        key = { type = "string", get = function(e) return e:get(M("Modules.Discovery.Components").Signal).key end },
        -- Seconds until a transient signal ends (nil for a lasting one).
        timeLeft = { type = "number", get = function(e)
            local endsAt = e:get(M("Modules.Discovery.Components").Signal).endsAt
            return endsAt and (endsAt - M("Modules.Economy.Systems.MarketplaceSystem"):now()) or nil
        end },
    },
})

local function subtypeOf(entity)
    local kind = entity:get(M("Modules.Core.Components").Type)
    return kind and kind:getSubtype() or nil
end

-- What the history remembers (`Shared.History.Legends`): a battle, or what a war left.
local function pastModel()
    local last = M("Modules.History").Genesis.last
    return last and last.model
end

QueryKinds.register("legend", {
    list = function()
        local out, model = {}, pastModel()
        for i, legend in ipairs(model and model.legends or {}) do out[i] = legend end
        return out
    end,
    key = function(l) return l.id end,
    exists = function(l) return M("Modules.Discovery.Managers.LegendTrail").legendOf(l.id) ~= nil end,
    find = function(id) return M("Modules.Discovery.Managers.LegendTrail").legendOf(id) end,
    props = {
        id = { type = "number", get = function(l) return l.id end },
        name = { type = "string", get = function(l) return M("Shared.History.Legends").title(l) end },
        -- "battle", "capital", "fleet" or "cache".
        type = { type = "string", get = function(l) return l.kind end },
        system = { type = "number", get = function(l) return l.system end },
        systemName = { type = "string", get = function(l)
            return M("Shared.History.Narrator").systemName(pastModel(), l.system)
        end },
        year = { type = "number", get = function(l) return l.year end },
    },
})

-- What the history left behind in a system (`CivRemnant`): ruins, a broken haven, a battlefield, wreckage. Ruins
-- someone settled in again are gone.
QueryKinds.register("remnant", {
    list = function()
        local out, model = {}, pastModel()
        for _, remnant in ipairs(model and model.remnants or {}) do
            if not remnant.resettled then out[#out + 1] = remnant end
        end
        return out
    end,
    key = function(r) return r.id end,
    exists = function(r)
        local model = pastModel()
        return model ~= nil and model.remnants[r.id] == r and not r.resettled
    end,
    find = function(id)
        local model = pastModel()
        return model and model.remnants[id] or nil
    end,
    props = {
        id = { type = "number", get = function(r) return r.id end },
        name = { type = "string", get = function(r)
            return M("Shared.History.LocalHistory").remnantName(pastModel(), r)
        end },
        -- What happened there, as a sentence.
        story = { type = "string", get = function(r)
            local place = { kind = r.kind, system = r.system, remnant = r }
            return M("Shared.History.LocalHistory").placeText(pastModel(), place)
        end },
        type = { type = "string", get = function(r) return r.kind end },
        system = { type = "number", get = function(r) return r.system end },
        systemName = { type = "string", get = function(r)
            return M("Shared.History.Narrator").systemName(pastModel(), r.system)
        end },
        -- The `key` of its signal in that system.
        signalKey = { type = "string", get = function(r) return "remnant:" .. r.id end },
    },
})

QueryKinds.register("body", {
    list = function()
        local Celestial = M("Modules.CelestialObjects.Components")
        local out = {}
        for _, marker in ipairs({ Celestial.Star, Celestial.Planet, Celestial.Moon }) do
            for entity in Registry:view(marker) do out[#out + 1] = entity end
        end
        return out
    end,
    props = {
        position = { type = "position", get = QueryKinds.positionOf },
        name = { type = "string", get = knownNameOf("an unknown body") },
        type = { type = "string", get = function(e)
            local Celestial = M("Modules.CelestialObjects.Components")
            if e:get(Celestial.Star) then return "star" end
            if e:get(Celestial.Planet) then return "planet" end
            return "moon"
        end },
        -- A planet's type (`Enums.Gen.PlanetTypes`), a star's (`Enums.Gen.StarTypes`); nil for another body.
        planetType = { type = "string", get = function(e)
            return e:get(M("Modules.CelestialObjects.Components").Planet) and subtypeOf(e) or nil
        end },
        starType = { type = "string", get = function(e)
            return e:get(M("Modules.CelestialObjects.Components").Star) and subtypeOf(e) or nil
        end },
        ringed = { type = "boolean", cost = 2, get = function(e)
            local Celestial = M("Modules.CelestialObjects.Components")
            local Parent = M("Modules.Core.Components").Parent
            for ring in Registry:view(Celestial.AsteroidRing) do
                local parent = ring:get(Parent)
                local planet = parent and parent:getParent()
                if planet and planet.id == e.id then return true end
            end
            return false
        end },
    },
})

return QueryKinds

local Registry = require("Core.ECS.Registry")
local QueryKinds = require("Shared.Query.QueryKinds")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")

-- Design: doc/script/missions.md

---The ways on from the guided start (the `Ways` source), offered side by side once it is through: a second ship,
---the service of a realm, a station of the player's own. Each says what it costs, or what it asks for, and what to
---do first; none of them is followed until the player says so. A way the player has gone already is not offered,
---nor one this system has no place for.
---
---Their prices are the world's, read again every `READ_S`: what a shipyard asks, what a building would cost here.
---@class WayMissions
local WayMissions = {}

local SOURCE = "Ways"
local READ_S = 10

---@class Way
---@field cost (fun(view: MissionView): number|nil, string|nil)|nil The credits it takes, and what for
---@field ready (fun(view: MissionView): string|nil)|nil What it still asks for besides, as a line; nil for nothing
---@field taken fun(): boolean Whether the player has gone it
---@type table<string, Way>
local ways = {}

---The credits a way takes, read at most every `READ_S` while a step asks for it.
local costs = setmetatable({}, { __mode = "k" })
local function costOf(step, view)
    local way, now, read = ways[step.way], MarketplaceSystem:now(), costs[step]
    if not way.cost then return nil, nil end
    if not read or now < read.at or now - read.at > READ_S then
        read = { at = now }
        read.cost, read.what = way.cost(view)
        costs[step] = read
    end
    return read.cost, read.what
end

---@param n number
---@return string
local function money(n) return require("UI.HmGui.Views.Gameplay.Docked.Style").thousands(n) .. " cr" end

local function credits() return AccountManager:balanceOf(PlayerManager:getPlayer()) end

-- What a way (`way`) takes is there: the player has the credits, and what else it asks for. Done as well once they
-- have gone it.
MissionSteps.register("Afford", {
    check = function(step, view)
        local way = ways[step.way]
        if way.taken() then return "done" end
        if way.ready and way.ready(view) then return nil end
        if not way.cost then return "done" end
        local cost = costOf(step, view)
        return cost and credits() >= cost and "done" or nil
    end,
    mark = function(step, view)
        local position = MissionSteps.positionOf(view, step.role)
        return position and { entity = MissionSteps.thing(view, step.role), position = position } or nil
    end,
    progress = function(step, view)
        local cost = costOf(step, view)
        return cost and cost > 0 and math.min(1, credits() / cost) or nil
    end,
    line = function(step, view)
        local way = ways[step.way]
        local asks = way.ready and way.ready(view)
        if asks then return asks end
        local cost, what = costOf(step, view)
        return cost and string.format("Earn %s for %s: you have %s", money(cost), what, money(credits())) or nil
    end,
    text = "Ask what it costs",
})

-- The player has gone the way (`way`).
MissionSteps.register("Go", {
    check = function(step) return ways[step.way].taken() and "done" or nil end,
    mark = function(step, view)
        local position = MissionSteps.positionOf(view, step.role)
        return position and { entity = MissionSteps.thing(view, step.role), position = position } or nil
    end,
    text = "Do it",
})

---Adds a way: its mission, and what `Afford` and `Go` ask of it.
---@param name string
---@param way Way
---@param def table The mission kind, without its `id`, `source` and first step
local function add(name, way, def)
    ways[name] = way
    def.id, def.source = "Way" .. name, "tutorial"
    local role = def.roles[1] and def.roles[1].name
    def.steps = { { kind = "Afford", way = name, role = role },
        { kind = "Go", way = name, role = role, text = def.go } }
    def.go = nil
    MissionDefs.register(def)
end

---The nearest station that isn't hostile and for which the property `prop` holds.
local function stationWhere(prop)
    return { name = "station", tells = true, select = { kind = "station", near = "player", order = "nearest",
        where = { { "hostileToPlayer", is = false }, { prop } } } }
end

-- A second ship ---------------------------------------------------------------------------------------

local function shipyard() return require("Modules.Player.Managers.PlayerShipyard") end

QueryKinds.addProperty("station", "sellsShips", { type = "boolean", cost = 2, get = function(station)
    return shipyard().hullAt(station, shipyard().Kinds[1]) ~= nil
end })

add("Ship", {
    cost = function(view)
        local station, best = view.ctx.roles.station, nil
        for _, offer in ipairs(station and shipyard():offers(station) or {}) do
            if offer.price and not offer.needs and (not best or offer.price < best.price) then best = offer end
        end
        return best and best.price, best and "a " .. best.kind
    end,
    taken = function() return #require("Modules.Player.Managers.PlayerFleet"):ships() > 0 end,
}, {
    title = "A second ship", text = "{station} sells ships. One of your own, with its captain, works while you fly.",
    roles = { stationWhere("sellsShips") },
    go = "Buy it at {station}: Shipyard",
})

-- The service of a realm --------------------------------------------------------------------------------

local function commission() return require("Modules.Player.Managers.PlayerCommission") end

QueryKinds.addProperty("station", "takesPilots", { type = "boolean", cost = 2, get = function(station)
    return (commission():offerAt(station)) ~= nil
end })

add("Realm", {
    ready = function(view)
        local station = view.ctx.roles.station
        if not station then return nil end
        local Reputation = require("Modules.Factions.Managers.Reputation")
        local entry, why = commission():offerAt(station)
        if not entry or not why then return nil end
        if why:find("standing", 1, true) then
            return string.format("Finish contracts for {station.realm}: it takes you once you are %s, you are %s",
                Config.game.commissions.standing, Reputation:levelAt(station).name)
        end
        return "{station.realm} won't take you yet: " .. why
    end,
    taken = function() return commission():serves() end,
}, {
    title = "Work for {station.realm}",
    text = "It costs nothing: its admiral gives you orders and pays for each. Its enemies become yours.",
    roles = { stationWhere("takesPilots") },
    go = "Join at {station}: Factions",
})

-- A station of their own ---------------------------------------------------------------------------------

add("Station", {
    cost = function()
        local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
        local player, ship = PlayerManager:getPlayer(), PlayerManager:getShip()
        if not player or not ship then return nil end
        local at, least, what = EntityPosition.Get(ship), nil, nil
        for _, kind in ipairs(ConstructionSites.kinds()) do
            local total = ConstructionSites.quote({ owner = player, kind = kind, position = at }).total
            if not least or total < least then least, what = total, StationEconomies[kind].name end
        end
        return least, what and "a " .. what:lower()
    end,
    taken = function()
        local player = PlayerManager:getPlayer()
        return player ~= nil and (#require("Modules.Player.Managers.PlayerStations").here() > 0
            or #require("Modules.Construction.Managers.ConstructionSites").openOf(player) > 0
            or #require("Modules.Player.Managers.FarAssets"):stations() > 0)
    end,
}, {
    title = "A station of your own", text = "It makes goods and earns for you, wherever you are.",
    roles = {},
    go = "Right-click a free spot on the map: Build here",
})

-- In this order on the Missions panel.
local ORDER = { "Ship", "Realm", "Station" }

---Offers the ways the player hasn't gone yet, each once in a game.
---@return Entity[] missions
function WayMissions.offer()
    local list = {}
    if not PlayerManager:getPlayer() then return list end
    for _, name in ipairs(ORDER) do
        if not ways[name].taken() then
            list[#list + 1] = MissionSources:offer(SOURCE, { kind = "Way" .. name, key = "way:" .. name })
        end
    end
    return list
end

MissionSources:register(SOURCE, { events = {}, heard = function() end })

return WayMissions

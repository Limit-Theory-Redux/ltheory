local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Factions = require("Modules.Factions.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")

-- Design: doc/script/player.md

---@class PlayerMarketPrice
---@field station Entity
---@field stationName string
---@field bid number|nil The best bid there
---@field demand integer What it bids for, in all
---@field ask number|nil The best ask there
---@field supply integer What it offers, in all

---@class PlayerMarketRow
---@field itemId integer
---@field name string
---@field bestBid PlayerMarketPrice|nil Where it sells best
---@field bestAsk PlayerMarketPrice|nil Where it buys cheapest
---@field spread number|nil The best bid less the best ask
---@field prices PlayerMarketPrice[] Each station that trades it, by name

---@class PlayerIntelStation
---@field station Entity
---@field name string
---@field owner string Its faction, or "Independent"
---@field hostile boolean Hostile to the player
---@field distance number Game units from the player's ship
---@field threat number `ThreatSystem:threatOf`
---@field items integer How many items it trades

---@class PlayerIntelHotspot
---@field id integer
---@field danger number
---@field incidents integer
---@field faction string|nil Whom it hurt
---@field distance number Game units from the player's ship

---What the player knows of the system beyond the station they are at: the prices of every item at
---every market (`market`), and the stations and danger hotspots with their threat and distance from
---the player's ship (`stations`, `hotspots`). The player knows every market in the system: nothing
---has to be scanned or explored to learn of one.
---@class PlayerIntel
local PlayerIntel = Class("PlayerIntel", function(self) end)

---@param entity Entity|nil
---@return string
local function nameOf(entity)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or "?"
end

---@param entity Entity
---@return Position|nil
local function positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    return body and body:getPos() or nil
end

---Game units from the player's ship to a point; math.huge without a ship.
---@param x number
---@param y number
---@param z number
---@return number
local function fromPlayer(x, y, z)
    local ship = PlayerManager:getShip()
    local at = ship and positionOf(ship)
    if not at then return math.huge end
    local dx, dy, dz = at.x - x, at.y - y, at.z - z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---The markets, by name.
---@return Entity[]
local function markets()
    local list = {}
    for station in Registry:view(Economy.Marketplace) do list[#list + 1] = station end
    table.sort(list, function(a, b) return nameOf(a) < nameOf(b) end)
    return list
end

---Every item traded in the system with its best bid and ask and where, by name.
---@return PlayerMarketRow[]
function PlayerIntel:market()
    local byItem, rows = {}, {}
    for _, station in ipairs(markets()) do
        local marketplace = station:get(Economy.Marketplace)
        local here = {}
        local function scan(orders, price, total, better)
            for _, order in ipairs(orders) do
                if Registry:hasEntity(order) then
                    local itemId = order:get(Economy.Item):getItem()
                    local entry = here[itemId]
                    if not entry then
                        entry = { station = station, stationName = nameOf(station), demand = 0, supply = 0 }
                        here[itemId] = entry
                    end
                    local p = order:get(Economy.Price):getPrice()
                    entry[total] = entry[total] + order:get(Economy.Quantity):getQuantity()
                    if not entry[price] or better(p, entry[price]) then entry[price] = p end
                end
            end
        end
        scan(marketplace:getBids(), "bid", "demand", function(a, b) return a > b end)
        scan(marketplace:getAsks(), "ask", "supply", function(a, b) return a < b end)
        for itemId, entry in pairs(here) do
            local row = byItem[itemId]
            if not row then
                row = { itemId = itemId, name = PlayerTrade:itemName(itemId), prices = {} }
                byItem[itemId] = row
                rows[#rows + 1] = row
            end
            row.prices[#row.prices + 1] = entry
            if entry.bid and (not row.bestBid or entry.bid > row.bestBid.bid) then row.bestBid = entry end
            if entry.ask and (not row.bestAsk or entry.ask < row.bestAsk.ask) then row.bestAsk = entry end
        end
    end
    for _, row in ipairs(rows) do
        row.spread = row.bestBid and row.bestAsk and row.bestBid.bid - row.bestAsk.ask or nil
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return rows
end

---The stations with a market, the nearest to the player's ship first.
---@return PlayerIntelStation[]
function PlayerIntel:stations()
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    local list = {}
    local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
    for _, station in ipairs(markets()) do
        -- Only the stations the player knows, as the player knows them (`DiscoveryThings.shownName`).
        local shown = DiscoveryThings.shownName(station, nameOf(station))
        if shown then
            local at = positionOf(station)
            local faction = FactionManager:factionOf(station)
            local marketplace = station:get(Economy.Marketplace)
            local items = {}
            for _, orders in ipairs({ marketplace:getBids(), marketplace:getAsks() }) do
                for _, order in ipairs(orders) do
                    if Registry:hasEntity(order) then items[order:get(Economy.Item):getItem()] = true end
                end
            end
            local count = 0
            for _ in pairs(items) do count = count + 1 end
            list[#list + 1] = {
                station = station, name = shown,
                owner = faction and faction:get(Factions.Faction):getName() or "Independent",
                hostile = FactionManager:isHostile(nil, faction),
                distance = at and fromPlayer(at.x, at.y, at.z) or math.huge,
                threat = threats:threatOf(station), items = count,
            }
        end
    end
    table.sort(list, function(a, b) return a.distance < b.distance end)
    return list
end

---The danger hotspots (`ThreatSystem`), the most dangerous first.
---@return PlayerIntelHotspot[]
function PlayerIntel:hotspots()
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    local list = {}
    for _, spot in ipairs(threats:getHotspots()) do
        local faction = spot.faction and Registry:hasEntity(spot.faction) and spot.faction:get(Factions.Faction)
        list[#list + 1] = { id = spot.id, danger = spot.danger, incidents = spot.incidents or 0,
            faction = faction and faction:getName() or nil, distance = fromPlayer(spot.x, spot.y, spot.z) }
    end
    table.sort(list, function(a, b) return a.danger > b.danger end)
    return list
end

return PlayerIntel()

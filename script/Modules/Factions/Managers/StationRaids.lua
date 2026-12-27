local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local ConvoyConfig = require("Config.Economy.ConvoyConfig")

-- Design: doc/script/factions.md ("Raids on stations")

---What a raid on a station is worth to raiders, and what stands against them: the same for every owner's station, in
---the player's system and, for the player's own, in the others (`FarStations`).
---@class StationRaids
local StationRaids = {}

---The ships that guard a station: those on patrol at it. Its own guns and drones keep raiders off its docks, not from
---lying off it out of their reach.
---@param station Entity
---@return Entity[]
function StationRaids.guardsOf(station)
    local ships = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local job = agent.job
        if job and job.kind == "patrol" and job.destination == station.id then
            local ship = PeopleManager:postOf(commander)
            local health = ship and ship:get(CoreComponents.Health)
            if ship and not (health and health:isDestroyed()) then ships[#ships + 1] = ship end
        end
    end
    table.sort(ships, function(a, b) return a.id < b.id end)
    return ships
end

---The goods in a station's store, those it offers on its own market included.
---@param station Entity
---@return { item: integer, count: integer, price: number }[] goods The dearest first
function StationRaids.storeOf(station)
    local inventory, held = station:get(Economy.Inventory), {}
    if not inventory then return {} end
    for item in pairs(inventory:getInventory()) do held[item] = true end
    if station:get(Economy.Marketplace) then
        for _, order in ipairs(MarketplaceSystem:getOrdersOf(station, station)) do
            held[order:get(Economy.Item):getItem()] = true
        end
    end
    local goods = {}
    for item in pairs(held) do
        local count = InventoryManager:count(inventory, item) + MarketplaceSystem:goodsHeldBy(station, station, item)
        if count > 0 then goods[#goods + 1] = { item = item, count = count, price = MarketplaceSystem:getStartPrice(item) } end
    end
    table.sort(goods, function(a, b)
        if a.price ~= b.price then return a.price > b.price end
        return a.item < b.item
    end)
    return goods
end

---What a station's store is worth, at start prices.
---@param station Entity
---@return number credits
function StationRaids.worthOf(station)
    local sum = 0
    for _, g in ipairs(StationRaids.storeOf(station)) do sum = sum + g.count * g.price end
    return sum
end

---The odds of `ships` raiders against `guards`.
---@param ships integer
---@param guards number
---@return number 0..1
function StationRaids.odds(ships, guards)
    return ships * ships / math.max(ships * ships + guards * guards, 1e-6)
end

---How many ships a chief of ordinary boldness, with ships enough, sends for loot worth `value`; 0 when it isn't
---worth it.
---@param guards integer
---@param value number
---@return integer
function StationRaids.sent(guards, value)
    return (require("Modules.Convoys.Managers.ConvoyRaiders").choose(0, ConvoyConfig.raidersMost, guards, value))
end

return StationRaids

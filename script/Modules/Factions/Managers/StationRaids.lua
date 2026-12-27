local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Items = require("Shared.Registries.Items")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local ConvoyConfig = require("Config.Economy.ConvoyConfig")
local Config = require("Config.Economy.StationRaidConfig")

-- Design: doc/script/factions.md ("Raids on stations")

---What a raid on a station is worth to raiders, and what stands against them: the same for every owner's station, in
---the player's system and, for the player's own, in the others (`FarStations`).
---@class StationRaids
local StationRaids = {}

---@class StationGoods
---@field item integer
---@field count integer
---@field price number Its start price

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
---@return StationGoods[] goods The dearest first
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

---Whether raiders may set out for a station: it works, isn't theirs, and they weren't there lately.
---@param station Entity
---@param now number
---@return boolean
function StationRaids.mayRaid(station, now)
    local data = station:get(Constructs.SpaceStation)
    if not data or not station:get(Economy.Production) or not station:get(Economy.Ownership) then return false end
    if FactionManager:isMarauders(FactionManager:factionOf(station)) then return false end
    -- A loaded world's clock may be behind the last one's.
    local since = data.raidedAt and now - data.raidedAt
    return not since or since < 0 or since >= Config.everyS
end

---What raiders ask of a station: `share` of each of its goods, the dearest first, as far as `room` holds.
---@param station Entity
---@param room number Mass their holds still take
---@return StationGoods[] goods, number worth, number mass
function StationRaids.lootOf(station, room)
    local loot, worth, load = {}, 0, 0
    for _, g in ipairs(StationRaids.storeOf(station)) do
        local mass = math.max(Items:getDefinition(g.item).mass or 0, 1e-6)
        local count = math.min(math.floor(g.count * Config.share), math.floor(room / mass + 1e-6))
        if count > 0 then
            loot[#loot + 1] = { item = g.item, count = count, price = g.price }
            room, worth, load = room - count * mass, worth + count * g.price, load + count * mass
        end
    end
    return loot, worth, load
end

---The share of its goods' worth that a station loses to the most raiders that come, in fighters.
---@param station Entity
---@return number 0..`share`
function StationRaids.shareOf(station)
    local worth = StationRaids.worthOf(station)
    if worth <= 0 then return Config.share end
    local _, loot = StationRaids.lootOf(station, ConvoyConfig.raidersMost * ShipKinds.Fighter.capacity)
    return loot / worth
end

---Moves goods from a station's store into a ship's hold: what lies in its own hold first, then what it offers on its
---market.
---@param station Entity
---@param ship Entity
---@param item integer
---@param count integer
---@return integer taken
function StationRaids.load(station, ship, item, count)
    local store, hold = station:get(Economy.Inventory), ship:get(Economy.Inventory)
    if not store or not hold then return 0 end
    count = math.min(count, InventoryManager:getRoomFor(hold, item))
    if count > InventoryManager:count(store, item) and station:get(Economy.Marketplace) then
        local market = station:get(Economy.Marketplace)
        for _, order in ipairs(MarketplaceSystem:getOrdersOf(station, station)) do
            if InventoryManager:count(store, item) >= count then break end
            if market:hasAsk(order) and order:get(Economy.Item):getItem() == item then
                MarketplaceSystem:cancelOrder(station, order)
            end
        end
    end
    count = math.min(count, InventoryManager:count(store, item))
    if count <= 0 or not InventoryManager:remove(store, item, count) then return 0 end
    InventoryManager:add(hold, item, count)
    return count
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
    local most = ConvoyConfig.raidersMost
    return (require("Modules.Convoys.Managers.ConvoyRaiders").choose(0, most, guards, value, most))
end

return StationRaids

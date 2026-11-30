local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---Trading at the market of the station the player's ship is docked at: what it offers (`rows`), and
---buying and selling at once at its best prices (`MarketplaceSystem:buyNow`/`sellNow`), paid out of
---and into the player's account. A sale into a station's bid that a Supply project's haul contract
---covers earns the contract's fee a unit on top, as an AI hauler's would (`ProjectMethods.payHaul`).
---@class PlayerTrade
local PlayerTrade = Class("PlayerTrade", function(self) end)

---@class PlayerTradeRow
---@field itemId integer
---@field name string
---@field ask integer|nil The station's best asking price
---@field supply integer What it asks at that price
---@field bid integer|nil The station's best bid
---@field demand integer What it bids for in all
---@field fee integer A haul contract's fee a unit for delivering it here (0: none)
---@field held integer What the player's ship carries of it

---@param itemId integer
---@return string
local function itemName(itemId)
    local definition = Items:getDefinition(itemId)
    return definition and definition.name or tostring(itemId)
end

---What a station's market offers and asks for, and what the player carries, one row an item, sorted
---by name.
---@param station Entity
---@return PlayerTradeRow[]
function PlayerTrade:rows(station)
    local market = station and Registry:hasEntity(station) and station:get(Economy.Marketplace)
    if not market then return {} end
    local items = {}
    for _, set in ipairs({ market:getAsks(), market:getBids() }) do
        for _, order in ipairs(set) do
            if Registry:hasEntity(order) then items[order:get(Economy.Item):getItem()] = true end
        end
    end
    local cargo = PlayerManager:cargo()
    for itemId in pairs(cargo) do items[itemId] = true end
    local ship = PlayerManager:getShip()
    local contracts = ProjectMethods.contracts("haul")
    local rows = {}
    for itemId in pairs(items) do
        local quote = MarketplaceSystem:quote(station, itemId, ship)
        local contract = contracts[station.id .. ":" .. itemId]
        rows[#rows + 1] = {
            itemId = itemId, name = itemName(itemId), ask = quote.bestAsk, supply = quote.askQuantity,
            bid = quote.bestBid, demand = quote.demand, held = cargo[itemId] or 0,
            fee = (contract and ship and ProjectMethods.mayTake(contract.data, ship)) and contract.fee or 0,
        }
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return rows
end

---Buys up to `quantity` of an item at the station's best ask. Returns what was bought and spent.
---@param station Entity
---@param itemId integer
---@param quantity integer
---@return integer bought, number spent
function PlayerTrade:buy(station, itemId, quantity)
    local ship = PlayerManager:getShip()
    if not ship or not station then return 0, 0 end
    local quote = MarketplaceSystem:quote(station, itemId, ship)
    if not quote.bestAsk then return 0, 0 end
    local bought, spent = MarketplaceSystem:buyNow(station, ship, itemId, quantity, quote.bestAsk)
    if bought > 0 then Log.Info("Player: bought %d %s for %d", bought, itemName(itemId), spent) end
    return bought, spent
end

---Sells up to `quantity` of an item at the station's best bid, with a haul contract's fee on top
---where one covers it. Returns what was sold and earned (the fee included).
---@param station Entity
---@param itemId integer
---@param quantity integer
---@return integer sold, number earned
function PlayerTrade:sell(station, itemId, quantity)
    local ship = PlayerManager:getShip()
    if not ship or not station then return 0, 0 end
    local quote = MarketplaceSystem:quote(station, itemId, ship)
    if not quote.bestBid then return 0, 0 end
    local held = InventoryManager:count(ship:get(Economy.Inventory), itemId)
    local sold, earned = MarketplaceSystem:sellNow(station, ship, itemId, math.min(quantity, held), quote.bestBid)
    local fee = ProjectMethods.payHaul(ship, station.id, itemId, sold)
    if sold > 0 then Log.Info("Player: sold %d %s for %d (contract fee %d)", sold, itemName(itemId), earned, fee) end
    return sold, earned + fee
end

return PlayerTrade()

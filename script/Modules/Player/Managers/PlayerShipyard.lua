local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local EconomySystems = require("Modules.Economy.Systems")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---The player's shipyard: the ships a station sells the player, and their sale. A shipyard sells each
---kind (`Kinds`) for its hull's asking price there, while it has a hull in stock; a station of a
---system without a shipyard sells them for the spawner's `shipCost`, from afar. A sale takes a hull
---from the yard's stock and the price from the player's account to the yard's, and spawns the ship
---beside the station, crewed by the player's employees.
---@class PlayerShipyard
local PlayerShipyard = {}

-- The kinds a shipyard sells the player.
PlayerShipyard.Kinds = { "Hauler", "Miner", "Fighter" }

---@return table Spawner (`SpawnerSystem`)
local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---The hull item a ship of `kind` is built from: a solo hull for every kind sold today.
---@param kind string
---@return table item
function PlayerShipyard.hullItemOf(kind)
    return Items.Constructs["ShipHull,Solo"]
end

---Hulls of `item` on hand at a station: held, and listed on its own sell orders.
---@param station Entity
---@param item table
---@return integer
local function stockAt(station, item)
    local inventory = station:get(Economy.Inventory)
    local count = inventory and InventoryManager:count(inventory, item.id) or 0
    for _, order in ipairs(EconomySystems.Marketplace:getOrdersOf(station, station)) do
        if order:get(Economy.Item):getItem() == item.id then
            count = count + order:get(Economy.Quantity):getQuantity()
        end
    end
    return count
end

---What the hull of a ship of `kind` costs at a station, and how many are on hand there (nil: bought
---from afar, no limit). Nil where no ship is sold.
---@param station Entity
---@param kind string
---@return number|nil price
---@return integer|nil stock
function PlayerShipyard.hullAt(station, kind)
    local item = PlayerShipyard.hullItemOf(kind)
    if spawner():shipyardEntryOf(station) then
        return EconomySystems.Marketplace:getSuggestedAskPrice(station, item.id), stockAt(station, item)
    end
    if not spawner():hasShipyard() and station:get(Economy.Marketplace) then return spawner().shipCost, nil end
    return nil, 0
end

---@class ShipOffer
---@field kind string
---@field price number
---@field stock integer|nil Hulls on hand (nil: no limit)
---@field inStock boolean

---The ships a station sells the player: none at a station that sells none.
---@param station Entity|nil
---@return ShipOffer[]
function PlayerShipyard:offers(station)
    if not station or not Registry:hasEntity(station) then return {} end
    local offers = {}
    for _, kind in ipairs(PlayerShipyard.Kinds) do
        local price, stock = PlayerShipyard.hullAt(station, kind)
        if not price then return {} end
        offers[#offers + 1] = {
            kind = kind, price = math.floor(price), stock = stock, inStock = not stock or stock > 0,
        }
    end
    return offers
end

---Takes a hull of `item` out of a shipyard's stock, its sell orders' first, and pays for it.
---@return boolean
local function takeHull(station, item, buyer, price)
    local Marketplace = EconomySystems.Marketplace
    for _, order in ipairs(Marketplace:getOrdersOf(station, station)) do
        if order:get(Economy.Item):getItem() == item.id then Marketplace:cancelOrder(station, order) end
    end
    local inventory = station:get(Economy.Inventory)
    if not inventory or InventoryManager:count(inventory, item.id) < 1 then return false end
    local from, to = AccountManager:accountOf(buyer), AccountManager:accountOf(station)
    if not AccountManager:transfer(from, to, price, "ships") then return false end
    InventoryManager:remove(inventory, item.id, 1)
    return true
end

---Buys a ship of `kind` at the station for the player, paid to the shipyard (or spent, with none):
---spawned beside the station, crewed by the player's employees. Nil when it can't be had (none sold
---there, no hull in stock, not enough credits).
---@param station Entity
---@param kind string
---@return Entity|nil ship
---@return number|nil price
function PlayerShipyard:buy(station, kind)
    local player = PlayerManager:getPlayer()
    if not player or not station or not Registry:hasEntity(station) then return nil end
    local price, stock = PlayerShipyard.hullAt(station, kind)
    if not price or (stock and stock < 1) or AccountManager:balanceOf(player) < price then return nil end
    local s = spawner()
    if s:shipyardEntryOf(station) then
        if not takeHull(station, PlayerShipyard.hullItemOf(kind), player, price) then return nil end
    elseif not AccountManager:withdraw(AccountManager:accountOf(player), price, "ships") then
        return nil
    end
    local ship = s:spawnAgent({ kind = kind, position = s:besideStation(station, #s.agents + 1), owner = player })
    Log.Info("[Shipyard] %s bought %s for %d", tostring(player), tostring(ship), price)
    return ship, price
end

return PlayerShipyard

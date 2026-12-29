local Registry = require("Core.ECS.Registry")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local StartPrices = require("Shared.Economy.StartPrices")
local Economy = require("Modules.Economy.Components")
local Docking = require("Modules.Docking.Components")
local Fitting = require("Modules.Fitting.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local ShipFit = require("Modules.Fitting.ShipFit")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
local ShipPrices = require("Modules.Spawning.Managers.ShipPrices")
local ShipRemoval = require("Modules.Spawning.Managers.ShipRemoval")

-- Design: doc/script/player.md

---The player's ships sold back to a shipyard: any ship of their fleet (not the one they fly) docked at
---the yard. The yard pays what the ship would cost new there, its hull and its parts (`ShipPrices`), up
---to a little over their usual worth (`MOST_FACTOR`), less the damage to its hull and its modules and less
---its wear (`WEAR`). The ship leaves the scene and the fleet; its hull goes into the yard's stock, its cargo
---into the hold of the ship the player flies, a mining laser the player found stays theirs
---(`LaserDesigns`), and its crew stays on the player's books to man the next ship they buy.
---@class PlayerShipSales
local PlayerShipSales = {}

-- What a yard takes off a used ship, as a share of its price after damage: to tune. More than a yard's
-- hull price moves when a sale takes its last hull off the market (`applyMarketModifiers`), so a ship
-- bought and sold back at once always loses credits.
PlayerShipSales.WEAR = 0.15

-- The most a yard pays for a hull or a part, as a share of its price at the goods' start prices: to tune. A
-- market's price stays where an order put it, also when the order is taken back, so without a limit the
-- player could drive up what their ship sells for with a bid of their own. Less the wear it is under what a
-- new ship costs at a market no order has moved.
PlayerShipSales.MOST_FACTOR = 1.1

-- The id of the ship picked to be sold (`pick`).
local picked = nil

---@return table Spawner (`SpawnerSystem`)
local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---@param ship Entity
---@return SpawnedShip|nil
local function entryOf(ship)
    for _, entry in ipairs(spawner():getAgents()) do
        if entry.entity == ship then return entry end
    end
    return nil
end

-- Each design's guns (`ShipPrices.gunsOf`), by "<kind>:<seed>", for one player: the id of `gunsFor`. A
-- design's hull config comes from its owner, so another player starts afresh.
local guns, gunsFor = {}, nil

---The names of the guns a ship carries, by mount role: its design's.
---@param entry SpawnedShip
---@param player Entity
---@return table<string, string>
local function gunsOf(entry, player)
    if gunsFor ~= player.id then guns, gunsFor = {}, player.id end
    local key = entry.kind .. ":" .. tostring(entry.seed)
    if not guns[key] then
        local s, def = spawner(), ShipKinds[entry.kind]
        local config = s.hullConfigOf(def, { owner = player })
        config.scale = s.scaleOf(config, entry.seed)
        guns[key] = ShipPrices.gunsOf(def, entry.seed, config)
    end
    return guns[key]
end

---Whether a ship is docked at `station`.
---@param station Entity
---@param ship Entity
---@return boolean
function PlayerShipSales.isDockedAt(station, ship)
    local docking = ship:get(Docking.Docking)
    return docking ~= nil and docking:getPhase() == Enums.DockingPhase.Docked and docking:getStation() == station.id
end

---Whether a ship is on the player's order to dock at `station`, docked there or not yet.
---@param station Entity
---@param ship Entity
---@return boolean
function PlayerShipSales.isCalledTo(station, ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    return agent ~= nil and agent.command == "dock" and agent.commandTargetId == station.id
end

---Picks the ship the player is about to sell (nil: none): the Shipyard's Sell tab does. Ordered in to dock
---where the player is, it keeps its port from ships that come to trade (`AgentCommands:keepsPort`).
---@param ship Entity|nil
function PlayerShipSales.pick(ship)
    picked = ship and ship.id or nil
end

---@param ship Entity
---@return boolean
function PlayerShipSales.isPicked(ship)
    return ship.id == picked
end

---Whether `station` buys the player's ships: a shipyard does.
---@param station Entity|nil
---@return boolean
function PlayerShipSales.buysAt(station)
    return station ~= nil and spawner():shipyardEntryOf(station) ~= nil
end

---@class ShipSale
---@field row PlayerFleetRow
---@field hull ShipOfferPart Its hull, at the yard's asking price for a new one (`MOST_FACTOR` at most)
---@field damage integer What the damage to its hull takes off
---@field parts ShipOfferPart[] The guns and modules it carries, at the station's market (likewise)
---@field modules integer What its parts cost together
---@field moduleDamage integer What the damage to its modules takes off: of each, its price by the health it lacks
---@field wear integer What its wear takes off (`WEAR`)
---@field price integer What the yard pays

---What the damage to a ship's modules takes off its price: a plate is worth what is left of its armor.
---@param parts ShipOfferPart[]
---@param armor number The share of the ship's armor left
---@return integer
local function moduleDamageOf(parts, armor)
    local off = 0
    for _, part in ipairs(parts) do
        local left = (part.condition or 1) * (part.type == "armor-plating" and armor or 1)
        off = off + part.price * (1 - left)
    end
    return math.floor(off + 0.5)
end

---What a yard pays for one of the player's ships, item by item; nil at a station that is no shipyard,
---or for a ship that isn't in the player's fleet. The ship need not be docked there (`blocker`).
---@param station Entity
---@param row PlayerFleetRow
---@return ShipSale|nil
function PlayerShipSales.saleOf(station, row)
    local player, entry = PlayerManager:getPlayer(), entryOf(row.ship)
    if not player or not entry or not PlayerFleet:owns(row.ship) then return nil end
    if not PlayerShipSales.buysAt(station) then return nil end
    local most = PlayerShipSales.MOST_FACTOR
    local hullPrice = math.floor(math.min(PlayerShipyard.hullAt(station, entry.kind),
        StartPrices:of(PlayerShipyard.hullItemOf(entry.kind).id) * most))
    local share = row.maxHealth and row.maxHealth > 0 and math.max(0, math.min(1, row.health / row.maxHealth)) or 1
    local sale = {
        row = row, hull = PlayerShipyard.hullPart(entry.kind, hullPrice),
        damage = math.floor(hullPrice * (1 - share) + 0.5), parts = {},
    }
    local slots = row.ship:get(Fitting.Slots)
    if slots then
        local carried = row.armed and gunsOf(entry, player) or {}
        sale.parts = ShipPrices.partsOf(slots, carried, station, most)
    end
    -- A mining laser is among the modules, where the ship has slots for it; else a better one than the first was paid
    -- for once, whatever their number. A found one has no price: it stays the player's (`LaserDesigns.takeOff`).
    local lasers, model = ShipFit.lasersOf(row.ship)
    local laser, counted = lasers > 0 and LaserDesigns.get(model), false
    for i = #sale.parts, 1, -1 do
        if sale.parts[i].type == "mining-laser" then
            counted = true
            if laser and laser.state then table.remove(sale.parts, i) end
        end
    end
    if laser and not counted and not laser.state and laser.price > 0 then
        sale.parts[#sale.parts + 1] = { name = laser.name, type = "mining-laser", price = laser.price }
    end
    sale.modules = ShipPrices.total(sale.parts)
    sale.moduleDamage = moduleDamageOf(sale.parts, ShipFit.armorLeft(row.ship))
    local worth = hullPrice - sale.damage + sale.modules - sale.moduleDamage
    sale.wear = math.floor(worth * PlayerShipSales.WEAR + 0.5)
    sale.price = worth - sale.wear
    return sale
end

---The goods a ship carries, those its open sell orders hold included.
---@param ship Entity
---@return table<integer, integer> quantities By item id
function PlayerShipSales.cargoOf(ship)
    local inventory, cargo = ship:get(Economy.Inventory), {}
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        local quantity = InventoryManager:count(inventory, itemId)
        if quantity > 0 then cargo[itemId] = quantity end
    end
    local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
    for station in Registry:view(Economy.Marketplace) do
        local market = station:get(Economy.Marketplace)
        for _, order in ipairs(Marketplace:getOrdersOf(market, ship)) do
            if market:hasAsk(order) then
                local itemId = order:get(Economy.Item):getItem()
                cargo[itemId] = (cargo[itemId] or 0) + order:get(Economy.Quantity):getQuantity()
            end
        end
    end
    return cargo
end

---Whether the ship the player flies has room for everything `ship` carries.
---@param ship Entity
---@return boolean
local function cargoFits(ship)
    local cargo = PlayerShipSales.cargoOf(ship)
    if not next(cargo) then return true end
    local flown = PlayerManager:getShip()
    local hold = flown and flown:get(Economy.Inventory)
    if not hold then return false end
    for itemId, quantity in pairs(cargo) do
        if InventoryManager:getRoomFor(hold, itemId) < quantity then return false end
    end
    -- Its hold keeps room for what its sell orders hold, so the two are all it carries.
    local from = ship:get(Economy.Inventory)
    local mass = InventoryManager:getMass(from) + InventoryManager:getReservedMass(from)
    return mass <= InventoryManager:getFreeMass(hold)
end

---Why the yard can't buy the ship now: "away" while it isn't docked there ("size" when none of the
---station's ports takes a ship that large), "hold" when the ship the player flies has no room for its
---cargo, "funds" when the yard can't pay; nil when it can.
---@param station Entity
---@param sale ShipSale
---@return string|nil
function PlayerShipSales.blocker(station, sale)
    if not PlayerShipSales.isDockedAt(station, sale.row.ship) then
        return DockingSystem:canTake(sale.row.ship, station) and "away" or "size"
    end
    if not cargoFits(sale.row.ship) then return "hold" end
    if AccountManager:balanceOf(station) < sale.price then return "funds" end
    return nil
end

---Moves everything a ship carries into the hold of the ship the player flies (`cargoFits`). Its open orders
---are cancelled first, so the goods on sale come back to its hold.
---@param ship Entity
local function moveCargo(ship)
    local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
    for station in Registry:view(Economy.Marketplace) do Marketplace:cancelOrdersOf(station, ship) end
    local from = ship:get(Economy.Inventory)
    local to = PlayerManager:getShip():get(Economy.Inventory)
    for itemId, quantity in pairs(PlayerShipSales.cargoOf(ship)) do
        if InventoryManager:remove(from, itemId, quantity) then InventoryManager:add(to, itemId, quantity) end
    end
end

---Sells one of the player's ships to the shipyard it is docked at (`saleOf`), paid from the yard's
---account and booked under "ships". What the ship was doing ends; a contract it worked is given up.
---Nil and why (`blocker`, or "none" where it can't be sold at all) when it isn't sold.
---@param station Entity
---@param ship Entity
---@return integer|nil price
---@return string|nil why Or, for a ship sold, the contract it gave up, if any
function PlayerShipSales:sell(station, ship)
    local row = nil
    for _, r in ipairs(PlayerFleet:ships()) do
        if r.ship == ship then row = r end
    end
    if not row or not station or not Registry:hasEntity(station) then return nil, "none" end
    local sale = PlayerShipSales.saleOf(station, row)
    if not sale then return nil, "none" end
    local why = PlayerShipSales.blocker(station, sale)
    if why then return nil, why end
    local player, entry = PlayerManager:getPlayer(), entryOf(ship)
    local paid = AccountManager:transfer(AccountManager:accountOf(station), AccountManager:accountOf(player),
        sale.price, "ships")
    if not paid then return nil, "funds" end

    -- A ship docked out of sight may be virtual: back in the scene before it is taken out of it.
    require("Modules.Presence").DormantShips:wake(ship)
    moveCargo(ship)
    LaserDesigns.takeOff(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local gaveUp = agent and require("Modules.Economy.Managers.AgentCommands"):stopWork(ship, agent) or nil
    PeopleManager:disembark(ship)
    ShipRemoval.takeOut(spawner(), entry)
    -- The hull is the yard's to sell again; one with no room for it breaks it up.
    local stock = station:get(Economy.Inventory)
    if stock then InventoryManager:add(stock, PlayerShipyard.hullItemOf(row.kind).id, 1) end
    Log.Info("[Shipyard] %s sold %s for %d", tostring(player), row.name, sale.price)
    return sale.price, gaveUp
end

return PlayerShipSales

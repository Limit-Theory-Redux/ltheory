local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Construction = require("Modules.Construction.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Traders = require("Modules.Economy.Managers.Traders")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Player = require("Modules.Player.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local EntityName = require("Shared.Helpers.EntityName")

-- Design: doc/script/player.md

---The player's warehouses: goods kept at a station, one warehouse a station, made when goods first go
---in and gone once it is empty and paid for. The docked ship moves goods in (`store`) and out
---(`take`). A warehouse is an entity the player owns with an inventory of its own, so it sells at the
---station's market as a ship does (`PlayerTrade`), paid into the player's account.
---
---The orders of the player's ships, the one they fly and the rest, and of their warehouses are one trader's, so
---they never trade with each other (`Traders:treatAsOne`): the player can't sell to themself for a contract's fee.
---
---Storage costs `feePerUnitHour` a unit and hour at a station of the player's realm, `foreignFactor`
---times as much at any other, and nothing at the player's own. It is paid to the station every `billS`,
---and before goods are taken out. What the player can't pay stays owed: the goods stay until it is
---paid, and can still be sold here.
---
---A warehouse is a child of the player's entity, so it goes through a jump and into a save with
---them. While the player is in another system the fee goes on, paid to no one (the station is not
---there); back in the system the warehouse finds its station again (`leave`, `enter`). When the station
---is no longer there, its goods are at another one of its faction, or of the system (`rehouse`). A
---station destroyed while the player is in its system takes the goods with it.
---@class PlayerWarehouse
local PlayerWarehouse = Class("PlayerWarehouse", function(self)
    -- The most mass a warehouse holds.
    self.capacity = 25000
    self.feePerUnitHour = 0.1
    self.foreignFactor = 2
    -- Economy seconds from one bill to the next.
    self.billS = 900
    Traders:treatAsOne(function(a, b) return self:isStore(a) and self:isStore(b) end)
end)

-- What the fee goes under in the player's books.
PlayerWarehouse.category = "storage"

---@class PlayerWarehouseInfo
---@field goods table<integer, integer> Item id -> units
---@field used number Mass
---@field capacity number Mass
---@field free number Mass it has room for, beside what comes back from its open orders
---@field rate number Credits a unit and hour
---@field perHour number Credits an hour for what is stored now
---@field owed integer Whole credits owed now

---@param format string
local function notice(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

---Every warehouse of the player's, in this system and in others.
---@return Entity[]
function PlayerWarehouse:all()
    local list = {}
    for warehouse in Registry:view(Player.Warehouse) do list[#list + 1] = warehouse end
    return list
end

---The player's warehouse at a station, or nil when they keep nothing there.
---@param station Entity|nil
---@return Entity|nil
function PlayerWarehouse:at(station)
    if not station then return nil end
    for warehouse, cmp in Registry:view(Player.Warehouse) do
        if cmp.station == station.id then return warehouse end
    end
    return nil
end

---@param entity Entity
---@return boolean
function PlayerWarehouse:isWarehouse(entity)
    return entity:get(Player.Warehouse) ~= nil
end

---Whether an entity holds goods the player trades with: the ship they fly, another of their ships, or a
---warehouse. Their stations and sites are not: their ships sell to those as to any other.
---@param id integer Entity id
---@return boolean
function PlayerWarehouse:isStore(id)
    local ship = PlayerManager:getShip()
    if ship and ship.id == id then return true end
    local entity = Registry:alive(id)
    if not entity then return false end
    if self:isWarehouse(entity) then return true end
    local player = PlayerManager:getPlayer()
    local ownership = player and entity:get(Economy.Ownership)
    if not ownership or ownership:getOwner() ~= player.id then return false end
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        if entry.entity.id == id then return true end
    end
    return false
end

---What a warehouse holds, less what is out on open orders.
---@param warehouse Entity|nil
---@return table<integer, integer> goods Item id -> units
function PlayerWarehouse:goodsOf(warehouse)
    local goods = {}
    local inventory = warehouse and warehouse:get(Economy.Inventory)
    if not inventory then return goods end
    for itemId in pairs(inventory:getInventory()) do
        local count = InventoryManager:count(inventory, itemId)
        if count > 0 then goods[itemId] = count end
    end
    return goods
end

---The units a warehouse stores, with those of its open orders at the station, which come back to it.
---@param warehouse Entity
---@return integer
function PlayerWarehouse:unitsOf(warehouse)
    local units = 0
    for _, count in pairs(self:goodsOf(warehouse)) do units = units + count end
    local station = Registry:alive(warehouse:get(Player.Warehouse).station)
    if station then
        for _, order in ipairs(MarketplaceSystem:getOrdersOf(station, warehouse)) do
            units = units + order:get(Economy.Quantity):getQuantity()
        end
    end
    return units
end

---What a station asks the player for storage, a unit and hour: nothing at their own or at one with no
---account to pay into, `feePerUnitHour` in their realm (`FactionManager:sameRealm`) or with trade rights, `foreignFactor`
---times that elsewhere, and everywhere for a player of no faction.
---@param station Entity
---@return number credits
function PlayerWarehouse:rateAt(station)
    local player = PlayerManager:getPlayer()
    if not player or not AccountManager:payerOf(station) then return 0 end
    -- By its owner: a station has an account of its own, whoever owns it.
    local ownership = station:get(Economy.Ownership)
    if ownership and ownership:getOwner() == player.id then return 0 end
    local own, theirs = FactionManager:factionOf(player), FactionManager:factionOf(station)
    local home = FactionManager:sameRealm(own, theirs)
        or require("Modules.Diplomacy.Managers.Diplomacy").tradeRights(player, own, theirs)
    return self.feePerUnitHour * (home and 1 or self.foreignFactor)
end

---What the player's warehouse at a station holds and costs; what it would cost while they have none.
---@param station Entity
---@return PlayerWarehouseInfo
function PlayerWarehouse:info(station)
    local warehouse = self:at(station)
    if not warehouse then
        return {
            goods = {}, used = 0, capacity = self.capacity, free = self.capacity, rate = self:rateAt(station),
            perHour = 0, owed = 0,
        }
    end
    local cmp, inventory = warehouse:get(Player.Warehouse), warehouse:get(Economy.Inventory)
    return {
        goods = self:goodsOf(warehouse), used = InventoryManager:getMass(inventory), capacity = inventory:getCapacity(),
        free = InventoryManager:getFreeMass(inventory), rate = cmp.rate, perHour = cmp.rate * self:unitsOf(warehouse),
        owed = math.floor(self:owedAt(warehouse, MarketplaceSystem:now())),
    }
end

---Makes the player's warehouse at a station.
---@param player Entity
---@param station Entity
---@return Entity
function PlayerWarehouse:open(player, station)
    local name = EntityName.of(station, "Station")
    local cmp = Player.Warehouse(station.id, name)
    local now = MarketplaceSystem:now()
    cmp.rate, cmp.accruedTo, cmp.billAt = self:rateAt(station), now, now + self.billS
    local warehouse = Entity.Create(name .. " warehouse", Economy.Ownership(player.id),
        Economy.Inventory(self.capacity), cmp)
    Registry:attachEntity(player, warehouse)
    return warehouse
end

---Destroys a warehouse with what it holds.
---@param warehouse Entity
function PlayerWarehouse:close(warehouse)
    local player = PlayerManager:getPlayer()
    if player then Registry:detachEntity(player, warehouse) end
    Registry:destroyEntity(warehouse)
end

---Closes a warehouse that stores nothing and owes nothing.
---@param warehouse Entity
function PlayerWarehouse:closeIfDone(warehouse)
    if warehouse:get(Player.Warehouse).owed < 1 and self:unitsOf(warehouse) == 0 then self:close(warehouse) end
end

-- The fee ------------------------------------------------------------------------------------------

---What a warehouse owes at `now`, with the part of a credit not yet due.
---@param warehouse Entity
---@param now number Economy seconds
---@return number credits
function PlayerWarehouse:owedAt(warehouse, now)
    local cmp = warehouse:get(Player.Warehouse)
    return cmp.owed + math.max(0, now - cmp.accruedTo) / 3600 * cmp.rate * self:unitsOf(warehouse)
end

---Adds the fee for what is stored, up to `now`; from then on it costs what the station asks now, and
---the station's faction is the one noted.
---Called before the player moves goods, so each unit is charged for the time it was there; one sold is
---charged until the last `update` before its sale.
---@param warehouse Entity
---@param now number Economy seconds
function PlayerWarehouse:accrue(warehouse, now)
    local cmp = warehouse:get(Player.Warehouse)
    cmp.owed, cmp.accruedTo = self:owedAt(warehouse, now), now
    local station = Registry:alive(cmp.station)
    if station then
        cmp.rate, cmp.faction = self:rateAt(station), EntityName.of(FactionManager:factionOf(station), nil)
    end
end

---Has the player pay what a warehouse owes, or what they have of it: to its station, or to no one
---while the player is in another system.
---@param warehouse Entity
---@param now number Economy seconds
---@return boolean settled Nothing more is owed
function PlayerWarehouse:bill(warehouse, now)
    self:accrue(warehouse, now)
    local cmp = warehouse:get(Player.Warehouse)
    cmp.billAt = now + self.billS
    local due = math.floor(cmp.owed)
    if due < 1 then return true end
    local station, paid = Registry:alive(cmp.station), 0
    if station then
        paid = AccountManager:payUpTo(warehouse, station, due, self.category)
    else
        local take = math.min(due, math.floor(AccountManager:balanceOf(warehouse)))
        local note = { actor = warehouse.id, party = warehouse.id }
        if AccountManager:withdraw(AccountManager:accountOf(warehouse), take, self.category, note) then paid = take end
    end
    cmp.owed = cmp.owed - paid
    return cmp.owed < 1
end

---Works out the fee of every warehouse, has the player pay the ones whose bill is due and closes the
---empty ones.
---@param now number Economy seconds
function PlayerWarehouse:update(now)
    for _, warehouse in ipairs(self:all()) do
        if now >= warehouse:get(Player.Warehouse).billAt then
            self:bill(warehouse, now)
        else
            self:accrue(warehouse, now)
        end
        self:closeIfDone(warehouse)
    end
end

-- Moving goods -------------------------------------------------------------------------------------

---Moves up to `quantity` units of an item between two inventories, as many as there are and fit.
---@param from InventoryComponent
---@param to InventoryComponent
---@param itemId integer
---@param quantity integer
---@return integer moved
local function move(from, to, itemId, quantity)
    local units = math.min(math.floor(quantity), InventoryManager:count(from, itemId),
        InventoryManager:getRoomFor(to, itemId))
    if units <= 0 or not InventoryManager:remove(from, itemId, units) then return 0 end
    InventoryManager:add(to, itemId, units)
    return units
end

---Moves up to `quantity` units of an item from the ship's hold into the player's warehouse at a
---station, which is made when there is none.
---@param station Entity
---@param itemId integer
---@param quantity integer
---@return integer moved
function PlayerWarehouse:store(station, itemId, quantity)
    local player, ship = PlayerManager:getPlayer(), PlayerManager:getShip()
    local hold = ship and ship:get(Economy.Inventory)
    if not player or not hold then return 0 end
    local warehouse = self:at(station) or self:open(player, station)
    self:accrue(warehouse, MarketplaceSystem:now())
    local moved = move(hold, warehouse:get(Economy.Inventory), itemId, quantity)
    self:closeIfDone(warehouse)
    return moved
end

---Moves up to `quantity` units of an item from the player's warehouse at a station into the ship's
---hold. What is owed is paid first; while the player can't, nothing moves.
---@param station Entity
---@param itemId integer
---@param quantity integer
---@return integer moved, boolean settled False when what is owed kept the goods here
function PlayerWarehouse:take(station, itemId, quantity)
    local warehouse, ship = self:at(station), PlayerManager:getShip()
    local hold = ship and ship:get(Economy.Inventory)
    if not warehouse or not hold then return 0, true end
    if not self:bill(warehouse, MarketplaceSystem:now()) then return 0, false end
    local moved = move(warehouse:get(Economy.Inventory), hold, itemId, quantity)
    self:closeIfDone(warehouse)
    return moved, true
end

-- Jumps and lost stations --------------------------------------------------------------------------

---Lets go of the stations of the system the player leaves, before they are destroyed: the goods out
---on orders there come back, and each warehouse notes its station's key in the atlas.
---@param systemId integer
function PlayerWarehouse:leave(systemId)
    local Atlas = require("Modules.Discovery.Managers.Atlas")
    local now = MarketplaceSystem:now()
    for _, warehouse in ipairs(self:all()) do
        local cmp = warehouse:get(Player.Warehouse)
        local station = Registry:alive(cmp.station)
        if station then
            self:accrue(warehouse, now)
            MarketplaceSystem:cancelOrdersOf(station, warehouse)
            cmp.key = Atlas:keyOf("entity", station.id)
        end
        if cmp.station then cmp.system, cmp.station = systemId, nil end
    end
end

---The live system's stations by their atlas keys, and by their names.
---@return table<string, Entity> byKey, table<string, Entity> byName
local function liveStations()
    local Atlas = require("Modules.Discovery.Managers.Atlas")
    local byKey, byName = {}, {}
    for station in Registry:view(require("Modules.Constructs.Components").SpaceStation) do
        local key, name = Atlas:keyOf("entity", station.id), EntityName.of(station, nil)
        if key then byKey[key] = station end
        if name then byName[name] = station end
    end
    return byKey, byName
end

---Finds the stations of the warehouses in the system the player enters, once its stations are built
---and the atlas has keyed them: by key, else by name (a station built since the player last arrived
---had no key when they left). A warehouse whose station isn't found goes to another (`rehouse`). After a
---load, it does so for a warehouse here whose station the save didn't bring back: that one names no
---system either.
---@param systemId integer|nil
function PlayerWarehouse:enter(systemId)
    local byKey, byName = liveStations()
    local astray = {}
    for _, warehouse in ipairs(self:all()) do
        local cmp = warehouse:get(Player.Warehouse)
        if not cmp.station and (cmp.system == nil or cmp.system == systemId) then
            local station = cmp.key and byKey[cmp.key] or byName[cmp.stationName]
            if station and not self:at(station) then
                self:settle(warehouse, station)
            else
                astray[#astray + 1] = warehouse
            end
        end
    end
    -- Once the others have theirs: a station holds one warehouse.
    for _, warehouse in ipairs(astray) do self:rehouse(warehouse) end
end

---Puts a warehouse at a station.
---@param warehouse Entity
---@param station Entity
function PlayerWarehouse:settle(warehouse, station)
    local cmp = warehouse:get(Player.Warehouse)
    cmp.station, cmp.system, cmp.key = station.id, nil, nil
    cmp.stationName = EntityName.of(station, cmp.stationName)
    self:accrue(warehouse, MarketplaceSystem:now())
end

---The station that takes in the goods of one that is gone: with a market and without a warehouse of the
---player's, of the same faction when there is one, and rather one that lets the player dock.
---@param faction string|nil The name of the faction of the one that is gone
---@return Entity|nil
function PlayerWarehouse:shelterFor(faction)
    local Reputation = require("Modules.Factions.Managers.Reputation")
    local best, bestRank
    for station in Registry:view(require("Modules.Constructs.Components").SpaceStation) do
        -- (A building depot stays only while its site is built.)
        if station:get(Economy.Marketplace) and not self:at(station) and not station:get(Construction.Depot) then
            local same = faction ~= nil and EntityName.of(FactionManager:factionOf(station), nil) == faction
            local rank = (same and 2 or 0) + (Reputation:refusal(station) and 0 or 1)
            if not best or rank > bestRank or (rank == bestRank and station.id < best.id) then
                best, bestRank = station, rank
            end
        end
    end
    return best
end

---Moves a warehouse whose station isn't there any more to another in the system, and tells the player;
---with none to take it (`shelterFor`), it is lost. A system's stations are made anew from its history on
---every arrival, so one may be missing, or have another name, though nothing happened to it.
---@param warehouse Entity
---@param to Entity|nil The station it goes to, unless one is there already
function PlayerWarehouse:rehouse(warehouse, to)
    local cmp, units = warehouse:get(Player.Warehouse), self:unitsOf(warehouse)
    local from, station = cmp.stationName, to and not self:at(to) and to or self:shelterFor(cmp.faction)
    if not station then return self:lose(warehouse) end
    self:settle(warehouse, station)
    Log.Info("PlayerWarehouse: %s is gone, its %d units of the player's are at %s", from, units, cmp.stationName)
    if units > 0 then
        notice("%s is gone: the %d units in your warehouse are at %s now", from, units, cmp.stationName)
    end
end

---Loses a warehouse with its station, and tells the player.
---@param warehouse Entity
function PlayerWarehouse:lose(warehouse)
    local name, units = warehouse:get(Player.Warehouse).stationName, self:unitsOf(warehouse)
    Log.Info("PlayerWarehouse: %s is gone, with %d units of the player's", name, units)
    if units > 0 then notice("%s is gone, and the %d units in your warehouse with it", name, units) end
    self:close(warehouse)
end

---Loses the warehouse at a station that was destroyed.
---@param station Entity
function PlayerWarehouse:onStationLost(station)
    local warehouse = self:at(station)
    if warehouse then self:lose(warehouse) end
end

---Moves the warehouse at a building site that is no more to another station (`rehouse`): the goods stay the
---player's to get at.
---@param site Entity
---@param to Entity|nil Where they go
function PlayerWarehouse:onSiteLost(site, to)
    local warehouse = self:at(site)
    if not warehouse then return end
    self:accrue(warehouse, MarketplaceSystem:now())
    MarketplaceSystem:cancelOrdersOf(site, warehouse)
    self:rehouse(warehouse, to)
end

return PlayerWarehouse()

local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local ShipFit = require("Modules.Fitting.ShipFit")
local RepairConfig = require("Config.Economy.RepairConfig")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local HullClasses = require("Shared.Economy.HullClasses")
local StartPrices = require("Shared.Economy.StartPrices")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Items = require("Shared.Registries.Items")

local function docking() return require("Modules.Docking.Systems.DockingSystem") end
local function market() return require("Modules.Economy.Systems.MarketplaceSystem") end
local function players() return require("Modules.Player.Managers.PlayerManager") end
local function warehouses() return require("Modules.Player.Managers.PlayerWarehouse") end

-- Design: doc/script/docking.md ("Repairs")

---Repairs at stations: every station mends the hull and the armor of a ship docked there, for its owner's credits,
---`RepairConfig.perS` of the hull a second.
---
---The price is worked out once, when the repair begins, for each point of hull or armor: the alloy and steel that
---went into so much of the hull (`RepairConfig.metalShare` of its drydock recipe), and labour, which is dearer where
---there is little order. The metal comes from the station's stock at its asking price; what it lacks from the hold and
---the warehouse of the player, for the ship they fly; the rest from outside, at `ConstructionConfig.importFactor`
---times its start price. The owner pays as the work goes on, so a ship that leaves half-way has paid for what was
---mended. The work ends when the ship is whole or leaves, or the owner's credits run out.
---
---The player has a ship mended when they want to (`begin`). A captain of anyone else does so on docking with less than
---`RepairConfig.captainBelow` of the hull left, when the owner can pay for all of it. A ship of a home fleet is
---mended where it lies at anchor by its base (`HomeFleetSystem`), at the same price.
---@class ShipRepair
---@overload fun(self: ShipRepair): ShipRepair class internal
---@overload fun(): ShipRepair class external
local ShipRepair = Class("ShipRepair", function(self)
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("Docked", function(e) self:onDocked(e.ship, e.station) end)
end)

-- What the payments go under in the books.
ShipRepair.category = "repairs"
-- Simulated seconds between two steps of the work.
local STEP_S = 0.5

---@class RepairMetal
---@field item integer
---@field units number What the whole repair takes of it
---@field stock number Of them out of the station's stock
---@field own number Of them the player's
---@field outside number Of them from outside

---@class RepairQuote
---@field points number Points of hull and armor to mend
---@field seconds number How long it takes
---@field total integer Credits
---@field imported number Of them for metal from outside
---@field metals RepairMetal[]

---@class RepairJob
---@field station Entity
---@field quote RepairQuote As the repair began: it sets the price of a point
---@field anchored boolean Lies by the station (a home fleet's ship) rather than in a port of it
---@field due number Credits not billed yet
---@field dueOutside number Of what was billed, what the station still has to pay for metal from outside
---@field used number Points mended
---@field taken table<integer, integer> Item -> units of the player's own used up

function ShipRepair:clear()
    ---@type table<integer, RepairJob> By the ship's id
    self.jobs = {}
    self.untilStep = STEP_S
    -- The part of a unit each station has used up of an item in its stock, by the station's id, then the item.
    ---@type table<integer, table<integer, number>>
    self.begun = {}
end

-- What it costs --------------------------------------------------------------------------------------

---What is broken on a ship.
---@param ship Entity
---@return number points Of its hull and armor; 0 for one that is whole or destroyed
---@return number whole Points of the whole hull and the plates its kind is built with
---@return number left The share of its hull and armor left
function ShipRepair:damageOf(ship)
    local health = ship:get(CoreComponents.Health)
    if not health or health:isDestroyed() then return 0, 1, 0 end
    local most, now, defense = health:getMaxHealth(), health:getCurrentHealth(), ship:get(Constructs.Defense)
    if defense then most, now = most + defense:getMaxArmor(), now + defense:getArmor() end
    return most - now, ShipFit.strengthOf(ship), now / most
end

---The metals in the ship's hull that a repair takes, with the units its drydock recipe has of each.
---@param ship Entity
---@return { item: integer, count: integer }[]
local function metalsOf(ship)
    local data = ship:get(Constructs.ShipData)
    local recipe = HullClasses:recipeOfSize(data and data:getHull() or Enums.ShipHulls.Solo)
    local metals = {}
    for _, input in ipairs(recipe and recipe.inputs or {}) do
        local id = input.item.id
        if id == Items.Intermediates.StructuralAlloy.id or id == Items.RefinedMaterials.Steel.id then
            metals[#metals + 1] = { item = id, count = input.count }
        end
    end
    return metals
end

---The inventories the player's own metal may come from: the hold of the ship they fly, then their warehouse at the
---station. None for any other ship.
---@param ship Entity
---@param station Entity
---@return InventoryComponent[]
local function ownStores(ship, station)
    if ship ~= players():getShip() then return {} end
    local warehouse = warehouses():at(station)
    return { ship:get(Economy.Inventory), warehouse and warehouse:get(Economy.Inventory) or nil }
end

---What the station would ask for mending all of a ship now, or nil for one that is whole.
---@param ship Entity
---@param station Entity
---@return RepairQuote|nil
function ShipRepair:quote(ship, station)
    local points, whole = self:damageOf(ship)
    if points <= 0 then return nil end
    local hull = points / whole * RepairConfig.metalShare
    local inventory, selling = station:get(Economy.Inventory), station:get(Economy.Marketplace)
    local metals, cost, worth, imported = {}, 0, 0, 0
    for _, metal in ipairs(metalsOf(ship)) do
        local id, units = metal.item, metal.count * hull
        local held = (inventory and InventoryManager:count(inventory, id) or 0)
            + (selling and market():goodsHeldBy(station, station, id) or 0)
        local stock = math.min(units, held)
        local own = 0
        for _, store in ipairs(ownStores(ship, station)) do own = own + InventoryManager:count(store, id) end
        own = math.min(units - stock, own)
        local start, outside = StartPrices:of(id), units - stock - own
        if stock > 0 then cost = cost + stock * (selling and market():getSuggestedAskPrice(station, id) or start) end
        imported = imported + outside * start * ConstructionConfig.importFactor
        worth = worth + units * start
        metals[#metals + 1] = { item = id, units = units, stock = stock, own = own, outside = outside }
    end
    local lawless = require("Modules.Factions.Systems.LawlessnessSystem"):levelOf(station)
    cost = cost + worth * RepairConfig.labourShare * (1 + lawless)
    -- An owner pays themself nothing for the metal and work of their own station.
    if AccountManager:accountOf(ship) == AccountManager:accountOf(station) then cost = 0 end
    return { points = points, seconds = points / (whole * RepairConfig.perS), imported = imported, metals = metals,
        total = math.floor(cost + imported + 0.5) }
end

---The station a ship is docked at, or nil.
---@param ship Entity
---@return Entity|nil
local function portOf(ship)
    if not docking():isDocked(ship) then return nil end
    return Registry:alive(ship:get(require("Modules.Docking.Components").Docking):getStation())
end

---What the station a ship is docked at would ask, or nil: it is whole, in space, or being mended.
---@param ship Entity
---@return RepairQuote|nil quote, Entity|nil station
function ShipRepair:offer(ship)
    local station = not self.jobs[ship.id] and portOf(ship) or nil
    local quote = station and self:quote(ship, station)
    if not quote then return nil, nil end
    return quote, station
end

-- The work --------------------------------------------------------------------------------------------

---Starts mending a ship where it is docked, or by `base` where it lies at anchor.
---@param ship Entity
---@param base Entity|nil
---@return RepairQuote|nil quote Nil when there is nothing to mend or nowhere to do it
function ShipRepair:begin(ship, base)
    local station = base or portOf(ship)
    local quote = station and not self.jobs[ship.id] and self:quote(ship, station)
    if not station or not quote then return nil end
    self.jobs[ship.id] = { station = station, quote = quote, anchored = base ~= nil, due = 0, dueOutside = 0,
        used = 0, taken = {} }
    return quote
end

---Ends the work on a ship: what was mended stays, and is paid for.
---@param ship Entity
function ShipRepair:stop(ship)
    self.jobs[ship.id] = nil
end

---@param ship Entity
---@return boolean
function ShipRepair:isMending(ship)
    return self.jobs[ship.id] ~= nil
end

---Whether it is being mended at anchor by its base.
---@param ship Entity
---@return boolean
function ShipRepair:isAnchored(ship)
    local job = self.jobs[ship.id]
    return job ~= nil and job.anchored
end

---Simulated seconds until a ship being mended is whole; 0 for any other.
---@param ship Entity
---@return number
function ShipRepair:secondsLeft(ship)
    if not self.jobs[ship.id] then return 0 end
    local points, whole = self:damageOf(ship)
    return points / (whole * RepairConfig.perS)
end

---Whether a captain has their ship mended on their own: it has lost enough of its hull, and the owner can pay. The
---player decides about theirs.
---@param ship Entity
---@param station Entity
---@return boolean
function ShipRepair:wanted(ship, station)
    local player = players():getPlayer()
    if self.jobs[ship.id] or ship == players():getShip() or player and AccountManager:payerOf(ship) == player then
        return false
    end
    local _, _, left = self:damageOf(ship)
    if left <= 0 or left >= RepairConfig.captainBelow then return false end
    local quote = self:quote(ship, station)
    return quote ~= nil and AccountManager:balanceOf(ship) >= quote.total
end

---@param ship Entity
---@param station Entity
function ShipRepair:onDocked(ship, station)
    if self:wanted(ship, station) then self:begin(ship) end
end

---Takes a whole unit of an item out of a station's stock, of what it has up for sale when it holds no other.
---@param station Entity
---@param itemId integer
local function takeStock(station, itemId)
    local inventory = station:get(Economy.Inventory)
    if not inventory or InventoryManager:remove(inventory, itemId, 1) then return end
    for _, order in ipairs(market():getOrdersOf(station, station)) do
        if order:get(Economy.Item):getItem() == itemId then market():cancelOrder(station, order) end
    end
    InventoryManager:remove(inventory, itemId, 1)
end

---Uses up the metal for the points mended from `before` to `after`.
---@param ship Entity
---@param job RepairJob
---@param before number
---@param after number
---@return number extra Credits for metal of the player's that isn't there any more
function ShipRepair:useMetal(ship, job, before, after)
    local extra, stationId = 0, job.station.id
    self.begun[stationId] = self.begun[stationId] or {}
    local begun = self.begun[stationId]
    for _, metal in ipairs(job.quote.metals) do
        local from = before / job.quote.points * metal.units
        local to = after / job.quote.points * metal.units
        begun[metal.item] = (begun[metal.item] or 0) + math.min(to, metal.stock) - math.min(from, metal.stock)
        while begun[metal.item] >= 1 do
            takeStock(job.station, metal.item)
            begun[metal.item] = begun[metal.item] - 1
        end
        local own, taken = math.max(0, math.min(to - metal.stock, metal.own)), job.taken[metal.item] or 0
        while taken < own - 1e-6 do
            local found = false
            for _, store in ipairs(ownStores(ship, job.station)) do
                found = found or InventoryManager:remove(store, metal.item, 1)
            end
            if not found then extra = extra + StartPrices:of(metal.item) * ConstructionConfig.importFactor end
            taken = taken + 1
        end
        job.taken[metal.item] = taken
    end
    local warehouse = next(job.taken) and warehouses():at(job.station)
    if warehouse then warehouses():closeIfDone(warehouse) end
    return extra
end

---Bills the owner for `amount` more, in whole credits; the station pays for the metal it had brought from outside.
---@param ship Entity
---@param job RepairJob
---@param amount number
---@param last boolean The work is done: no part of a credit is left over
---@return boolean paid
function ShipRepair:bill(ship, job, amount, last)
    local due = job.due + amount
    local whole = math.floor(due + (last and 0.5 or 0))
    local from, to = AccountManager:accountOf(ship), AccountManager:accountOf(job.station)
    if whole > 0 then
        local note = { party = job.station.id, actor = ship.id }
        if not to or from == to then
            if not AccountManager:withdraw(from, whole, self.category, note) then return false end
        elseif not AccountManager:transfer(from, to, whole, self.category, note) then
            return false
        end
    end
    job.due = due - whole
    if to and from ~= to and job.quote.total > 0 then
        job.dueOutside = job.dueOutside + whole * job.quote.imported / job.quote.total
        local outside = math.floor(job.dueOutside)
        if outside > 0 and AccountManager:withdraw(to, outside, "purchases") then
            job.dueOutside = job.dueOutside - outside
        end
    end
    return true
end

---Mends what `seconds` allow for on one ship.
---@param ship Entity
---@param job RepairJob
---@param seconds number
---@return boolean goesOn
function ShipRepair:mend(ship, job, seconds)
    if not Registry:hasEntity(job.station) or not job.anchored and portOf(ship) ~= job.station then return false end
    local points, whole = self:damageOf(ship)
    if points <= 0 then return false end
    local done = math.min(points, whole * RepairConfig.perS * seconds)
    local last = done >= points
    if not self:bill(ship, job, done / job.quote.points * job.quote.total, last) then
        if ship == players():getShip() then
            require("UI.HmGui.Views.Gameplay.InGame"):noticef("The repair stops: you are out of credits.")
        end
        return false
    end
    local health, defense = ship:get(CoreComponents.Health), ship:get(Constructs.Defense)
    local hull = math.min(done, health:getMaxHealth() - health:getCurrentHealth())
    health:setCurrentHealth(last and health:getMaxHealth() or health:getCurrentHealth() + hull)
    if defense then defense:repairArmor(last and defense:getMaxArmor() or done - hull) end
    job.due = job.due + self:useMetal(ship, job, job.used, job.used + done)
    job.used = job.used + done
    return not last
end

---Mends each ship in work for `seconds`.
---@param seconds number
function ShipRepair:update(seconds)
    local ended = {}
    for id, job in pairs(self.jobs) do
        local ship = Registry:alive(id)
        if not ship or not self:mend(ship, job, seconds) then ended[#ended + 1] = id end
    end
    for _, id in ipairs(ended) do self.jobs[id] = nil end
end

---@param e EventData
function ShipRepair:onPreSim(e)
    if not next(self.jobs) then return end
    self.untilStep = self.untilStep - e:deltaTime()
    if self.untilStep > 0 then return end
    local seconds = STEP_S - self.untilStep
    self.untilStep = STEP_S
    self:update(seconds)
end

return ShipRepair()

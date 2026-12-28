local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local FittingComponents = require("Modules.Fitting.Components")
local FitRules = require("Modules.Fitting.FitRules")
local FittingData = require("Modules.Fitting.FittingData")
local ModuleDesigns = require("Modules.Fitting.ModuleDesigns")
local ShipFit = require("Modules.Fitting.ShipFit")
local ShipModule = require("Modules.Fitting.ShipModule")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerShipSales = require("Modules.Player.Managers.PlayerShipSales")
local ShipPrices = require("Modules.Spawning.Managers.ShipPrices")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/player.md

---Refits a ship of the player's at the station it is docked at: a module bought there goes straight into one
---of its slots, and the station buys the one that comes out; or a module is taken out and sold. One sum
---changes hands, between the player and the station's owner. Any station sells a module of every design the
---game has, at its market's prices (`ShipPrices.modulePrice`), and fits the lasers the player found
---(`LaserDesigns`) for nothing: those stay the player's when they come out, as worn as they are then. `quote`
---says what a change costs and `blocker` why it can't be made; `refit` makes it.
---@class PlayerRefit
local PlayerRefit = {}

-- What a station pays for a used module, as a share of its price there, before its health: to tune. With the
-- most its market can add (`PlayerShipSales.MOST_FACTOR`) it is less than the module costs there, so buying
-- one and selling it back always loses credits.
PlayerRefit.WORTH = 0.7

local LASER = "mining-laser"
-- Designs no station sells, by id: made for a drone, not a ship.
local NOT_SOLD = { ["capacitor-sm-drone"] = true }

---The laser the player found that a module is, or that a design is of; nil for any other.
---@param module ShipModule|ModuleDesign
---@return LaserDesign|nil
function PlayerRefit.foundOf(module)
    local laser = module.type == LASER and LaserDesigns.get(module.stats.model)
    return laser and laser.state and laser or nil
end

---The module of `design` that would go into a slot: a new one, or the laser the player found, with the health
---it had when it came out of its last ship.
---@param design ModuleDesign
---@return ShipModule
function PlayerRefit.moduleOf(design)
    local found = PlayerRefit.foundOf(design)
    return ShipModule.create(design, { health = design.health * (found and found.condition or 1) })
end

---What a module of `design` costs at `station`: nothing for a laser the player found.
---@param station Entity
---@param design ModuleDesign
---@return integer
function PlayerRefit.priceOf(station, design)
    return PlayerRefit.foundOf(design) and 0 or ShipPrices.modulePrice(design, station)
end

---What tells one design on offer from another: its id, or a found laser's model, as all of those are built on
---one design.
---@param design ModuleDesign
---@return string
function PlayerRefit.keyOf(design)
    local found = PlayerRefit.foundOf(design)
    return found and found.model or design.id
end

---@param key string By `keyOf`
---@return ModuleDesign|nil
function PlayerRefit.designOf(key)
    return FittingData.get().designs[key] or ShipFit.laserDesign(key)
end

---@class RefitOffer A design a station fits
---@field design ModuleDesign
---@field price integer
---@field found LaserDesign|nil The laser the player found that it is

---What `station` fits: the lasers the player found, then the modules it sells, in the catalogue's order.
---@param station Entity
---@return RefitOffer[]
function PlayerRefit.offers(station)
    local offers, factors = {}, {}
    for _, laser in ipairs(LaserDesigns.list()) do
        local design = laser.state and ShipFit.laserDesign(laser.model)
        if design then offers[#offers + 1] = { design = design, price = 0, found = laser } end
    end
    for _, design in ipairs(ModuleDesigns.list()) do
        if not NOT_SOLD[design.id] then
            offers[#offers + 1] = { design = design, price = ShipPrices.modulePrice(design, station, factors) }
        end
    end
    return offers
end

---What `station` pays for a module: a share of its price there (`WORTH`), by its health, and for a plate also by the
---armor left of it: a shot-up one swapped for a new one costs what it lacks. Nothing for a laser the player found,
---which isn't sold.
---@param station Entity
---@param module ShipModule
---@param ship Entity|nil The ship it is in; nil: a plate counts as whole
---@return integer
function PlayerRefit.worthOf(station, module, ship)
    if PlayerRefit.foundOf(module) then return 0 end
    local price = ShipPrices.modulePrice(module, station, nil, PlayerShipSales.MOST_FACTOR)
    local left = ship and module.type == "armor-plating" and ShipFit.armorLeft(ship) or 1
    return math.floor(price * PlayerRefit.WORTH * ShipModule.condition(module) * left)
end

---@param ship Entity
---@return HullSlot[]
local function slotsOf(ship)
    local slots = ship:get(FittingComponents.Slots)
    return slots and slots:getBuilt() and slots:getSlots() or {}
end

---The ship's slots a module of `design` fits, by its type and size.
---@param ship Entity
---@param design ModuleDesign
---@return HullSlot[]
function PlayerRefit.slotsFor(ship, design)
    local data, list = FittingData.get(), {}
    for _, slot in ipairs(slotsOf(ship)) do
        if FitRules.fits(data, slot, design) then list[#list + 1] = slot end
    end
    return list
end

---@param module ShipModule
---@param design ModuleDesign
---@return boolean
local function isOf(module, design)
    return module.blueprint == design.id and module.stats.model == design.stats.model
end

---Where a module of `design` would go when the player names no slot: into an empty one it fits, else in place
---of a module of another design, else of its own. Nil when it fits none. A mining laser goes in place of one of
---another model even with a slot empty: a ship's lasers all work as its first one does (`StatFold`), so beside
---the old one it would mine no better than that.
---@param ship Entity
---@param design ModuleDesign
---@return HullSlot|nil
function PlayerRefit.bestSlot(ship, design)
    local fitting, slots = PlayerRefit.slotsFor(ship, design), ship:get(FittingComponents.Slots)
    local data = FittingData.get()
    local function first(isFree) return FitRules.slotFor(data, fitting, design, isFree) end
    local function isOtherLaser(slot)
        local module = slots:getModule(slot.id)
        return module ~= nil and module.type == LASER and not isOf(module, design)
    end
    return design.type == LASER and first(isOtherLaser)
        or first(function(slot) return slots:getModule(slot.id) == nil end)
        or first(function(slot) return not isOf(slots:getModule(slot.id), design) end)
        or fitting[1]
end

---@class RefitQuote
---@field slot HullSlot
---@field design ModuleDesign|nil What goes into it; nil: it is left empty
---@field old ShipModule|nil What comes out of it, which the station buys, unless the player `keeps` it
---@field keeps boolean Whether what comes out is a laser the player found
---@field price integer What the module bought costs
---@field refund integer What the station pays for the old one
---@field net integer What the player pays in all; under 0, what they are paid

---What it costs at `station` to put a module of `design` into the ship's slot `id`, or to empty that slot
---(nil). Nil when that would change nothing: no such slot, or nothing in it to take out.
---@param station Entity
---@param ship Entity
---@param id string
---@param design ModuleDesign|nil
---@return RefitQuote|nil
function PlayerRefit.quote(station, ship, id, design)
    local slots = ship:get(FittingComponents.Slots)
    local slot = slots and slots:getBuilt() and slots:getSlot(id)
    local old = slot and slots:getModule(id)
    if not slot or not (design or old) then return nil end
    local price = design and PlayerRefit.priceOf(station, design) or 0
    local refund = old and PlayerRefit.worthOf(station, old, ship) or 0
    return { slot = slot, design = design, old = old, keeps = old ~= nil and PlayerRefit.foundOf(old) ~= nil,
        price = price, refund = refund, net = price - refund }
end

---How much more the ship carries than its hold would take after the change, kg; 0 when it all fits.
---@param ship Entity
---@param quote RefitQuote
---@return number
local function overload(ship, quote)
    local inventory = ship:get(Economy.Inventory)
    local capacity = inventory and inventory:getCapacity()
    local built = capacity and quote.design and PlayerRefit.moduleOf(quote.design) or nil
    local trial = capacity and ShipFit.try(ship, quote.slot.id, built)
    if not trial then return 0 end
    local was = ship:get(FittingComponents.Slots):getStats()
    if trial.stats.hold >= was.hold then return 0 end
    -- A hold never gets smaller than nothing (`ShipFit`), so an empty one always has room for its cargo.
    local after = math.max(0, capacity + trial.stats.hold - was.hold)
    return math.max(0, InventoryManager:getMass(inventory) - after)
end

---Why a mining laser can't go into its slot, as the player reads it; nil when it can. One the player found is a
---single laser, on one ship at a time, and that ship's only one: all of a ship's lasers work as its first one
---does (`StatFold`).
---@param ship Entity
---@param quote RefitQuote
---@return string|nil
local function laserBlocker(ship, quote)
    local found, slots = PlayerRefit.foundOf(quote.design), ship:get(FittingComponents.Slots)
    if found and found.state ~= "stored" then return "It is in use on one of your ships" end
    for _, slot in ipairs(slots:getSlots()) do
        local other = slot.id ~= quote.slot.id and slots:getModule(slot.id)
        if other and other.type == LASER and (found or PlayerRefit.foundOf(other)) then
            return "A laser you found has to be a ship's only one"
        end
    end
    return nil
end

---Why a module of `design` can't go into `slot`, as the player reads it; nil when it fits.
---@param slot HullSlot
---@param design ModuleDesign
---@return string|nil
local function slotBlocker(slot, design)
    local data, own = FittingData.get(), FitRules.leftTo(slot, design.type)
    if own then return string.format("It goes in the ship's own %s slot", data.slotTypes[own].name:lower()) end
    return not FitRules.fits(data, slot, design) and "It doesn't fit this slot" or nil
end

---Why the ship itself can't take the change, as the player reads it; nil when it can.
---@param ship Entity
---@param quote RefitQuote
---@return string|nil
local function shipBlocker(ship, quote)
    local design, old = quote.design, quote.old
    if ship:get(Economy.Mining) then return "Turn the mining laser off first" end
    local why = design and slotBlocker(quote.slot, design)
    if why then return why end
    if design and old and isOf(old, design) and ShipModule.condition(old) >= 1 then
        return "This slot has one already"
    end
    why = design and design.type == LASER and laserBlocker(ship, quote)
    if why then return why end
    local over = overload(ship, quote)
    if over > 0 then return string.format("Its hold would be %.1f t too small for its cargo", over / 1000) end
    return nil
end

---Why the change can't be made now, as the player reads it; nil when it can.
---@param station Entity
---@param ship Entity
---@param quote RefitQuote
---@return string|nil
function PlayerRefit.blocker(station, ship, quote)
    if ship ~= PlayerManager:getShip() and not PlayerFleet:owns(ship) then return "This ship isn't yours" end
    if not PlayerShipSales.isDockedAt(station, ship) then return "Dock at a station to refit" end
    local why = shipBlocker(ship, quote)
    if why then return why end
    if quote.net > PlayerManager:credits() then return "Not enough credits" end
    if -quote.net > AccountManager:balanceOf(station) then return "The station can't pay for it" end
    return nil
end

---Pays the sum of a quote, from the player to the station or back.
---@param station Entity
---@param net integer
---@return boolean paid
local function pay(station, net)
    if net == 0 then return true end
    local from, to = AccountManager:accountOf(PlayerManager:getPlayer()), AccountManager:accountOf(station)
    if net < 0 then from, to = to, from end
    return AccountManager:transfer(from, to, math.abs(net), "equipment")
end

---Puts a module of `design` (`moduleOf`) into the slot `id` of a ship docked at `station`, or empties that slot
---(nil). What comes out is sold to the station; a laser the player found is theirs again.
---@param station Entity
---@param ship Entity
---@param id string
---@param design ModuleDesign|nil
---@return boolean done
---@return string|nil why Not, as the player reads it
function PlayerRefit.refit(station, ship, id, design)
    local quote = PlayerRefit.quote(station, ship, id, design)
    if not quote then return false, "There is nothing to change" end
    local why = PlayerRefit.blocker(station, ship, quote)
    if why then return false, why end
    if not pay(station, quote.net) then return false, "The payment didn't go through" end
    local _, before, condition = ShipFit.lasersOf(ship)
    if design then
        ShipFit.fit(ship, id, PlayerRefit.moduleOf(design))
    else
        ShipFit.unfit(ship, id)
    end
    local _, after = ShipFit.lasersOf(ship)
    if after ~= before then LaserDesigns.swapped(before, after, condition) end
    if design and design.type == LASER then WorldEvents:report("PlayerUsed", { action = "fitLaser" }) end
    return true, nil
end

return PlayerRefit

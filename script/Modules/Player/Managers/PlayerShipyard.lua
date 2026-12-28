local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local Economy = require("Modules.Economy.Components")
local EconomySystems = require("Modules.Economy.Systems")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ShipPrices = require("Modules.Spawning.Managers.ShipPrices")
local HullClasses = require("Shared.Economy.HullClasses")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local ShipTrust = require("Modules.Factions.Managers.ShipTrust")

-- Design: doc/script/player.md

---The player's shipyard: the ships a station sells the player, ready to fly, and their sale. Each kind
---(`Shelves`) is offered on the design the player's next ship of it is built on (they take the kind's
---designs in turn, `designOf`): its hull with the kind's default loadout and the design's guns. Its
---price is the hull's asking price at the yard, while it has one in stock, plus its parts' at the
---station's market (`ShipPrices`, which prices a project's ships the same); a station of a system
---without a shipyard sells the hull for the spawner's `shipCost` times its class's weight, from afar. A
---sale takes a hull from the yard's stock and the price from the player's account to the yard's, and
---spawns a ship of the design beside the station, crewed by the player's employees.
---
---A warship is sold for a standing with the realm (`ShipTrust`): short of it, the offer is shown with what
---it takes, and can't be bought.
---
---The hull a kind is built from (`hullItemOf`, its hull class's) and what a part costs
---(`ShipPrices.partPrice`) are one function each, so either can change on its own.
---@class PlayerShipyard
local PlayerShipyard = {}

-- The kinds a shipyard sells the player, by the shelf they stand on: those that work, and its warships by size.
PlayerShipyard.Kinds = { "Hauler", "Miner", "Fighter" }
PlayerShipyard.Shelves = {
    { id = "new", name = "LIGHT SHIPS", kinds = PlayerShipyard.Kinds },
    { id = "far", name = "EXPLORATION", kinds = { "ExpeditionShip" } },
    { id = "escorts", name = "ESCORT SHIPS", kinds = { "Bomber", "Corvette", "Frigate" } },
    { id = "warships", name = "WARSHIPS", kinds = { "Destroyer", "Cruiser", "Battleship" } },
}

---@return table Spawner (`SpawnerSystem`)
local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---The hull item a ship of `kind` is built from: its hull class's (`HullClasses`).
---@param kind string
---@return table item
function PlayerShipyard.hullItemOf(kind)
    return Items.Constructs["ShipHull," .. HullClasses:classOf(kind)]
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
    if not spawner():hasShipyard() and station:get(Economy.Marketplace) then
        return spawner().shipCost * HullClasses:weightOf(kind), nil
    end
    return nil, 0
end

---Who sells a station's ships: the station when it is a shipyard, else the faction that holds the system.
---@param station Entity
---@return Entity|nil
local function sellerAt(station)
    return spawner():shipyardEntryOf(station) and station or TerritoryManager:systemGovernor()
end

---The hull of a ship of `kind` as a part of its price, at `price`.
---@param kind string
---@param price number
---@return ShipOfferPart
function PlayerShipyard.hullPart(kind, price)
    local item = PlayerShipyard.hullItemOf(kind)
    local class = item.name:match("^ShipHull,(.+)$") or item.name
    return { name = class .. " hull", type = "hull", price = math.floor(price) }
end

---@class ShipDesignView
---@field seed integer
---@field index integer Which of the kind's designs it is
---@field of integer How many designs the kind has
---@field mesh Mesh|nil Its hull, once made
---@field slots SlotsComponent|nil Its slots and their modules, once its hull is made
---@field guns table<string, string>|nil Its guns' names by mount role, once its hull is made

-- Each design's hull and slots, once worked out, by "<kind>:<seed>", for one player: the id of
-- `designsFor`. Another player (a new or loaded game's) starts afresh, as a design's hull config
-- comes from its owner (`hullConfigOf`) and a seed may come back.
local designs, designsFor = {}, nil

---@param kind string
---@return integer The player's ships of `kind`
local function owned(kind)
    local count = 0
    for _, row in ipairs(require("Modules.Player.Managers.PlayerFleet"):ships()) do
        if row.kind == kind then count = count + 1 end
    end
    return count
end

---Which of the player's designs of `kind` their next ship of it is built on: they take them in turn
---(`SpawnerSystem:designsOf`). Makes no hull.
---@param kind string
---@return integer index
---@return integer[] seeds
---@return Mesh[]|nil hulls Of the designs, once asked for
function PlayerShipyard.nextDesign(kind)
    local seeds, held = spawner():designsOf(PlayerManager:getPlayer(), ShipKinds[kind])
    return owned(kind) % #seeds + 1, seeds, held
end

---The design the player's next ship of `kind` is built on (`nextDesign`). Its hull is made over frames
---(`prepareDesigns`); until then the view has only its seed, unless `now` makes the hull at once.
---@param kind string
---@param now boolean|nil
---@return ShipDesignView|nil
function PlayerShipyard.designOf(kind, now)
    local s, def, player = spawner(), ShipKinds[kind], PlayerManager:getPlayer()
    if not def or not player then return nil end
    if designsFor ~= player.id then designs, designsFor = {}, player.id end
    local index, seeds, held = PlayerShipyard.nextDesign(kind)
    local seed = seeds[index]
    local key = kind .. ":" .. seed
    if designs[key] then return designs[key] end
    local config = s.hullConfigOf(def, { owner = player })
    config.scale = s.scaleOf(config, seed)
    if not held then s:prepareDesigns(player, def, config) end
    if not (held and held[index]) and not now then return { seed = seed, index = index, of = #seeds } end
    local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
    local shipType, hullConfig = s.designShape(def, seed, config)
    designs[key] = {
        seed = seed, index = index, of = #seeds,
        mesh = ShipGenerator:hull(seed, shipType, hullConfig),
        slots = ShipGenerator:slotsOf(seed, shipType, hullConfig),
        guns = ShipPrices.gunsOf(def, seed, config),
    }
    return designs[key]
end

---@class ShipOffer
---@field kind string
---@field hull ShipOfferPart Its hull, at the yard's asking price
---@field parts ShipOfferPart[]|nil Once its design's hull is made
---@field modules integer|nil What its parts cost together
---@field price integer|nil Its hull and its parts
---@field stock integer|nil Hulls on hand (nil: no limit)
---@field inStock boolean
---@field design ShipDesignView|nil
---@field needs string|nil Why the realm doesn't sell it to the player (`ShipTrust.reason`)

---The ship of `kind` a station offers the player; nil where none is sold. Its parts and its price come
---with its design's hull (`designOf`, at once with `now`).
---@param station Entity
---@param kind string
---@param now boolean|nil
---@return ShipOffer|nil
function PlayerShipyard.offerOf(station, kind, now)
    local hullPrice, stock = PlayerShipyard.hullAt(station, kind)
    if not hullPrice then return nil end
    local offer = {
        kind = kind, stock = stock, inStock = not stock or stock > 0,
        hull = PlayerShipyard.hullPart(kind, hullPrice),
        design = PlayerShipyard.designOf(kind, now),
    }
    local seller = sellerAt(station)
    local level = ShipTrust.short(PlayerManager:getPlayer(), kind, seller)
    offer.needs = level and ShipTrust.reason(level, seller)
    local slots = offer.design and offer.design.slots
    if not slots then return offer end
    offer.parts = ShipPrices.partsOf(slots, offer.design.guns or {}, station)
    offer.modules = ShipPrices.total(offer.parts)
    offer.price = offer.hull.price + offer.modules
    return offer
end

---The ships a station sells the player, those of one shelf (`Shelves`, by id; the first by default): none at a
---station that sells none.
---@param station Entity|nil
---@param shelf string|nil
---@return ShipOffer[]
function PlayerShipyard:offers(station, shelf)
    if not station or not Registry:hasEntity(station) then return {} end
    local offers, kinds = {}, PlayerShipyard.Kinds
    for _, other in ipairs(PlayerShipyard.Shelves) do
        if other.id == shelf then kinds = other.kinds end
    end
    for _, kind in ipairs(kinds) do
        local offer = PlayerShipyard.offerOf(station, kind)
        if not offer then return {} end
        offers[#offers + 1] = offer
    end
    return offers
end

---Why the player can't buy `offer` now: "trust" while the realm doesn't sell it to them, "design" while its
---design's hull is made, "stock" with no hull on hand, "credits" when they can't pay; nil when they can.
---@param offer ShipOffer
---@return string|nil
function PlayerShipyard.blocker(offer)
    local player = PlayerManager:getPlayer()
    if offer.needs then return "trust" end
    if not offer.price then return "design" end
    if not offer.inStock then return "stock" end
    if not player or AccountManager:balanceOf(player) < offer.price then return "credits" end
    return nil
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

---Buys the ship of `kind` the station offers the player (`offerOf`), paid to the shipyard (or spent,
---with none): a ship of its design, spawned beside the station, crewed by the player's employees.
---Nil and why (`blocker`) when it can't be had.
---@param station Entity
---@param kind string
---@return Entity|nil ship
---@return number|string|nil price Or why not
function PlayerShipyard:buy(station, kind)
    local player = PlayerManager:getPlayer()
    if not player or not station or not Registry:hasEntity(station) then return nil, "none" end
    local offer = PlayerShipyard.offerOf(station, kind, true)
    if not offer then return nil, "none" end
    local why = PlayerShipyard.blocker(offer)
    if why then return nil, why end
    local s = spawner()
    if s:shipyardEntryOf(station) then
        if not takeHull(station, PlayerShipyard.hullItemOf(kind), player, offer.price) then return nil, "stock" end
    elseif not AccountManager:withdraw(AccountManager:accountOf(player), offer.price, "ships") then
        return nil, "credits"
    end
    local ship = s:spawnAgent({
        kind = kind, position = s:besideStation(station, #s.agents + 1), owner = player, seed = offer.design.seed,
    })
    Log.Info("[Shipyard] %s bought %s for %d", tostring(player), tostring(ship), offer.price)
    return ship, offer.price
end

return PlayerShipyard

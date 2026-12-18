local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local Economy = require("Modules.Economy.Components")
local EconomySystems = require("Modules.Economy.Systems")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---The player's shipyard: the ships a station sells the player, ready to fly, and their sale. Each kind
---(`Kinds`) is offered on the design the player's next ship of it is built on (they take the kind's
---designs in turn, `designOf`): its hull with the kind's default loadout. Its price is the hull's
---asking price at the yard, while it has one in stock, plus its parts' (`partPrice`); a station of a
---system without a shipyard sells the hull for the spawner's `shipCost`, from afar. A sale takes a
---hull from the yard's stock and the price from the player's account to the yard's, and spawns a ship
---of the design beside the station, crewed by the player's employees.
---
---The hull a kind is built from (`hullItemOf`) and what a part costs (`partPrice`) are one function
---each, so either can change on its own.
---@class PlayerShipyard
local PlayerShipyard = {}

-- The kinds a shipyard sells the player.
PlayerShipyard.Kinds = { "Hauler", "Miner", "Fighter" }

-- What a part costs at size sm, by its type (a module type, `weapon` or `mining-laser`), while parts
-- have no market of their own: stand-ins, to tune. A larger part costs `SIZE_FACTOR` times as much.
local PART_PRICES = {
    reactor = 1200, engine = 900, ["maneuvering-thrusters"] = 500, capacitor = 600, ["sensor-array"] = 700,
    ["cargo-pod"] = 300, ["shield-generator"] = 1500, ["armor-plating"] = 800, computer = 900,
    ["comms-relay"] = 500, ["drone-bay"] = 3000, ["repair-module"] = 1500, ["heat-sink"] = 600, cloak = 4000,
    weapon = 800, ["mining-laser"] = 1500,
}
local SIZE_FACTOR = { sm = 1, m = 2, l = 5, xl = 12 }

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

---What a part costs: a stand-in price by its type and size (`PART_PRICES`).
---@param partType string A module type, `weapon` or `mining-laser`
---@param size string|nil
---@return integer
function PlayerShipyard.partPrice(partType, size)
    return math.floor((PART_PRICES[partType] or 800) * (SIZE_FACTOR[tostring(size):lower()] or 1))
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

---@class ShipDesignView
---@field seed integer
---@field index integer Which of the kind's designs it is
---@field of integer How many designs the kind has
---@field mesh Mesh|nil Its hull, once made
---@field slots SlotsComponent|nil Its slots and their modules, once its hull is made

-- Each design's hull and slots, once worked out, by "<kind>:<seed>".
local designs = {}

---@param kind string
---@return integer The player's ships of `kind`
local function owned(kind)
    local count = 0
    for _, row in ipairs(require("Modules.Player.Managers.PlayerFleet"):ships()) do
        if row.kind == kind then count = count + 1 end
    end
    return count
end

---The design the player's next ship of `kind` is built on: they take the kind's designs in turn
---(`SpawnerSystem:designsOf`). Its hull is made over frames (`prepareDesigns`); until then the view has
---only its seed, unless `now` makes the hull at once.
---@param kind string
---@param now boolean|nil
---@return ShipDesignView|nil
function PlayerShipyard.designOf(kind, now)
    local s, def, player = spawner(), ShipKinds[kind], PlayerManager:getPlayer()
    if not def or not player then return nil end
    local seeds, held = s:designsOf(player, def)
    local index = owned(kind) % #seeds + 1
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
    }
    return designs[key]
end

---@class ShipOfferPart
---@field name string
---@field type string `hull`, a module type, `weapon` or `mining-laser`
---@field size string|nil
---@field revision number|nil
---@field note string|nil
---@field price integer

---A design's parts: an armed kind's guns (one a mount; each ship's guns are picked as it is built),
---the mining laser of a kind that mines, then the modules in its slots.
---@param def ShipKindDefinition
---@param slots SlotsComponent
---@return ShipOfferPart[]
local function partsOf(def, slots)
    local parts, modules = {}, {}
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module then
            modules[#modules + 1] = { name = module.archetype, type = module.type, size = module.size,
                revision = module.revision, price = PlayerShipyard.partPrice(module.type, module.size) }
        elseif slot.kind == "mount" and def.armed then
            parts[#parts + 1] = { name = "Gun", type = "weapon", size = slot.size, note = "picked per ship",
                price = PlayerShipyard.partPrice("weapon", slot.size) }
        end
    end
    if def.miningLaser then
        local laser = Config.game.mining.lasers[1]
        parts[#parts + 1] = {
            name = laser.name, type = "mining-laser", price = PlayerShipyard.partPrice("mining-laser"),
        }
    end
    for _, part in ipairs(modules) do parts[#parts + 1] = part end
    return parts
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

---The ship of `kind` a station offers the player; nil where none is sold. Its parts and its price come
---with its design's hull (`designOf`, at once with `now`).
---@param station Entity
---@param kind string
---@param now boolean|nil
---@return ShipOffer|nil
function PlayerShipyard.offerOf(station, kind, now)
    local hullPrice, stock = PlayerShipyard.hullAt(station, kind)
    if not hullPrice then return nil end
    local item = PlayerShipyard.hullItemOf(kind)
    local offer = {
        kind = kind, stock = stock, inStock = not stock or stock > 0,
        hull = { name = (item.name:match("^ShipHull,(.+)$") or item.name) .. " hull", type = "hull",
            price = math.floor(hullPrice) },
        design = PlayerShipyard.designOf(kind, now),
    }
    local slots = offer.design and offer.design.slots
    if not slots then return offer end
    offer.parts, offer.modules = partsOf(ShipKinds[kind], slots), 0
    for _, part in ipairs(offer.parts) do offer.modules = offer.modules + part.price end
    offer.price = offer.hull.price + offer.modules
    return offer
end

---The ships a station sells the player: none at a station that sells none.
---@param station Entity|nil
---@return ShipOffer[]
function PlayerShipyard:offers(station)
    if not station or not Registry:hasEntity(station) then return {} end
    local offers = {}
    for _, kind in ipairs(PlayerShipyard.Kinds) do
        local offer = PlayerShipyard.offerOf(station, kind)
        if not offer then return {} end
        offers[#offers + 1] = offer
    end
    return offers
end

---Why the player can't buy `offer` now: "design" while its design's hull is made, "stock" with no hull
---on hand, "credits" when they can't pay; nil when they can.
---@param offer ShipOffer
---@return string|nil
function PlayerShipyard.blocker(offer)
    local player = PlayerManager:getPlayer()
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

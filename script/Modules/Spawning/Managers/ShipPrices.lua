local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local StartPrices = require("Shared.Economy.StartPrices")
local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
local Economy = require("Modules.Economy.Components")
local FittingData = require("Modules.Fitting.FittingData")
local Loadouts = require("Modules.Fitting.Loadouts")
local ShipModule = require("Modules.Fitting.ShipModule")

-- Design: doc/script/player.md

---What a ship costs at a shipyard: its hull plus its parts, the same for the player at the Shipyard
---screen (`PlayerShipyard`) and for a project that orders one (`SpawnerSystem:offerShipyard`). A design's
---parts are the guns on its mounts and the modules in its slots, and every ship of a design is built with
---the same. What a part costs (`partPrice`) works as other goods' prices do: a base price by its type
---and size, for a module times its design's own factor (`modulePrice`), moved by the market where it is
---bought. A part follows one good of the economy, the item it is or the worked good it is mostly made of,
---and its price moves as that good's asking price there does, with the same market modifiers
---(`marketFactor`).
---@class ShipPrices
local ShipPrices = {}

-- A part's base price at size sm, by its type (a module type or `weapon`), where the good it follows
-- sits at its start price: to tune. A larger part costs `SIZE_FACTOR` times as much.
local BASE_PRICES = {
    reactor = 1200, engine = 900, ["maneuvering-thrusters"] = 500, capacitor = 600, ["sensor-array"] = 700,
    ["cargo-pod"] = 300, ["shield-generator"] = 1500, ["armor-plating"] = 800, computer = 900,
    ["comms-relay"] = 500, ["drone-bay"] = 3000, ["repair-module"] = 1500, ["heat-sink"] = 600, cloak = 4000,
    weapon = 800, ["mining-laser"] = 1500,
}
local SIZE_FACTOR = { sm = 1, m = 2, l = 5, xl = 12 }
-- Keeps a design's price a whole number where its factor makes one: 3000 * 1.15 comes out just under 3450.
local ROUNDING = 1e-6

-- The good a part's price follows, by its type: the item it is where the economy makes one (a computer,
-- a sensor, a thruster), else the hub intermediate it is mostly made of (`ItemDefs`): circuitry for
-- the parts that carry power and signals, structural alloy for the rest.
local PART_GOODS = {
    computer = { "Equipment", "ShipComputer" }, ["sensor-array"] = { "Equipment", "ShipSensor" },
    engine = { "Equipment", "ShipEngine,Thruster" }, ["maneuvering-thrusters"] = { "Equipment", "ShipEngine,Thruster" },
    capacitor = { "Intermediates", "Circuitry" }, ["shield-generator"] = { "Intermediates", "Circuitry" },
    ["comms-relay"] = { "Intermediates", "Circuitry" }, cloak = { "Intermediates", "Circuitry" },
    ["repair-module"] = { "Intermediates", "Circuitry" }, weapon = { "Intermediates", "Circuitry" },
    ["mining-laser"] = { "Intermediates", "Circuitry" },
}
local STRUCTURE = { "Intermediates", "StructuralAlloy" }

---@return table Spawner (`SpawnerSystem`)
local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---@class ShipOfferPart
---@field name string
---@field type string `hull`, a module type or `weapon`
---@field size string|nil
---@field revision number|nil
---@field price integer New
---@field condition number|nil The health a module has left, as a share; nil for a hull or a gun

---The good a part's price follows (`PART_GOODS`).
---@param partType string
---@return ItemDefinition
function ShipPrices.goodOf(partType)
    local path = PART_GOODS[partType] or STRUCTURE
    return Items[path[1]][path[2]]
end

---How the market at `market` moves the price of what follows `good`: the good's asking price there
---(`MarketplaceSystem:getSuggestedAskPrice`, its market price moved by its demand and supply) over its
---start price, `most` at most. 1 where there is no market.
---@param market Entity|nil
---@param good ItemDefinition
---@param most number|nil
---@return number
function ShipPrices.marketFactor(market, good, most)
    if not (market and Registry:hasEntity(market) and market:get(Economy.Marketplace)) then return 1 end
    local Marketplace = require("Modules.Economy.Systems").Marketplace
    return math.min(Marketplace:getSuggestedAskPrice(market, good.id) / StartPrices:of(good.id), most or math.huge)
end

---What a part costs before its own factor and rounding (`partPrice`).
---@return number
local function priceOf(partType, size, market, factors, most)
    local good = ShipPrices.goodOf(partType)
    local factor = factors and factors[good.id] or ShipPrices.marketFactor(market, good, most)
    if factors then factors[good.id] = factor end
    return (BASE_PRICES[partType] or 800) * (SIZE_FACTOR[tostring(size):lower()] or 1) * factor
end

---What a part costs at `market` (a station; nil where there is none): its base price by its type and
---size (`BASE_PRICES`), moved as the market there moves the good it follows (`marketFactor`).
---`factors`, when given, keeps each good's factor for the next part, so a ship's parts read each good's
---market once.
---@param partType string A module type or `weapon`
---@param size string|nil
---@param market Entity|nil
---@param factors table<integer, number>|nil
---@param most number|nil The most the market moves it (`marketFactor`)
---@return integer
function ShipPrices.partPrice(partType, size, market, factors, most)
    return math.floor(priceOf(partType, size, market, factors, most))
end

---What a module costs at `market`: a mining laser what its model does (`Config.game.mining.lasers`), where
---that has a price; any other what a part of its type and size does (`partPrice`) times its own factor
---(`ModuleDesign.priceFactor`), which a module has from its design.
---@param module ShipModule|ModuleDesign
---@param market Entity|nil
---@param factors table<integer, number>|nil
---@param most number|nil The most the market moves it (`marketFactor`)
---@return integer
function ShipPrices.modulePrice(module, market, factors, most)
    local laser = module.type == "mining-laser" and Economy.MiningLaser.modelOf(module.stats.model)
    if laser and laser.price > 0 then return laser.price end
    local price = priceOf(module.type, module.size, market, factors, most)
    return math.floor(price * (module.priceFactor or 1) + ROUNDING)
end

---The names of the guns a design's mounts get, by mount role, as its kind's armament recipe fits them
---(`ArmedShipBuilder:weaponNamesOf`): none for an unarmed kind, or when the recipe fails.
---@param def ShipKindDefinition
---@param seed integer
---@param config table The hull config its ships are built with (`SpawnerSystem.hullConfigOf`, scaled)
---@return table<string, string>
function ShipPrices.gunsOf(def, seed, config)
    local recipe = def.armed and ArmamentRecipes[def.armament or "Fighter"]
    if not recipe then return {} end
    local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
    local ok, names = pcall(function() return ArmedShipBuilder:weaponNamesOf(recipe(seed, config)) end)
    return ok and names or {}
end

---A design's parts, priced at `market`: the gun on each mount that gets one (by the mount's role,
---`partPrice`), then the modules in its slots (`modulePrice`), each at what a new one costs.
---@param slots SlotsComponent
---@param guns table<string, string> Gun names by mount role (`gunsOf`)
---@param market Entity|nil
---@param most number|nil The most the market moves a part's price (`marketFactor`)
---@return ShipOfferPart[]
function ShipPrices.partsOf(slots, guns, market, most)
    local parts, modules, factors = {}, {}, {}
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local gun = slot.kind == "mount" and slot.role and guns[slot.role]
        if module then
            modules[#modules + 1] = { name = module.archetype, type = module.type, size = module.size,
                revision = module.revision, condition = ShipModule.condition(module),
                price = ShipPrices.modulePrice(module, market, factors, most) }
        elseif gun then
            parts[#parts + 1] = { name = gun, type = "weapon", size = slot.size,
                price = ShipPrices.partPrice("weapon", slot.size, market, factors, most) }
        end
    end
    for _, part in ipairs(modules) do parts[#parts + 1] = part end
    return parts
end

---What parts cost together.
---@param parts ShipOfferPart[]
---@return integer
function ShipPrices.total(parts)
    local sum = 0
    for _, part in ipairs(parts) do sum = sum + part.price end
    return sum
end

---The design a ship of `kind` is built on for `owner` (one of its designs, `SpawnerSystem:designSeed`,
---their hulls made ahead as a ship's build makes them), and what its parts cost at `market`. Makes the
---design's hull when it isn't made yet, as building the ship would.
---@param owner Entity|nil
---@param kind ShipKindDefinition
---@param market Entity|nil
---@return integer seed
---@return integer price Its parts'
function ShipPrices.designFor(owner, kind, market)
    local s = spawner()
    local config = s.hullConfigOf(kind, { owner = owner })
    local seed = s:designSeed(owner, kind)
    config.scale = s.scaleOf(config, seed)
    if owner then s:prepareDesigns(owner, kind, config) end
    local shipType, hullConfig = s.designShape(kind, seed, config)
    local slots = require("Modules.Constructs.Managers.Generators.ShipGenerator"):slotsOf(seed, shipType, hullConfig)
    local guns = ShipPrices.gunsOf(kind, seed, config)
    return seed, ShipPrices.total(ShipPrices.partsOf(slots, guns, market))
end

---A rough price for a kind's parts at `market`, with no hull made: its default loadout's internal
---modules, a reactor, maneuvering thrusters and an engine at the smallest size, and two guns for an armed
---kind. For budgets (a project's estimate); the ship's own design prices it when bought.
---@param kind ShipKindDefinition
---@param market Entity|nil
---@return integer
function ShipPrices.estimate(kind, market)
    local factors = {}
    local function price(partType, size) return ShipPrices.partPrice(partType, size, market, factors) end
    local sum = price("reactor") + price("maneuvering-thrusters") + price("engine")
    local designs = FittingData.get().designs
    for _, id in ipairs((Loadouts.get()[kind.name] or {}).internal or {}) do
        local design = designs[id]
        if design then sum = sum + ShipPrices.modulePrice(design, market, factors) end
    end
    if kind.armed then sum = sum + 2 * price("weapon", "m") end
    return sum
end

return ShipPrices

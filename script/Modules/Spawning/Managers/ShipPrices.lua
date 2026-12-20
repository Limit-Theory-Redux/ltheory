local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
local FittingData = require("Modules.Fitting.FittingData")
local Loadouts = require("Modules.Fitting.Loadouts")

-- Design: doc/script/player.md

---What a ship costs at a shipyard: its hull plus its parts, the same for the player at the Shipyard
---screen (`PlayerShipyard`) and for a project that orders one (`SpawnerSystem:offerShipyard`). A design's
---parts are the guns on its mounts, a miner's mining laser and the modules in its slots, and every ship
---of a design is built with the same. What a part costs (`partPrice`) is a stand-in by its type and size
---until parts have a market of their own: one function, so it can change on its own.
---@class ShipPrices
local ShipPrices = {}

-- What a part costs at size sm, by its type (a module type, `weapon` or `mining-laser`): stand-ins, to
-- tune. A larger part costs `SIZE_FACTOR` times as much.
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

---@class ShipOfferPart
---@field name string
---@field type string `hull`, a module type, `weapon` or `mining-laser`
---@field size string|nil
---@field revision number|nil
---@field price integer

---What a part costs: a stand-in price by its type and size (`PART_PRICES`).
---@param partType string A module type, `weapon` or `mining-laser`
---@param size string|nil
---@return integer
function ShipPrices.partPrice(partType, size)
    return math.floor((PART_PRICES[partType] or 800) * (SIZE_FACTOR[tostring(size):lower()] or 1))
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

---A design's parts: the gun on each mount that gets one (by the mount's role), the mining laser of a
---kind that mines, then the modules in its slots.
---@param def ShipKindDefinition
---@param slots SlotsComponent
---@param guns table<string, string> Gun names by mount role (`gunsOf`)
---@return ShipOfferPart[]
function ShipPrices.partsOf(def, slots, guns)
    local parts, modules = {}, {}
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local gun = slot.kind == "mount" and slot.role and guns[slot.role]
        if module then
            modules[#modules + 1] = { name = module.archetype, type = module.type, size = module.size,
                revision = module.revision, price = ShipPrices.partPrice(module.type, module.size) }
        elseif gun then
            parts[#parts + 1] = { name = gun, type = "weapon", size = slot.size,
                price = ShipPrices.partPrice("weapon", slot.size) }
        end
    end
    if def.miningLaser then
        local laser = Config.game.mining.lasers[1]
        parts[#parts + 1] = { name = laser.name, type = "mining-laser", price = ShipPrices.partPrice("mining-laser") }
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
---their hulls made ahead as a ship's build makes them), and what its parts cost. Makes the design's hull
---when it isn't made yet, as building the ship would.
---@param owner Entity|nil
---@param kind ShipKindDefinition
---@return integer seed
---@return integer price Its parts'
function ShipPrices.designFor(owner, kind)
    local s = spawner()
    local config = s.hullConfigOf(kind, { owner = owner })
    local seed = s:designSeed(owner, kind)
    config.scale = s.scaleOf(config, seed)
    if owner then s:prepareDesigns(owner, kind, config) end
    local shipType, hullConfig = s.designShape(kind, seed, config)
    local slots = require("Modules.Constructs.Managers.Generators.ShipGenerator"):slotsOf(seed, shipType, hullConfig)
    return seed, ShipPrices.total(ShipPrices.partsOf(kind, slots, ShipPrices.gunsOf(kind, seed, config)))
end

---A rough price for a kind's parts, with no hull made: its default loadout's internal modules, a
---reactor, maneuvering thrusters and an engine at the smallest size, two guns for an armed kind and a
---miner's mining laser. For budgets (a project's estimate); the ship's own design prices it when bought.
---@param kind ShipKindDefinition
---@return integer
function ShipPrices.estimate(kind)
    local price = ShipPrices.partPrice("reactor") + ShipPrices.partPrice("maneuvering-thrusters")
        + ShipPrices.partPrice("engine")
    local designs = FittingData.get().designs
    for _, id in ipairs((Loadouts.get()[kind.name] or {}).internal or {}) do
        local design = designs[id]
        if design then price = price + ShipPrices.partPrice(design.type, design.size) end
    end
    if kind.armed then price = price + 2 * ShipPrices.partPrice("weapon", "m") end
    if kind.miningLaser then price = price + ShipPrices.partPrice("mining-laser") end
    return price
end

return ShipPrices

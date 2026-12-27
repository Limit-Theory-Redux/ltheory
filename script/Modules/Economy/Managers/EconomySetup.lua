local Economy = require("Modules.Economy.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")

---Gives entities their part in the economy: a station its production modules, market making, credits
---and stock; an asteroid a regrowing yield; a ship an agent's equipment and credits.
---@class EconomySetup
local EconomySetup = {}

---@param station Entity A station entity (it has an inventory and a market)
---@param definition StationEconomyDefinition From `Shared/Definitions/StationEconomyDefs.lua`
---@param name string|nil The station's name, kept in its `NameComponent`
---@param alternates table<string, string>|nil Recipes its modules run in place of the template's, by
---recipe key (its owner's, from the industry rules: `EconomyPlanner`)
---@param size integer|nil How many times its template's size it starts at (the industry rules'
---`moduleSize`): its modules' sizes (`ProductionModules.sizeAt`), its credits and its stock; 1 without one
function EconomySetup.equipStation(station, definition, name, alternates, size)
    size = math.max(1, size or 1)
    if name then station:get(NameComponent):setName(name) end
    station:add(Economy.PlayerBankAccount(definition.credits * size))
    local modules = ProductionModules.withAlternates(definition.modules, alternates)
    station:add(Economy.Production(ProductionModules.sized(modules, size), definition.stockCapCycles))
    -- A fence keeps a black market's orders instead of a producer's (`FenceSystem`).
    if definition.fence then station:add(Economy.Fence()) else station:add(Economy.MarketMaker()) end
    local inventory = station:get(Economy.Inventory)
    for _, stack in ipairs(definition.stock) do
        InventoryManager:add(inventory, stack.item.id, stack.count * size)
    end
end

---The credits a station of its size starts with: its template's, times the size its modules run at.
---@param station Entity A station with its modules
---@param definition StationEconomyDefinition
---@return number
function EconomySetup.startCredits(station, definition)
    local size = 1
    local production = station:get(Economy.Production)
    local lines = production and production:getLines() or {}
    for i, m in ipairs(definition.modules) do
        if lines[i] then size = math.max(size, math.floor(lines[i].size / m.size)) end
    end
    return definition.credits * size
end

---Makes a finished site a working station of its kind: its template's modules at `size`, and market making. It
---opens with the account and the stock it has.
---@param station Entity
---@param definition StationEconomyDefinition
---@param name string
---@param alternates table<string, string>|nil As `equipStation`'s
---@param size integer|nil As `equipStation`'s
function EconomySetup.equipBuilt(station, definition, name, alternates, size)
    station:get(NameComponent):setName(name)
    if station:get(Economy.Production) then station:remove(Economy.Production) end
    local modules = ProductionModules.withAlternates(definition.modules, alternates)
    station:add(Economy.Production(ProductionModules.sized(modules, size), definition.stockCapCycles))
    if definition.fence then station:add(Economy.Fence()) else station:add(Economy.MarketMaker()) end
end

-- How many ore spots an asteroid's deposit shows.
local ORE_SPOTS = 5

---A unit direction, uniformly over the sphere.
---@param rng RNG
---@return Vec3f
local function randomDirection(rng)
    while true do
        local x, y, z = rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1)
        local length = math.sqrt(x * x + y * y + z * z)
        if length > 0.1 and length <= 1 then return Vec3f(x / length, y / length, z / length) end
    end
end

---@param asteroid Entity
---@param item ItemDefinition
---@param quantity integer What it holds, and the most it grows back to
---@param regrowPerSecond number|nil
---@param seed integer|nil Places the ore spots; the entity id when nil
function EconomySetup.equipAsteroid(asteroid, item, quantity, regrowPerSecond, seed, spots)
    for _, componentType in ipairs({ Economy.Item, Economy.Quantity, Economy.Yield }) do
        if asteroid:get(componentType) then asteroid:remove(componentType) end
    end
    asteroid:add(Economy.Item(item.id))
    asteroid:add(Economy.Quantity(quantity))
    if not spots or #spots == 0 then
        local rng = RNG.Create(seed or asteroid.id)
        spots = {}
        for i = 1, ORE_SPOTS do spots[i] = randomDirection(rng) end
    end
    asteroid:add(Economy.Yield(quantity, regrowPerSecond, spots))
end

---@class EconomyAgentSpec
---@field kind string|nil The ship's kind, for display (a key of `ShipKindDefs`)
---@field capacity number The hold's mass capacity
---@field miningLaser boolean|nil Whether the ship carries a mining laser
---@field lasers integer|nil How many it fires at once (1 by default)
---@field refineLines integer|nil Lines of an on-board refinery; none when nil
---@field credits number|nil Of the ship's own account, when it has no owner and no crew owns it
---@field owner Entity|nil An entity with a `PlayerBankAccount` that pays for the ship (a faction's
---leader, or an independent captain who owns it)
---@field name string|nil

---Makes a ship (one that takes navigation orders) an economic agent, with the equipment the jobs it
---can choose depend on: its hold and, maybe, a mining laser (its weapons, if any, are its own). The
---ship must be manned (`PeopleManager:man`): its commander gets the agent and decides for it.
---@param ship Entity
---@param spec EconomyAgentSpec
function EconomySetup.equipAgent(ship, spec)
    if spec.name then ship:get(NameComponent):setName(spec.name) end
    local inventory = ship:get(Economy.Inventory) or ship:add(Economy.Inventory())
    inventory:setCapacity(spec.capacity)
    inventory:setAccepts(spec.accepts)
    if spec.miningLaser and not ship:get(Economy.MiningLaser) then ship:add(Economy.MiningLaser(nil, spec.lasers)) end
    if spec.refineLines and not ship:get(Economy.OnboardRefinery) then
        ship:add(Economy.OnboardRefinery(spec.refineLines))
    end
    if spec.owner then
        if not ship:get(Economy.Ownership) then ship:add(Economy.Ownership(spec.owner.id)) end
    else
        ship:add(Economy.PlayerBankAccount(spec.credits or 0))
    end
    local commander = PeopleManager:commanderOf(ship)
    assert(commander, "EconomySetup.equipAgent: the ship has no commander; man it first")
    commander:add(Economy.EconomyAgent(spec.kind))
end

return EconomySetup

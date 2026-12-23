local Items = require("Shared.Registries.Items")
local Hulls = require("Shared.Registries.Hulls")
local Economy = require("Modules.Economy.Components")
local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
local StolenGoods = require("Modules.Economy.Managers.StolenGoods")

--- A station's own side of the economy: what it holds, what it thinks things
--- are worth and what it is short of. What comes in from other systems and
--- goes out to them travels on haulers (Managers/Freight).
---
--- Nothing here is a price the player pays. Prices are the order book's
--- (`Modules/Economy/Systems/MarketSystem.lua`); this is the station's
--- *valuation*, which is what it posts its own orders at. Each item it deals
--- in has a target stock, and `basePrice` is the item's base value scaled by
--- how far its shelves are from that target, so a refinery drowning in iron
--- values it at less than one that has run out. Production, the ore the
--- miners bring and every trade on the book move the stock, so the
--- valuations follow what the system is actually doing.
---@class (exact) StationTradeSystem
---@field buyCeiling fun(itemId: integer): number
---@field frontierPriceFactor fun(hostility: integer|nil, isHideout: boolean|nil, def: ItemDefinition|nil): number
---@field importScale fun(hostility: integer|nil): number
---@field regionalPriceFactor fun(rulesetName: string|nil, def: ItemDefinition|nil): number
local StationTradeSystem = {}

--- The rebuild orders (Managers/Attrition), if the game has loaded them:
--- parts a station wants on top of its usual target.
---@return Attrition|nil
local function attrition()
    return package.loaded["Modules.Economy.Managers.Attrition"]
end

--- The end use of goods (Managers/Demand), if the game has loaded it.
---@return Demand|nil
local function demand()
    return package.loaded["Modules.Economy.Managers.Demand"]
end

--- Extra units of an item a station wants: for its rebuild orders, and
--- for what its people, its visiting ships and its builders use (Demand).
---@param station StationEntity
---@param itemId integer
---@return number
local function wantedExtra(station, itemId)
    local extra = 0
    local a = attrition()
    if a then
        local units = a:wanted(station, itemId)
        if units > 0 then extra = units * Config.game.attrition.targetBoost end
    end
    local d = demand()
    if d then extra = extra + d:targetExtra(station, itemId) end
    return extra
end

--- What a station trades in: everything it can make, everything those
--- recipes need, the ores of its system, plus a broader market catalog:
---   * Every station trades common refined minerals & Energy Cells so miners
---     and industrialists always have a liquid market.
---   * Primary Trade Hubs (`station.isTradeHub`) stock and post buy/sell orders
---     for all refined materials, consumables, data, T1 equipment, and starter/
---     mid-tier constructs (hulls & drones).
--- Built once per station.
---@param station StationEntity
---@return table<integer, boolean>
local function tradedItems(station)
    ---@type table<integer, boolean>
    local traded = {}
    local productionCmp = station:get(Economy.Production)
    for _, recipe in ipairs(productionCmp and productionCmp:getRecipes() or {}) do
        for _, entry in ipairs(recipe.inputs) do traded[entry.item.id] = true end
        for _, entry in ipairs(recipe.outputs) do traded[entry.item.id] = true end
    end
    local stockCmp = station:get(Economy.Stock)
    for _, row in ipairs(stockCmp and stockCmp:list() or {}) do
        traded[row.item.id] = true
    end
    -- The parts its rebuild orders want
    local a = attrition()
    for itemId in pairs(a and a:wantedItems(station) or {}) do
        traded[itemId] = true
    end
    -- What its people, ships and builders use
    local d = demand()
    for itemId in pairs(d and d:usedItems(station) or {}) do
        traded[itemId] = true
    end

    local isHub = station.isTradeHub == true
    -- Moon minerals: every lawful station deals in moon minerals so lunar
    -- extractors are not forced onto the scrap floor at non-hub docks.
    if not station.isHideout then
        for _, name in ipairs(Config.game.moons.minerals) do
            local def = Items:getByName(name)
            if def then traded[def.id] = true end
        end
    end
    if isHub then
        for _, name in ipairs(Config.game.planets.minerals) do
            local def = Items:getByName(name)
            if def then traded[def.id] = true end
        end
    end
    for _, def in pairs(Items.byName) do
        local price = def.startEquilibriumPrice
        if price and price > 0 then
            local g = def.group
            local name = def.displayName or ""
            -- Prizes and faction gear are won or awarded, not traded
            local isMk2 = name:find("Mk II", 1, true) ~= nil or def.prize == true
            if g == "Refined Materials" or g == "Gases" or g == "Raw Materials" or g == "Components" or def.id == 50 then
                traded[def.id] = true
            elseif isHub then
                if g == "Consumable" or g == "Data" then
                    traded[def.id] = true
                elseif (g == "Module" or g == "Weapon") and not isMk2 then
                    traded[def.id] = true
                elseif g == "Ship Hull" or g == "Constructs" then
                    local hull = Hulls:forItem(def.id)
                    if hull then
                        -- Trade hubs stock Class S hulls and entry Class M hulls (<= 150k cr);
                        -- Class L and C hulls follow shipyard/hullworks availability rules.
                        if hull.class == "S" or (hull.class == "M" and price <= 150000) then
                            traded[def.id] = true
                        end
                    elseif price <= 150000 then
                        traded[def.id] = true
                    end
                end
            elseif (g == "Module" or g == "Weapon") and not isMk2 and price <= 8000 then
                -- Non-hub stations still trade basic fittings & tools
                traded[def.id] = true
            end
        end
    end
    return traded
end

--- Target credit depth for an item definition, honoring moon mineral and category-aware overrides.
---@param def ItemDefinition|nil
---@return number
local function targetValueFor(def)
    local cfg = Config.game.trade
    if def and cfg.moonMineralTargetValue then
        local name = def.displayName or def.name
        for _, m in ipairs(Config.game.moons.minerals) do
            if m == name then return cfg.moonMineralTargetValue end
        end
    end
    local byGroup = cfg.targetValueByGroup
    if byGroup and def and def.group and byGroup[def.group] then
        return byGroup[def.group]
    end
    return cfg.targetValue
end

--- Buy ceiling multiple for an item id, honoring category-aware overrides.
---@param itemId integer
---@return number
function StationTradeSystem.buyCeiling(itemId)
    local cfg = Config.game.trade
    local byGroup = cfg.buyCeilingByGroup
    local def = byGroup and Items:getDefinition(itemId) or nil
    if byGroup and def and def.group and byGroup[def.group] then
        return byGroup[def.group]
    end
    return cfg.buyCeiling
end

--- The station's price table, made on demand and kept on the entity.
---@param station StationEntity
---@return { traded: table<integer, boolean>, target: table<integer, number> }
local function book(station)
    local cmp = station:get(Economy.Stock)
    if not cmp then return { traded = {}, target = {} } end
    if cmp.tradeBook then return cmp.tradeBook end
    local cfg = Config.game.trade
    local traded = tradedItems(station)
    ---@type table<integer, number>
    local target = {}
    for id in pairs(traded) do
        local def = Items:getDefinition(id)
        -- A target by value: a station keeps about as much *worth* of each
        -- thing, so it is not sitting on a thousand ship computers.
        local price = def and def.startEquilibriumPrice or cfg.defaultPrice
        target[id] = math.max(cfg.minTargetUnits, math.floor(targetValueFor(def) / math.max(1, price)))
    end
    cmp.tradeBook = { traded = traded, target = target }
    return cmp.tradeBook
end

--- Forget the price table (after its recipes or its stock change in bulk).
---@param station StationEntity
function StationTradeSystem:invalidate(station)
    local cmp = station:get(Economy.Stock)
    if cmp then
        cmp.tradeBook = nil
    end
end

--- How much of an item this station likes to keep on the shelves: the
--- target its prices are measured against, and what its production lines
--- treat as a full store.
---@param station StationEntity
---@param itemId integer
---@return number
function StationTradeSystem:targetStock(station, itemId)
    local cfg = Config.game.trade
    local target = book(station).target[itemId]
    if target then return target + wantedExtra(station, itemId) end
    local def = Items:getDefinition(itemId)
    local price = def and def.startEquilibriumPrice or cfg.defaultPrice
    return math.max(cfg.minTargetUnits, math.floor(targetValueFor(def) / math.max(1, price)))
end

--- Does this station deal in the item at all?
---@param station StationEntity
---@param itemId integer
---@return boolean
function StationTradeSystem:trades(station, itemId)
    if not station.isHideout and StolenGoods.isIllicit(itemId) then
        return false -- (no lawful station deals in smugglers' goods)
    end
    return book(station).traded[itemId] == true
end

--- Everything the station deals in, in item order, with what it holds and
--- what it reckons each is worth: `{ item, units, value }`.
---@param station StationEntity
---@return { item: ItemDefinition, units: integer, value: number }[]
function StationTradeSystem:listing(station)
    local stockCmp = station:get(Economy.Stock)
    if not stockCmp then return {} end
    ---@type { item: ItemDefinition, units: integer, value: number }[]
    local rows = {}
    for id in pairs(book(station).traded) do
        local def = self:trades(station, id) and Items:getDefinition(id)
        if def then
            rows[#rows + 1] = {
                item = def,
                units = stockCmp:count(id),
                value = self:basePrice(station, id),
            }
        end
    end
    table.sort(rows, function(a, b) return a.item.id < b.item.id end)
    return rows
end

local FINISHED_GROUPS = {
    ["Module"] = true,
    ["Weapon"] = true,
    ["Ship Hull"] = true,
    ["Constructs"] = true,
    ["Consumable"] = true,
    ["Refined Materials"] = true,
    ["Data"] = true,
}

local RAW_GROUPS = {
    ["Ore"] = true,
    ["Raw Materials"] = true,
    ["Gases"] = true,
}

local HIDEOUT_BUY_GROUPS = {
    ["Module"] = true,
    ["Weapon"] = true,
    ["Ship Hull"] = true,
    ["Constructs"] = true,
    ["Consumable"] = true,
}

--- Frontier risk & black-market price multiplier for an item based on system
--- hostility (0..4) and whether the station is a pirate hideout. Shared by
--- live markets (`basePrice`) and offscreen ledgers (`GalaxyEconomy`).
---@param hostility integer|nil
---@param isHideout boolean|nil
---@param def ItemDefinition|nil
---@return number
function StationTradeSystem.frontierPriceFactor(hostility, isHideout, def)
    local hCfg = Config.game.trade and Config.game.trade.hostility
    if not hCfg or not def then return 1.0 end
    local h = hostility ~= nil and hostility or 1
    local g = def.group
    local mult = 1.0
    if FINISHED_GROUPS[g] then
        mult = mult * ((hCfg.finishedMult and hCfg.finishedMult[h]) or 1.0)
    elseif RAW_GROUPS[g] then
        mult = mult * ((hCfg.rawMult and hCfg.rawMult[h]) or 1.0)
    end
    if isHideout then
        if HIDEOUT_BUY_GROUPS[g] then
            mult = mult * (hCfg.hideoutBuyMult or 1.20)
        elseif RAW_GROUPS[g] then
            mult = mult * (hCfg.hideoutRawMult or 0.85)
        end
    end
    return mult
end

--- How much of what they cannot make reaches the stations of a system the
--- player is not in (GalaxyEconomy), by its hostility level (0..4): lawful
--- freighters rarely risk Contested or Lawless space.
---@param hostility integer|nil
---@return number
function StationTradeSystem.importScale(hostility)
    local hCfg = Config.game.trade and Config.game.trade.hostility
    local h = hostility ~= nil and hostility or 1
    return (hCfg and hCfg.importScale and hCfg.importScale[h]) or 1.0
end

--- Regional scarcity & trade-corridor price modifiers keyed by system ruleset.
--- Each region produces local surpluses (cheaper to buy here) and demands
--- imported goods from other biomes (higher payout when hauled here).
---@type table<string, table<string, number>>
local REGIONAL_BY_ITEM = {
    FrostReach = {
        ["Water"] = 0.78, ["Hydrogen"] = 0.80, ["Helium"] = 0.82,
        ["Deuterium Slip-Cell"] = 0.82, ["Helium-3 Singularity Core"] = 0.84,
        ["Steel"] = 1.24, ["Titanium"] = 1.26, ["Hull Scrap"] = 1.22,
    },
    DyingStar = {
        ["Radioactive Isotopes"] = 0.80, ["Helium-3 Singularity Core"] = 0.82,
        ["Quantum Chips"] = 0.85, ["Aegis Flux Cartridge"] = 0.84,
        ["Water"] = 1.32, ["Hydrogen"] = 1.28, ["Deuterium Slip-Cell"] = 1.26,
    },
    ShatteredBelt = {
        ["Iron Ore"] = 0.78, ["Titanium Ore"] = 0.80, ["Steel"] = 0.82,
        ["Titanium"] = 0.84, ["Hull Scrap"] = 0.80,
        ["Aether Survey Probe"] = 1.26, ["Aegis Flux Cartridge"] = 1.25,
        ["Helium-3 Singularity Core"] = 1.28,
    },
    GiantsHarbour = {
        ["Hydrogen"] = 0.78, ["Helium"] = 0.78, ["Deuterium Slip-Cell"] = 0.80,
        ["Aegis Flux Cartridge"] = 0.85,
        ["Iron Ore"] = 1.26, ["Titanium"] = 1.24, ["Aether Survey Probe"] = 1.22,
    },
    Frontier = {
        ["Aether Survey Probe"] = 1.22, ["Deuterium Slip-Cell"] = 1.18,
        ["Hull Scrap"] = 1.15,
    },
}

---@type table<string, table<string, number>>
local REGIONAL_BY_GROUP = {
    FrostReach    = { ["Gases"] = 0.86, ["Ore"] = 1.16, ["Raw Materials"] = 1.16, ["Refined Materials"] = 1.12 },
    DyingStar     = { ["Data"] = 0.90, ["Gases"] = 1.18, ["Consumable"] = 1.12 },
    ShatteredBelt = { ["Ore"] = 0.85, ["Raw Materials"] = 0.85, ["Refined Materials"] = 0.90, ["Consumable"] = 1.16 },
    GiantsHarbour = { ["Gases"] = 0.84, ["Ore"] = 1.18, ["Raw Materials"] = 1.18, ["Module"] = 1.10, ["Weapon"] = 1.10 },
    Frontier      = { ["Module"] = 1.08, ["Weapon"] = 1.08, ["Consumable"] = 1.10 },
}

--- Regional trade-corridor price factor for an item in a system with `rulesetName`.
---@param rulesetName string|nil
---@param def ItemDefinition|nil
---@return number
function StationTradeSystem.regionalPriceFactor(rulesetName, def)
    if not rulesetName or not def then return 1.0 end
    local byItem = REGIONAL_BY_ITEM[rulesetName]
    if byItem and byItem[def.name] then
        return byItem[def.name]
    end
    local byGroup = REGIONAL_BY_GROUP[rulesetName]
    if byGroup and def.group and byGroup[def.group] then
        return byGroup[def.group]
    end
    return 1.0
end

--- What the station reckons an item is worth here: its base value, scaled by
--- frontier risk / hideout black-market pricing, regional biome scarcity,
--- active market events, and how short of its target the shelves are. The
--- station's own orders are posted either side of this; the price anyone
--- actually trades at is the book's. `held` values it as if it held that many
--- (the price a little further down its book: MarketSystem:refreshStation).
---@param station StationEntity
---@param itemId integer
---@param held number|nil
---@return number
function StationTradeSystem:basePrice(station, itemId, held)
    local cfg = Config.game.trade
    local def = Items:getDefinition(itemId)
    local base = def and def.startEquilibriumPrice or cfg.defaultPrice
    base = base * StationTradeSystem.frontierPriceFactor(station.systemHostility, station.isHideout, def)
    local rulesetName = station.systemRuleset
    if not rulesetName and Meridian and Meridian.galaxy and Meridian.currentSystemId then
        local sys = Meridian.galaxy.systems and Meridian.galaxy.systems[Meridian.currentSystemId]
        rulesetName = sys and sys.ruleset and sys.ruleset.name or nil
    end
    base = base * StationTradeSystem.regionalPriceFactor(rulesetName, def)
    -- A market event in this system (a refinery fire, a mining boom)
    base = base * MarketEvents:liveFactor(itemId)
    local b = book(station)
    local target = b.target[itemId]
    if not target or target <= 0 then return base end
    -- A rebuild order wants more of it than the shelves usually hold
    target = target + wantedExtra(station, itemId)
    local stockCmp = station:get(Economy.Stock)
    local units = held or (stockCmp and stockCmp:count(itemId) or 0)
    -- Scarcity: 1 at the target, above it when short, below when flooded.
    -- Bounded both ways so nothing becomes free or priceless.
    local scarcity = (target + cfg.priceSoftness) / (units + cfg.priceSoftness)
    scarcity = math.max(cfg.minScarcity, math.min(cfg.maxScarcity, scarcity))
    return base * scarcity
end

--- Put goods in a station's store without money changing hands (an NPC
--- miner unloading its hold, the initial stock).
---@param station StationEntity
---@param itemId integer
---@param units integer
---@return integer added
function StationTradeSystem:deliver(station, itemId, units)
    local stockCmp = station:get(Economy.Stock)
    if not stockCmp then return 0 end
    local added = stockCmp:add(itemId, units)
    if added > 0 and not self:trades(station, itemId) then
        self:invalidate(station)
    end
    return added
end

--- Give a station its shop: the stock it opens with, around the target for
--- everything it deals in, and a little of the system's ore.
---@param station StationEntity
---@param rng RNG
---@param oreIds integer[]|nil the ores of this system, from its belts
function StationTradeSystem:stock(station, rng, oreIds)
    local stockCmp = station:get(Economy.Stock)
    if not stockCmp then
        stockCmp = station:add(Economy.Stock())
    end
    if not stockCmp then return end
    local cfg = Config.game.trade
    self:invalidate(station)

    -- The ore of the system, so there is something to buy on day one
    for _, id in ipairs(oreIds or {}) do
        local def = Items:getDefinition(id)
        if def then
            local price = def.startEquilibriumPrice or cfg.defaultPrice
            local target = math.max(cfg.minTargetUnits, math.floor(targetValueFor(def) / math.max(1, price)))
            stockCmp:set(id, math.floor(target * rng:getUniformRange(cfg.startStockMin, cfg.startStockMax)))
        end
    end

    -- Whatever its recipes deal in
    self:invalidate(station)
    local b = book(station)
    for id, target in pairs(b.target) do
        if stockCmp:count(id) == 0 then
            stockCmp:set(id, math.floor(target * rng:getUniformRange(cfg.startStockMin, cfg.startStockMax)))
        end
    end
    self:invalidate(station)
end

return StationTradeSystem

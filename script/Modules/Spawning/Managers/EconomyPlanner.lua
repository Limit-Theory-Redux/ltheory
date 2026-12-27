local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local EconomyDefaults = require("Config.Gen.Rulesets.EconomyDefaults")
local IndustryDefaults = require("Config.Gen.Rulesets.IndustryDefaults")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local Items = require("Shared.Registries.Items")

-- Design: doc/script/spawning.md

---Plans a star system's economy from its ruleset's `economy` section (`EconomyDefaults` when it has
---none), its `industry` section (`IndustryDefaults` for each rule it leaves out) and a seed: the
---trading factions with their stations and ships (haulers, miners, fighters), the ore fields, and the
---marauders. The plan is data (`EconomyLayout`); the spawner builds it.
---
---The stations of all factions together always make up a chain that trades, by the industry rules:
---with as many as the `chain` or more, its kinds first (a power plant, a refinery, a foundry and a
---colony by default); with `shipyardAt` or more, or in a system whose ruleset gives it
---`productionTiers` (it then gets the stations for them), then the `tiers` (a shipyard and what it
---builds from); each further station then is the first of the `producers` that makes what the stations
---so far run shortest of, by their recipes' rates, or when nothing runs short one of the `consumers` (a
---colony, most often) that the next ones supply, drawn with the type of the faction it goes to. With
---fewer, `firstSmall` (a power plant) and then `restSmall` (outposts that live on its energy). Each
---station starts at `moduleSize` times its template's size (larger where the galaxy is dense); the rates
---count its modules at that size. The kinds and the sizes are drawn from seeds of their own, and each
---faction draws its alternate recipes (`recipes`) from its own seed, so none of them moves a place, a
---field or a ship. The ore fields hold
---the ores the stations refine (iron, water ice for colonies' hydroponics, and silicate and aluminum ore
---for ore works). Stations are dealt round the factions in turn, and placed round the planets, clear of
---the rings above their equatorial planes.
---@class EconomyPlanner
local EconomyPlanner = {}

-- Items no station makes (the miners bring the ore), so no station is added for them.
local MINED = { [Items.RawMaterials.IronOre.id] = true, [Items.RawMaterials.SilicateOre.id] = true,
    [Items.RawMaterials.AluminumOre.id] = true, [Items.Consumables.WaterIce.id] = true }
-- The ores in the order fields are given them (iron first: every chain refines it; water ice for a
-- colony's hydroponics).
local ORES = { Items.RawMaterials.IronOre, Items.Consumables.WaterIce, Items.RawMaterials.SilicateOre,
    Items.RawMaterials.AluminumOre }
---The ores the planner places fields for: what its stations can count on the miners for.
---@type ItemDefinition[]
EconomyPlanner.ORES = ORES
-- Stations are placed this many planet radii from the planet's centre, give or take, at this height.
local STATION_RADII, STATION_RADII_SPREAD, HEIGHT_RADII = 3.0, 0.6, 1.2

---Adds a station kind's rates to `net`: per item, what its modules make less what they use, per second
---(its `optional` lines left out: they run on what is brought, not on the chain), at `step` times its
---template's size.
---@param net table<integer, number>
---@param kind string
---@param step integer
local function addRates(net, kind, step)
    for _, m in ipairs(StationEconomies[kind].modules) do
        local recipe = m.recipe
        if not recipe.optional then
            local perSecond = ProductionModules.sizeAt(m, step) / recipe.duration
            for _, stack in ipairs(recipe.inputs) do
                net[stack.item.id] = (net[stack.item.id] or 0) - stack.count * perSecond
            end
            for _, stack in ipairs(recipe.outputs) do
                net[stack.item.id] = (net[stack.item.id] or 0) + stack.count * perSecond
            end
        end
    end
end

---The first of `producers` that makes this item (by a line that isn't `optional`).
---@param producers string[]
---@param itemId integer
---@return string|nil
local function producerOf(producers, itemId)
    for _, kind in ipairs(producers) do
        for _, m in ipairs(StationEconomies[kind].modules) do
            for _, stack in ipairs(m.recipe.outputs) do
                if stack.item.id == itemId and not m.recipe.optional then return kind end
            end
        end
    end
end

---@param rng RNG
---@param rule table|nil
---@param context GenerationContext
---@param fallback any
local function evaluate(rng, rule, context, fallback)
    if not rule then return fallback end
    local value = RuleEvaluator.evaluate(rng, rule, context)
    if value == nil then return fallback end
    return value
end

---The next station's kind: the maker of what `net` runs shortest of, else a consumer.
---@param rng RNG
---@param net table<integer, number>
---@param industry table The industry rules
---@param producers string[]
---@param context GenerationContext
---@return string
local function nextKind(rng, net, industry, producers, context)
    local shortest, shortfall = nil, 0
    for itemId, rate in pairs(net) do
        if not MINED[itemId] and rate < shortfall then shortest, shortfall = itemId, rate end
    end
    return shortest and producerOf(producers, shortest) or evaluate(rng, industry.consumers, context, "Colony")
end

-- Offsets a faction's seed for its alternate recipes, so their draws don't follow its names'.
local RECIPES_SEED = 7919
-- Offset the plan's seed for its industry rules (the kinds) and its stations' sizes: drawn apart from the
-- rest of the plan, so that neither moves a station's place, a field or a ship.
local KINDS_SEED, SIZES_SEED, FIELDS_SEED = 15485863, 104723, 32452843

---The system's context with a faction's type in it (`factionType`), for the rules drawn for it.
---@param faction LayoutFaction
---@param context GenerationContext The system's
---@return GenerationContext
local function contextOf(faction, context)
    local own = GenerationContext()
    for k, v in pairs(context:getAll()) do own:set(k, v) end
    own:set("factionType", faction.type)
    return own
end

---A faction's alternate recipes: each rule of the industry's `recipes`, in key order, drawn from the
---faction's own seed with its type in the context. Nil when every rule keeps its recipe.
---@param faction LayoutFaction
---@param rules table<string, table>
---@param own GenerationContext The system's, with the faction's type (`contextOf`)
---@return table<string, string>|nil
local function alternatesOf(faction, rules, own)
    if not rules or next(rules) == nil then return nil end
    local keys = {}
    for key in pairs(rules) do keys[#keys + 1] = key end
    table.sort(keys)
    local rng = RNG.Create((faction.seed + RECIPES_SEED) % 2147483647)
    local out = nil
    for _, key in ipairs(keys) do
        local alt = evaluate(rng, rules[key], own, key)
        if alt ~= key then
            out = out or {}
            out[key] = alt
        end
    end
    return out
end

---@param economy table|nil The ruleset's `economy` section
---@param seed integer
---@param planetCount integer
---@param context GenerationContext|nil The generation context, for conditional rules
---@param industry table|nil The ruleset's `industry` section; `IndustryDefaults` for each rule it leaves out
---@return EconomyLayout|nil layout Nil for a system without planets or with no factions
function EconomyPlanner.plan(economy, seed, planetCount, context, industry)
    if planetCount < 1 then return nil end
    local rules = economy or EconomyDefaults
    local rng = RNG.Create(seed)
    context = context or GenerationContext()
    local ind = setmetatable({}, { __index = function(_, k)
        local v = industry and industry[k]
        if v == nil then v = IndustryDefaults[k] end
        return v
    end })
    -- The industry rules draw from a seed of their own.
    local kindRng = RNG.Create((seed + KINDS_SEED) % 2147483647)
    local chain = evaluate(kindRng, ind.chain, context, {})
    local tierKinds = evaluate(kindRng, ind.tiers, context, {})
    local shipyardAt = evaluate(kindRng, ind.shipyardAt, context, math.huge)
    local producers = evaluate(kindRng, ind.producers, context, {})

    local layout = { factions = {}, oreFields = {} }
    local factionCount = evaluate(rng, rules.factions, context, 0)
    if factionCount < 1 then return nil end

    local stationCount = 0
    for i = 1, factionCount do
        local faction = {
            type = evaluate(rng, rules.factionType, context, Enums.FactionType.Corporation),
            seed = rng:get31(),
            stations = {},
            haulers = evaluate(rng, rules.haulersPerFaction, context, 2),
            miners = evaluate(rng, rules.minersPerFaction, context, 1),
            fighters = evaluate(rng, rules.fightersPerFaction, context, 0),
            stationCount = evaluate(rng, rules.stationsPerFaction, context, 2),
        }
        stationCount = stationCount + faction.stationCount
        layout.factions[i] = faction
    end

    -- A system that builds ships has the stations for the whole chain: the factions get more, in turn.
    -- (Drawn after the factions, so the rest of the plan stays as it was for a seed.)
    local tiers = evaluate(rng, rules.productionTiers, context, false)
    if tiers then
        local i = 0
        while stationCount < #chain + #tierKinds do
            i = i % factionCount + 1
            layout.factions[i].stationCount = layout.factions[i].stationCount + 1
            stationCount = stationCount + 1
        end
    end

    -- Who owns each station: they are dealt round the factions in turn. Each faction's rules see its type.
    local owners = {}
    do
        local index, dealt = 0, {}
        for slot = 1, stationCount do
            repeat index = index % factionCount + 1 until (dealt[index] or 0) < layout.factions[index].stationCount
            dealt[index] = (dealt[index] or 0) + 1
            owners[slot] = index
        end
    end
    local contexts = {}
    for i, faction in ipairs(layout.factions) do contexts[i] = contextOf(faction, context) end

    -- How many times its template's size each station starts at, from a seed of their own.
    local sizes = {}
    local sizeRng = RNG.Create((seed + SIZES_SEED) % 2147483647)
    for slot = 1, stationCount do
        local size = evaluate(sizeRng, ind.moduleSize, contexts[owners[slot]], 1)
        sizes[slot] = math.max(1, math.floor(tonumber(size) or 1))
    end

    -- The kinds, so that together they trade; a further station that nothing runs short for is one of
    -- the consumers its owner's type favours.
    local kinds = {}
    if stationCount >= #chain then
        local net = {}
        for _, kind in ipairs(chain) do
            kinds[#kinds + 1] = kind
            addRates(net, kind, sizes[#kinds])
        end
        if tiers or stationCount >= shipyardAt then
            for _, kind in ipairs(tierKinds) do
                kinds[#kinds + 1] = kind
                addRates(net, kind, sizes[#kinds])
            end
        end
        while #kinds < stationCount do
            local slot = #kinds + 1
            local kind = nextKind(kindRng, net, ind, producers, contexts[owners[slot]])
            kinds[slot] = kind
            addRates(net, kind, sizes[slot])
        end
    else
        kinds[1] = evaluate(kindRng, ind.firstSmall, context, "PowerPlant")
        local rest = evaluate(kindRng, ind.restSmall, context, "Outpost")
        while #kinds < stationCount do kinds[#kinds + 1] = rest end
    end

    -- Given to their owners, placed round the planets.
    for slot = 1, stationCount do
        local faction = layout.factions[owners[slot]]
        faction.stations[#faction.stations + 1] = {
            kind = kinds[slot],
            planet = (slot - 1) % planetCount + 1,
            angleDeg = (slot - 1) * 137.5 + rng:getUniformRange(-15, 15),
            radii = STATION_RADII + rng:getUniformRange(-STATION_RADII_SPREAD, STATION_RADII_SPREAD),
            heightRadii = HEIGHT_RADII,
            size = sizes[slot] > 1 and sizes[slot] or nil,
        }
    end
    for _, faction in ipairs(layout.factions) do faction.stationCount = nil end

    -- The ores the stations refine, and at least a field for each.
    local used = {}
    for _, kind in ipairs(kinds) do
        for _, m in ipairs(StationEconomies[kind].modules) do
            if not m.recipe.optional then
                for _, stack in ipairs(m.recipe.inputs) do used[stack.item.id] = true end
            end
        end
    end
    local ores = {}
    for _, ore in ipairs(ORES) do
        if used[ore.id] then ores[#ores + 1] = ore end
    end
    if #ores == 0 then ores[1] = ORES[1] end
    -- A field's rocks come from a seed of its own, so that they are the same ones on every visit.
    local fieldRng = RNG.Create((seed + FIELDS_SEED) % 2147483647)
    for i = 1, math.max(evaluate(rng, rules.oreFields, context, 1), #ores) do
        layout.oreFields[i] = {
            seed = fieldRng:get31(),
            item = ores[(i - 1) % #ores + 1],
            planet = (i - 1) % planetCount + 1,
            angleDeg = rng:getUniformRange(0, 360),
            radii = STATION_RADII + 0.8,
            heightRadii = HEIGHT_RADII,
            count = 6 + rng:getInt(0, 4),
        }
    end

    if evaluate(rng, rules.marauders, context, false) then
        layout.marauders = {
            pirates = evaluate(rng, rules.pirates, context, 2),
            place = { planet = rng:getInt(1, planetCount), angleDeg = rng:getUniformRange(0, 360), radii = 6, heightRadii = 2 },
        }
    end

    -- Independents, drawn last so the rest of the plan stays as it was for a seed.
    layout.independents = {}
    for i = 1, evaluate(rng, rules.independents, context, 0) do
        layout.independents[i] = { kind = evaluate(rng, rules.independentKind, context, "Hauler"), seed = rng:get31() }
    end

    -- Big haulers by each faction's stations, drawn from its own seed so the rest stays as it was.
    for _, faction in ipairs(layout.factions) do
        local own = RNG.Create(faction.seed + 104729)
        local per = evaluate(own, rules.stationsPerBigHauler, context, 0)
        local count = per > 0 and math.floor(#faction.stations / per) or 0
        for _ = 1, count do
            local kind = evaluate(own, rules.bigHaulerKind, context, "Freighter")
            faction.bigShips = faction.bigShips or {}
            faction.bigShips[kind] = (faction.bigShips[kind] or 0) + 1
        end
    end

    -- Each faction's alternate recipes, from its own seed (the plan's draws are done).
    for i, faction in ipairs(layout.factions) do
        faction.recipes = alternatesOf(faction, ind.recipes, contexts[i])
    end
    return layout
end

return EconomyPlanner

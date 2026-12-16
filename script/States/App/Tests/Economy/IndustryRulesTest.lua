-- Checks the industry rules (`IndustryDefaults`, a ruleset's `industry` section) that `EconomyPlanner`
-- plans a system's stations by:
-- - with the default rules, the planner gives every seed of a sample the same layout as the planner did
--   before the rules (its kinds, places, ships, ore fields, marauders and independents), for several
--   economies (the defaults, one that always builds ships, small systems, large ones) and planet counts;
-- - a ruleset's rules replace the defaults one by one: the chain, the tiers, the consumers, a small
--   system's kinds; a rule it leaves out keeps the default;
-- - a rule's condition on the system (`Danger`) picks the chain where it matches, and the default where
--   it doesn't;
-- - alternate recipes follow the faction's type (`FactionType`): only the factions of that type get
--   them, the same for the same seed, and they leave the rest of the layout as it is; a weighted rule
--   gives both recipes over a sample;
-- - a station's modules run its alternates (`ProductionModules.withAlternates`): the module keeps its
--   type and size, the template is untouched, and an alternate that makes something else, or doesn't
--   exist, is refused.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/IndustryRulesTest
local Application = require("States.Application")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local EconomyPlanner = require("Modules.Spawning.Managers.EconomyPlanner")
local EconomyDefaults = require("Config.Gen.Rulesets.EconomyDefaults")
local Economy = require("Modules.Economy.Components")
local Items = require("Shared.Registries.Items")
require("Shared.Definitions.ItemDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")

---@class EconomyIndustryRulesTest: Application
local IndustryRulesTest = Subclass("EconomyIndustryRulesTest", Application)

local Rule = Enums.Gen.Rule
local Condition = Enums.Gen.Condition
local SEEDS = 300
local PLANET_COUNTS = { 1, 2, 3, 5 }

------------------------------------------------------------------------------------------------------
-- The planner as it was before the industry rules (its kinds from constants), kept to compare with.
------------------------------------------------------------------------------------------------------

-- The chain every system with four stations or more has; its kinds also make up the producers a
-- further station is chosen from.
local CHAIN = { "PowerPlant", "Refinery", "Foundry", "Colony" }
-- The production tiers a system with this many stations or more adds after the chain: a shipyard and
-- what it builds from.
local SHIPYARD_AT = 8
local TIERS = { "Shipyard", "PartsFactory", "Fabricator", "OreWorks" }
-- The kinds a further station making what runs short is chosen from.
local PRODUCERS = { "PowerPlant", "Refinery", "Foundry", "OreWorks", "Fabricator", "PartsFactory" }
-- A further station when nothing runs short, by weight.
local CONSUMERS = { { value = "Colony", weight = 3 }, { value = "Foundry", weight = 1 }, { value = "Refinery", weight = 1 } }
-- Items no station makes (the miners bring the ore), so no station is added for them.
local MINED = { [Items.RawMaterials.IronOre.id] = true, [Items.RawMaterials.SilicateOre.id] = true,
    [Items.RawMaterials.AluminumOre.id] = true, [Items.Consumables.WaterIce.id] = true }
-- The ores in the order fields are given them (iron first: every chain refines it; water ice for a
-- colony's hydroponics).
local ORES = { Items.RawMaterials.IronOre, Items.Consumables.WaterIce, Items.RawMaterials.SilicateOre,
    Items.RawMaterials.AluminumOre }
-- Stations are placed this many planet radii from the planet's centre, give or take, at this height.
local STATION_RADII, STATION_RADII_SPREAD, HEIGHT_RADII = 3.0, 0.6, 1.2

---Adds a station kind's rates to `net`: per item, what its modules make less what they use, per second
---(its `optional` lines left out: they run on what is brought, not on the chain).
---@param net table<integer, number>
---@param kind string
local function addRates(net, kind)
    for _, m in ipairs(StationEconomies[kind].modules) do
        local recipe = m.recipe
        if not recipe.optional then
            local perSecond = m.size / recipe.duration
            for _, stack in ipairs(recipe.inputs) do
                net[stack.item.id] = (net[stack.item.id] or 0) - stack.count * perSecond
            end
            for _, stack in ipairs(recipe.outputs) do
                net[stack.item.id] = (net[stack.item.id] or 0) + stack.count * perSecond
            end
        end
    end
end

---The producer kind that makes this item (by a line that isn't `optional`).
---@param itemId integer
---@return string|nil
local function producerOf(itemId)
    for _, kind in ipairs(PRODUCERS) do
        for _, m in ipairs(StationEconomies[kind].modules) do
            for _, stack in ipairs(m.recipe.outputs) do
                if stack.item.id == itemId and not m.recipe.optional then return kind end
            end
        end
    end
end

---The next station's kind: the maker of what `net` runs shortest of, else a consumer.
---@param rng RNG
---@param net table<integer, number>
---@return string
local function nextKind(rng, net)
    local shortest, shortfall = nil, 0
    for itemId, rate in pairs(net) do
        if not MINED[itemId] and rate < shortfall then shortest, shortfall = itemId, rate end
    end
    return shortest and producerOf(shortest) or RuleEvaluator.evaluateWeighted(rng, CONSUMERS)
end

---@param rng RNG
---@param rule table|nil
---@param context table
---@param fallback any
local function evaluate(rng, rule, context, fallback)
    if not rule then return fallback end
    local value = RuleEvaluator.evaluate(rng, rule, context)
    if value == nil then return fallback end
    return value
end

---@param economy table|nil The ruleset's `economy` section
---@param seed integer
---@param planetCount integer
---@param context table|nil The generation context, for conditional rules
local function planBefore(economy, seed, planetCount, context)
    if planetCount < 1 then return nil end
    local rules = economy or EconomyDefaults
    local rng = RNG.Create(seed)
    context = context or {}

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
        while stationCount < #CHAIN + #TIERS do
            i = i % factionCount + 1
            layout.factions[i].stationCount = layout.factions[i].stationCount + 1
            stationCount = stationCount + 1
        end
    end

    -- The kinds, so that together they trade.
    local kinds = {}
    if stationCount >= #CHAIN then
        local net = {}
        for _, kind in ipairs(CHAIN) do
            kinds[#kinds + 1] = kind
            addRates(net, kind)
        end
        if tiers or stationCount >= SHIPYARD_AT then
            for _, kind in ipairs(TIERS) do
                kinds[#kinds + 1] = kind
                addRates(net, kind)
            end
        end
        while #kinds < stationCount do
            local kind = nextKind(rng, net)
            kinds[#kinds + 1] = kind
            addRates(net, kind)
        end
    else
        kinds[1] = "PowerPlant"
        while #kinds < stationCount do kinds[#kinds + 1] = "Outpost" end
    end

    -- Dealt round the factions, placed round the planets.
    local index = 0
    for slot = 1, stationCount do
        local faction
        repeat
            index = index % factionCount + 1
            faction = layout.factions[index]
        until #faction.stations < faction.stationCount
        faction.stations[#faction.stations + 1] = {
            kind = kinds[slot],
            planet = (slot - 1) % planetCount + 1,
            angleDeg = (slot - 1) * 137.5 + rng:getUniformRange(-15, 15),
            radii = STATION_RADII + rng:getUniformRange(-STATION_RADII_SPREAD, STATION_RADII_SPREAD),
            heightRadii = HEIGHT_RADII,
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
    for i = 1, math.max(evaluate(rng, rules.oreFields, context, 1), #ores) do
        layout.oreFields[i] = {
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
    return layout
end


------------------------------------------------------------------------------------------------------

---An economy section with some rules replaced.
---@param over table
---@return table
local function economyWith(over)
    local t = {}
    for k, v in pairs(EconomyDefaults) do t[k] = v end
    for k, v in pairs(over) do t[k] = v end
    return t
end

-- The economies the layouts are compared in: the defaults, one that always builds ships, small systems
-- (fewer stations than the chain) and large ones (past the shipyard's count, with further stations).
local ECONOMIES = {
    { name = "defaults", rules = nil },
    { name = "ships", rules = economyWith({ productionTiers = { type = Rule.Fixed, value = true } }) },
    { name = "small", rules = economyWith({ factions = { type = Rule.Count, min = 1, max = 2 },
        stationsPerFaction = { type = Rule.Count, min = 1, max = 1 }, productionTiers = { type = Rule.Fixed, value = false } }) },
    { name = "large", rules = economyWith({ factions = { type = Rule.Count, min = 2, max = 4 },
        stationsPerFaction = { type = Rule.Count, min = 3, max = 6 } }) },
}

-- Exactly the chain's four stations: two factions of two, no tiers.
local CHAIN_ONLY = economyWith({ factions = { type = Rule.Fixed, value = 2 },
    stationsPerFaction = { type = Rule.Fixed, value = 2 }, productionTiers = { type = Rule.Fixed, value = false } })

function IndustryRulesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("EconomyIndustryRulesTest: " .. what .. " failed", ...)
    end
end

---The first place two values differ, or nil when they are the same (tables by their fields).
---@return string|nil
local function difference(a, b, path)
    path = path or "layout"
    if a == b then return nil end
    if type(a) ~= "table" or type(b) ~= "table" then
        return string.format("%s: %s vs %s", path, tostring(a), tostring(b))
    end
    for k, v in pairs(a) do
        local d = difference(v, b[k], path .. "." .. tostring(k))
        if d then return d end
    end
    for k, v in pairs(b) do
        if a[k] == nil then return string.format("%s.%s: nil vs %s", path, tostring(k), tostring(v)) end
    end
    return nil
end

---Every station kind of a layout, in faction and station order.
---@param layout EconomyLayout
---@return string[]
local function kindsOf(layout)
    local kinds = {}
    for _, faction in ipairs(layout.factions) do
        for _, station in ipairs(faction.stations) do kinds[#kinds + 1] = station.kind end
    end
    return kinds
end

---@return table<string, integer>
local function countKinds(layout)
    local counts = {}
    for _, kind in ipairs(kindsOf(layout)) do counts[kind] = (counts[kind] or 0) + 1 end
    return counts
end

---A layout without its factions' alternate recipes, to compare with one planned without them.
local function withoutRecipes(layout)
    local copy = {}
    for k, v in pairs(layout) do copy[k] = v end
    copy.factions = {}
    for i, faction in ipairs(layout.factions) do
        local f = {}
        for k, v in pairs(faction) do f[k] = v end
        f.recipes = nil
        copy.factions[i] = f
    end
    return copy
end

function IndustryRulesTest:checkDefaults()
    for _, economy in ipairs(ECONOMIES) do
        local same, first, kinds = 0, nil, {}
        for seed = 1, SEEDS do
            for _, planets in ipairs(PLANET_COUNTS) do
                local before = planBefore(economy.rules, seed, planets, nil)
                local now = EconomyPlanner.plan(economy.rules, seed, planets, nil, nil)
                local d = difference(before, now)
                if d then first = first or string.format("seed %d, %d planets: %s", seed, planets, d) else same = same + 1 end
                for kind in pairs(now and countKinds(now) or {}) do kinds[kind] = true end
            end
        end
        local total = SEEDS * #PLANET_COUNTS
        self:check(same == total, "the default rules plan every seed as before (%s: %d of %d; first %s)",
            economy.name, same, total, tostring(first))
        local names = {}
        for kind in pairs(kinds) do names[#names + 1] = kind end
        table.sort(names)
        Log.Info("EconomyIndustryRulesTest: %s: %d layouts as before, kinds %s", economy.name, same,
            table.concat(names, ", "))
    end
    -- An empty generation context plans as no context does.
    local d = difference(EconomyPlanner.plan(nil, 42, 3, nil, nil), EconomyPlanner.plan(nil, 42, 3, GenerationContext(), {}))
    self:check(d == nil, "an empty context and an empty industry section plan as none (%s)", tostring(d))
end

function IndustryRulesTest:checkOverrides()
    local ships = ECONOMIES[2].rules
    -- The chain and the tiers, replaced.
    local industry = {
        chain = { type = Rule.Fixed, value = { "Refinery", "PowerPlant", "Colony", "Foundry" } },
        tiers = { type = Rule.Fixed, value = { "OreWorks", "Shipyard", "PartsFactory", "Fabricator" } },
    }
    local layout = EconomyPlanner.plan(ships, 7, 3, nil, industry)
    local kinds = kindsOf(layout)
    -- Stations are dealt round the factions, so the order is checked on the kinds planned, by count.
    local counts = countKinds(layout)
    self:check(counts.Refinery and counts.PowerPlant and counts.Colony and counts.Foundry and counts.OreWorks
        and counts.Shipyard and counts.PartsFactory and counts.Fabricator, "a system with tiers has the chain's and tiers' kinds (%s)",
        table.concat(kinds, ", "))
    -- Which kind came first: the planner's own order, before dealing (the first station of the first faction).
    self:check(layout.factions[1].stations[1].kind == "Refinery", "the ruleset's chain comes first (%s)",
        tostring(layout.factions[1].stations[1].kind))
    local before = EconomyPlanner.plan(ships, 7, 3, nil, nil)
    self:check(before.factions[1].stations[1].kind == "PowerPlant", "the default chain starts with a power plant")
    -- Places and ships don't move with the kinds.
    local placesSame = true
    for f, faction in ipairs(layout.factions) do
        for s, station in ipairs(faction.stations) do
            local other = before.factions[f].stations[s]
            if station.angleDeg ~= other.angleDeg or station.radii ~= other.radii then placesSame = false end
        end
    end
    self:check(placesSame, "a different chain keeps the stations' places")

    -- Consumers: one kind only.
    local large = ECONOMIES[4].rules
    local consumers = { consumers = { type = Rule.Fixed, value = "Shipyard" } }
    local sawShipyards = false
    for seed = 1, 60 do
        local l = EconomyPlanner.plan(large, seed, 3, nil, consumers)
        local c = countKinds(l)
        if (c.Shipyard or 0) > 1 then sawShipyards = true end
        if (c.Colony or 0) > 1 then
            self:check(false, "no further colonies when the consumers are shipyards (seed %d: %d)", seed, c.Colony)
            break
        end
    end
    self:check(sawShipyards, "further stations are the ruleset's consumers")
    -- A rule left out keeps the default: the chain is still there.
    local l = EconomyPlanner.plan(large, 3, 3, nil, consumers)
    local c = countKinds(l)
    self:check(c.PowerPlant and c.Refinery and c.Foundry and c.Colony, "a rule left out keeps the default chain")

    -- A small system's kinds.
    local small = ECONOMIES[3].rules
    local smallKinds = { firstSmall = { type = Rule.Fixed, value = "Colony" }, restSmall = { type = Rule.Fixed, value = "Refinery" } }
    local found = false
    for seed = 1, 40 do
        local ls = EconomyPlanner.plan(small, seed, 2, nil, smallKinds)
        local ks = ls and kindsOf(ls) or {}
        if #ks >= 2 then
            found = true
            self:check(ks[1] == "Colony" and ks[2] == "Refinery", "a small system's kinds come from the rules (%s)",
                table.concat(ks, ", "))
            break
        end
    end
    self:check(found, "a small system with two stations is planned")
end

function IndustryRulesTest:checkConditions()
    local danger = {
        chain = {
            type = Rule.Fixed,
            value = { "PowerPlant", "Refinery", "Foundry", "Colony" },
            condition = { type = Condition.Danger, ranges = {
                { min = 0.5, value = { "PowerPlant", "Refinery", "Foundry", "Outpost" } },
            } },
        },
    }
    local function plan(d)
        local ctx = GenerationContext()
        if d then ctx:set("danger", d) end
        return EconomyPlanner.plan(CHAIN_ONLY, 11, 3, ctx, danger)
    end
    local high, low, none = countKinds(plan(0.9)), countKinds(plan(0.1)), countKinds(plan(nil))
    self:check(high.Outpost and not high.Colony, "a dangerous system gets the chain its condition gives")
    self:check(low.Colony and not low.Outpost, "a safe system gets the rule's own chain")
    self:check(none.Colony and not none.Outpost, "a system with no danger known gets the rule's own chain")
end

function IndustryRulesTest:checkAlternates()
    local Kind = Enums.FactionType
    local tribal = { recipes = { IronRefinery = {
        type = Rule.Fixed, value = "IronRefinery",
        condition = { type = Condition.FactionType, types = { [Kind.TribalUnion] = { value = "ScrapSmelter" } } },
    } } }
    local tribes, others, restSame = 0, 0, true
    local firstDiff
    for seed = 1, SEEDS do
        local with = EconomyPlanner.plan(nil, seed, 3, nil, tribal)
        local without = EconomyPlanner.plan(nil, seed, 3, nil, nil)
        if with then
            for _, faction in ipairs(with.factions) do
                if faction.type == Kind.TribalUnion then
                    tribes = tribes + 1
                    self:check(faction.recipes and faction.recipes.IronRefinery == "ScrapSmelter",
                        "a tribal union runs the alternate (seed %d)", seed)
                else
                    others = others + 1
                    if faction.recipes ~= nil then
                        self:check(false, "only tribal unions get the alternate (seed %d, type %s)", seed, tostring(faction.type))
                    end
                end
            end
            local d = difference(withoutRecipes(with), without)
            if d then restSame, firstDiff = false, firstDiff or string.format("seed %d: %s", seed, d) end
        end
    end
    self:check(tribes > 0 and others > 0, "the sample has tribal unions and others (%d, %d)", tribes, others)
    self:check(restSame, "alternate recipes leave the rest of the layout as it is (%s)", tostring(firstDiff))

    -- A weighted rule: both recipes over a sample, the same for the same seed.
    local half = { recipes = { IronRefinery = {
        type = Rule.Weighted, values = { { value = "IronRefinery", weight = 1 }, { value = "ScrapSmelter", weight = 1 } },
    } } }
    local kept, swapped, repeatable = 0, 0, true
    for seed = 1, 100 do
        local a = EconomyPlanner.plan(nil, seed, 3, nil, half)
        local b = EconomyPlanner.plan(nil, seed, 3, nil, half)
        if a then
            for f, faction in ipairs(a.factions) do
                if faction.recipes then swapped = swapped + 1 else kept = kept + 1 end
                if difference(faction.recipes, b.factions[f].recipes) then repeatable = false end
            end
        end
    end
    self:check(kept > 0 and swapped > 0, "a weighted rule gives both recipes (%d kept, %d swapped)", kept, swapped)
    self:check(repeatable, "a faction's alternates are the same for the same seed")
end

function IndustryRulesTest:checkModules()
    local refinery = StationEconomies.Refinery.modules
    local swapped = ProductionModules.withAlternates(refinery, { IronRefinery = "ScrapSmelter" })
    local iron, copper
    for _, m in ipairs(swapped) do
        if m.recipe == Recipes.ScrapSmelter then iron = m end
        if m.recipe == Recipes.CopperRefinery then copper = m end
    end
    self:check(iron and iron.module == ProductionModules.Smelter and iron.size == 1,
        "the alternate runs on the module, at its type and size")
    self:check(copper ~= nil, "the other modules keep their recipes")
    self:check(refinery[1].recipe == Recipes.IronRefinery, "the template keeps its recipe")
    self:check(ProductionModules.withAlternates(refinery, nil) == refinery
        and ProductionModules.withAlternates(refinery, {}) == refinery, "no alternates give the template itself")
    local refused = ProductionModules.withAlternates(refinery, { IronRefinery = "SteelFoundry", CopperRefinery = "NoSuchRecipe" })
    self:check(refused[1].recipe == Recipes.IronRefinery and refused[2].recipe == Recipes.CopperRefinery,
        "an alternate that makes something else, or doesn't exist, is refused")
    local production = Economy.Production(swapped)
    local lines = production:getLines()
    self:check(#lines == #refinery and lines[1].recipe == Recipes.ScrapSmelter, "a station's production runs its alternates")
end

function IndustryRulesTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkDefaults()
    self:checkOverrides()
    self:checkConditions()
    self:checkAlternates()
    self:checkModules()
    Log.Info("EconomyIndustryRulesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return IndustryRulesTest

-- Checks the industry rules (`IndustryDefaults`, a ruleset's `industry` section) that `EconomyPlanner`
-- plans a system's stations by:
-- - outside a galaxy (no density), the planner gives every seed of a sample whose plan drew no consumer
--   the same layout as the planner did before the rules (its kinds, places, ships, ore fields, marauders
--   and independents), for several economies (the defaults, one that always builds ships, small
--   systems, large ones) and planet counts; the kinds are drawn from a seed of their own now, so a plan
--   that drew consumers keeps its factions but may differ after them (how many is logged);
-- - the consumers weighted by the owner's type change only kinds, and kingdoms' systems not at all
--   (their weights are the old ones); corporations get more foundries, trading guilds more colonies; how
--   many layouts and stations changed is logged;
-- - station sizes (`moduleSize`) follow the galaxy's density: none at low density, all twice the
--   template in the core (the same kinds: a uniform step keeps the balance), a mix between; they leave
--   places, fields and factions as they were, follow a ruleset's own rule (also by faction type), and the
--   rates count them; over a generated galaxy, the share of stations at each size is logged;
-- - a ruleset's rules replace the defaults one by one: the chain, the tiers, the consumers, a small
--   system's kinds; a rule it leaves out keeps the default;
-- - a rule's condition on the system (`Danger`) picks the chain where it matches, and the default where
--   it doesn't;
-- - alternate recipes follow the faction's type (`FactionType`): only the factions of that type get
--   them, the same for the same seed, and they leave the rest of the layout as it is; a weighted rule
--   gives both recipes over a sample;
-- - a station's modules run its alternates (`ProductionModules.withAlternates`): the module keeps its
--   type and size, the template is untouched, and an alternate that makes something else, or doesn't
--   exist, is refused; `ProductionModules.sized` scales a template's sizes up to the type's largest, and
--   a station equipped at a size (`EconomySetup.equipStation`) gets its modules, credits and stock at it.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/IndustryRulesTest
local Application = require("States.Application")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local EconomyPlanner = require("Modules.Spawning.Managers.EconomyPlanner")
local EconomyDefaults = require("Config.Gen.Rulesets.EconomyDefaults")
local Economy = require("Modules.Economy.Components")
local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local EconomySetup = require("Modules.Economy.Managers.EconomySetup")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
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

-- How many consumers the planner before drew since `planBefore` began (the only kind pick that draws).
local consumerDraws = 0

---The next station's kind: the maker of what `net` runs shortest of, else a consumer.
---@param rng RNG
---@param net table<integer, number>
---@return string
local function nextKind(rng, net)
    local shortest, shortfall = nil, 0
    for itemId, rate in pairs(net) do
        if not MINED[itemId] and rate < shortfall then shortest, shortfall = itemId, rate end
    end
    local producer = shortest and producerOf(shortest)
    if producer then return producer end
    consumerDraws = consumerDraws + 1
    return RuleEvaluator.evaluateWeighted(rng, CONSUMERS)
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
    consumerDraws = 0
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
    local fieldRng = RNG.Create((seed + 32452843) % 2147483647)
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

-- The industry rules as they were before the consumers were weighted by the owner's type.
local BEFORE_TYPES = { consumers = { type = Rule.Weighted, values = CONSUMERS } }
-- The faction types whose consumers have weights of their own (`IndustryDefaults`).
local WEIGHTED_TYPES = { [Enums.FactionType.Corporation] = true, [Enums.FactionType.Empire] = true,
    [Enums.FactionType.TribalUnion] = true, [Enums.FactionType.DemocraticUnion] = true,
    [Enums.FactionType.TradingGuild] = true }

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

---A layout without its factions' big ships. The planner draws them last, each faction from its own seed, so
---the rest stays as it was; the planner before (`planBefore`) has none to compare.
local function withoutBigShips(layout)
    local copy = {}
    for k, v in pairs(layout) do copy[k] = v end
    copy.factions = {}
    for i, faction in ipairs(layout.factions) do
        local f = {}
        for k, v in pairs(faction) do f[k] = v end
        f.bigShips = nil
        copy.factions[i] = f
    end
    return copy
end

---A layout with its stations' kinds left out, to compare what else a rule changed.
local function withoutKinds(layout)
    local copy = withoutRecipes(layout)
    for _, faction in ipairs(copy.factions) do
        local stations = {}
        for i, station in ipairs(faction.stations) do
            local st = {}
            for k, v in pairs(station) do st[k] = v end
            st.kind = nil
            stations[i] = st
        end
        faction.stations = stations
    end
    return copy
end

function IndustryRulesTest:checkDefaults()
    for _, economy in ipairs(ECONOMIES) do
        local same, drew, first, firstFaction, kinds = 0, 0, nil, nil, {}
        local kindsChanged, placesMoved = 0, 0
        for seed = 1, SEEDS do
            for _, planets in ipairs(PLANET_COUNTS) do
                local before = planBefore(economy.rules, seed, planets, nil)
                local now = EconomyPlanner.plan(economy.rules, seed, planets, nil, nil)
                now = now and withoutBigShips(now)
                if consumerDraws > 0 then
                    drew = drew + 1
                    if difference(kindsOf(before), kindsOf(now)) then kindsChanged = kindsChanged + 1 end
                    if difference(withoutKinds(before), withoutKinds(now)) then placesMoved = placesMoved + 1 end
                    -- The factions are drawn before the kinds: they stay.
                    for f, faction in ipairs(before.factions) do
                        local other = now.factions[f]
                        if not other or other.type ~= faction.type or other.seed ~= faction.seed
                            or other.haulers ~= faction.haulers or other.miners ~= faction.miners
                            or other.fighters ~= faction.fighters or #other.stations ~= #faction.stations then
                            firstFaction = firstFaction or string.format("seed %d, %d planets, faction %d", seed, planets, f)
                        end
                    end
                else
                    local d = difference(before, now)
                    if d then first = first or string.format("seed %d, %d planets: %s", seed, planets, d) else same = same + 1 end
                end
                for kind, n in pairs(now and countKinds(now) or {}) do kinds[kind] = (kinds[kind] or 0) + n end
            end
        end
        local total = SEEDS * #PLANET_COUNTS
        self:check(same + drew == total, "a plan that drew no consumer is as before (%s: %d of %d; first %s)",
            economy.name, same, total - drew, tostring(first))
        self:check(firstFaction == nil, "a plan that drew consumers keeps its factions (%s: %s)", economy.name,
            tostring(firstFaction))
        local names = {}
        for kind in pairs(kinds) do names[#names + 1] = kind end
        table.sort(names)
        local totals = {}
        for i, kind in ipairs(names) do totals[i] = string.format("%s %d", kind, kinds[kind]) end
        Log.Info("EconomyIndustryRulesTest: %s: stations by kind over %d layouts: %s", economy.name, SEEDS * #PLANET_COUNTS,
            table.concat(totals, ", "))
        Log.Info("EconomyIndustryRulesTest: %s: %d layouts as before, %d drew consumers (%d with other kinds, %d "
            .. "with other places, fields or ships); kinds %s", economy.name, same, drew, kindsChanged, placesMoved,
            table.concat(names, ", "))
    end
    -- An empty generation context plans as no context does.
    local d = difference(EconomyPlanner.plan(nil, 42, 3, nil, BEFORE_TYPES),
        EconomyPlanner.plan(nil, 42, 3, GenerationContext(), BEFORE_TYPES))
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

---Station kinds by the owner's type: counts[type][kind].
local function kindsByType(layout, counts)
    for _, faction in ipairs(layout.factions) do
        counts[faction.type] = counts[faction.type] or {}
        for _, station in ipairs(faction.stations) do
            counts[faction.type][station.kind] = (counts[faction.type][station.kind] or 0) + 1
        end
    end
end

local function share(counts, kind)
    local total = 0
    for _, n in pairs(counts or {}) do total = total + n end
    return total > 0 and (counts[kind] or 0) / total or 0
end

function IndustryRulesTest:checkFactionTypes()
    local Kind = Enums.FactionType
    -- The defaults against the same planner with the consumers unweighted: only kinds change.
    for _, economy in ipairs(ECONOMIES) do
        local changed, stations, changedStations, firstOther = 0, 0, 0, nil
        local before, after = {}, {}
        for seed = 1, SEEDS do
            for _, planets in ipairs(PLANET_COUNTS) do
                local old = EconomyPlanner.plan(economy.rules, seed, planets, nil, BEFORE_TYPES)
                local now = EconomyPlanner.plan(economy.rules, seed, planets, nil, nil)
                if old then
                    local a, b = kindsOf(old), kindsOf(now)
                    local any = false
                    for i = 1, #a do
                        stations = stations + 1
                        if a[i] ~= b[i] then changedStations, any = changedStations + 1, true end
                    end
                    if any then changed = changed + 1 end
                    local d = difference(withoutKinds(old), withoutKinds(now))
                    if d then firstOther = firstOther or string.format("seed %d, %d planets: %s", seed, planets, d) end
                    kindsByType(old, before)
                    kindsByType(now, after)
                end
            end
        end
        self:check(firstOther == nil, "faction types change only kinds (%s: %s)", economy.name, tostring(firstOther))
        Log.Info("EconomyIndustryRulesTest: %s: faction types changed %d layouts of %d, %d stations of %d",
            economy.name, changed, SEEDS * #PLANET_COUNTS, changedStations, stations)
        if economy.name == "large" then
            for _, t in ipairs({ Kind.Corporation, Kind.TradingGuild, Kind.Kingdom, Kind.DemocraticUnion,
                Kind.TribalUnion, Kind.Empire }) do
                Log.Info("EconomyIndustryRulesTest: large, %s: colonies %.0f%% -> %.0f%%, foundries %.0f%% -> %.0f%%, "
                    .. "refineries %.0f%% -> %.0f%%", Enums.FactionTypeNames[t],
                    100 * share(before[t], "Colony"), 100 * share(after[t], "Colony"),
                    100 * share(before[t], "Foundry"), 100 * share(after[t], "Foundry"),
                    100 * share(before[t], "Refinery"), 100 * share(after[t], "Refinery"))
            end
        end
    end

    -- One type throughout: kingdoms keep the old weights, corporations favour foundries, guilds colonies.
    local large = ECONOMIES[4].rules
    local function onlyType(t)
        local e = {}
        for k, v in pairs(large) do e[k] = v end
        e.factionType = { type = Rule.Fixed, value = t }
        return e
    end
    local function sample(t)
        local e, same, old, now = onlyType(t), true, {}, {}
        for seed = 1, SEEDS do
            local a, b = EconomyPlanner.plan(e, seed, 3, nil, BEFORE_TYPES), EconomyPlanner.plan(e, seed, 3, nil, nil)
            if difference(a, b) then same = false end
            kindsByType(a, old)
            kindsByType(b, now)
        end
        return same, old[t], now[t]
    end
    local kingdoms = sample(Kind.Kingdom)
    self:check(kingdoms, "a system of kingdoms is planned as with unweighted consumers")
    local _, corpBefore, corpNow = sample(Kind.Corporation)
    self:check(share(corpNow, "Foundry") > share(corpBefore, "Foundry"),
        "corporations get more foundries (%.2f -> %.2f)",
        share(corpBefore, "Foundry"), share(corpNow, "Foundry"))
    local _, guildBefore, guildNow = sample(Kind.TradingGuild)
    self:check(share(guildNow, "Colony") > share(guildBefore, "Colony"),
        "trading guilds get more colonies (%.2f -> %.2f)",
        share(guildBefore, "Colony"), share(guildNow, "Colony"))
    self:check(WEIGHTED_TYPES[Kind.Kingdom] == nil, "kingdoms have no weights of their own")
end

---Every station's size in a layout (1 without one), in faction and station order.
local function sizesOf(layout)
    local sizes = {}
    for _, faction in ipairs(layout.factions) do
        for _, station in ipairs(faction.stations) do sizes[#sizes + 1] = station.size or 1 end
    end
    return sizes
end

---A layout without its stations' sizes or kinds, to compare places and factions.
local function withoutSizes(layout)
    local copy = withoutKinds(layout)
    for _, faction in ipairs(copy.factions) do
        for _, station in ipairs(faction.stations) do station.size = nil end
    end
    return copy
end

function IndustryRulesTest:checkSizes()
    local function at(density)
        local ctx = GenerationContext()
        if density then ctx:set("density", density) end
        return ctx
    end
    local large = ECONOMIES[4].rules
    local low, core, mixedOnes, mixedTwos, coreKindsSame, placesSame, repeatable = true, true, 0, 0, true, true, true
    local mixedKindsChanged, firstMoved = 0, nil
    for seed = 1, SEEDS do
        local none = EconomyPlanner.plan(large, seed, 3, at(nil), nil)
        local l = EconomyPlanner.plan(large, seed, 3, at(0.2), nil)
        local c = EconomyPlanner.plan(large, seed, 3, at(0.9), nil)
        local m = EconomyPlanner.plan(large, seed, 3, at(0.5), nil)
        local m2 = EconomyPlanner.plan(large, seed, 3, at(0.5), nil)
        for _, size in ipairs(sizesOf(l)) do if size ~= 1 then low = false end end
        for _, size in ipairs(sizesOf(c)) do if size ~= 2 then core = false end end
        for _, size in ipairs(sizesOf(m)) do
            if size == 1 then mixedOnes = mixedOnes + 1 elseif size == 2 then mixedTwos = mixedTwos + 1 end
        end
        if difference(kindsOf(none), kindsOf(c)) then coreKindsSame = false end
        local rebalanced = difference(kindsOf(none), kindsOf(m)) ~= nil
        if rebalanced then mixedKindsChanged = mixedKindsChanged + 1 end
        for i, other in ipairs({ l, c, m }) do
            local d = difference(withoutSizes(none), withoutSizes(other))
            if d then placesSame, firstMoved = false, firstMoved or string.format("seed %d, %d: %s", seed, i, d) end
        end
        if difference(m, m2) then repeatable = false end
    end
    self:check(low, "a sparse system's stations keep their templates' sizes")
    self:check(core, "a core system's stations start at twice their templates' sizes")
    self:check(mixedOnes > 0 and mixedTwos > 0, "between, stations of both sizes (%d, %d)", mixedOnes, mixedTwos)
    self:check(coreKindsSame, "a uniform size step plans the same kinds")
    self:check(placesSame, "sizes leave places, fields, factions and ships as they were (%s)",
        tostring(firstMoved))
    self:check(repeatable, "sizes are the same for the same seed")
    Log.Info("EconomyIndustryRulesTest: density 0.5: %d stations at size 1, %d at 2; "
        .. "kinds rebalanced in %d layouts of %d",
        mixedOnes, mixedTwos, mixedKindsChanged, SEEDS)

    -- A ruleset's own rule, by faction type: empires build at three times, others at their template's.
    local Kind = Enums.FactionType
    local empires = { moduleSize = { type = Rule.Fixed, value = 1,
        condition = { type = Condition.FactionType, types = { [Kind.Empire] = { value = 3 } } } } }
    local sawEmpire, right = false, true
    for seed = 1, 100 do
        local layout = EconomyPlanner.plan(large, seed, 3, nil, empires)
        for _, faction in ipairs(layout.factions) do
            for _, station in ipairs(faction.stations) do
                if faction.type == Kind.Empire then
                    sawEmpire = true
                    if station.size ~= 3 then right = false end
                elseif station.size ~= nil then
                    right = false
                end
            end
        end
    end
    self:check(sawEmpire and right, "a ruleset's size rule follows the owner's type")

    -- The rates count the sizes: mixed sizes rebalance the kinds of some layouts.
    self:check(mixedKindsChanged > 0, "the rates count the stations' sizes (%d layouts rebalanced)", mixedKindsChanged)
end

function IndustryRulesTest:checkGalaxy()
    local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")
    local ruleset = require("Config.Gen.Rulesets.Galaxy.StandardGalaxy")
    local t = TimeStamp.Now()
    local graph = GalaxyGenerator.generate(ruleset, 1)
    local bands, sizes, systems = { 0, 0, 0 }, {}, 0
    for _, system in ipairs(graph.systems) do
        local ctx = GenerationContext()
        GalaxyGenerator.describe(ctx, graph, system)
        local d = system.density
        local band = d >= 0.7 and 3 or d >= 0.4 and 2 or 1
        bands[band] = bands[band] + 1
        local layout = EconomyPlanner.plan(nil, system.seed ~= 0 and system.seed or system.id, 3, ctx, nil)
        if layout then
            systems = systems + 1
            for _, size in ipairs(sizesOf(layout)) do sizes[size] = (sizes[size] or 0) + 1 end
        end
    end
    local total = (sizes[1] or 0) + (sizes[2] or 0)
    self:check(total > 0 and (sizes[1] or 0) > 0, "a galaxy's systems are planned with sizes (%d stations)", total)
    Log.Info("EconomyIndustryRulesTest: galaxy seed 1: %d systems (density <0.4: %d, 0.4-0.7: %d, >=0.7: %d); "
        .. "%d stations, %.0f%% at size 2; %.0f ms", #graph.systems, bands[1], bands[2], bands[3], total,
        total > 0 and 100 * (sizes[2] or 0) / total or 0, t:getElapsed() * 1000)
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
    local twice = ProductionModules.sized(refinery, 2)
    self:check(twice[1].size == 2 and twice[2].size == 2 and refinery[1].size == 1,
        "sized doubles the modules, not the template")
    self:check(ProductionModules.sized(refinery, 1) == refinery and ProductionModules.sized(refinery, nil) == refinery,
        "a step of 1 gives the template itself")
    local solar = StationEconomies.PowerPlant.modules[1]
    self:check(ProductionModules.sizeAt(solar, 3) == solar.module.maxSize,
        "a size step stops at the type's largest (%d)",
        ProductionModules.sizeAt(solar, 3))
    -- A station equipped at twice its template: its modules, credits and stock.
    local definition = StationEconomies.Refinery
    local entity = Entity.Create("Refinery", Economy.Inventory(1e9))
    EconomySetup.equipStation(entity, definition, nil, nil, 2)
    local stationLines = entity:get(Economy.Production):getLines()
    local stockDoubled = true
    for _, stack in ipairs(definition.stock) do
        local count = InventoryManager:count(entity:get(Economy.Inventory), stack.item.id)
        if count ~= stack.count * 2 then stockDoubled = false end
    end
    self:check(stationLines[1].size == 2 and stationLines[2].size == 2, "a station of size 2 runs modules of twice the size")
    self:check(AccountManager:balanceOf(entity) == definition.credits * 2 and stockDoubled,
        "a station of size 2 starts with twice the credits and stock (%s)", tostring(AccountManager:balanceOf(entity)))
    Registry:destroyEntity(entity)
    local production = Economy.Production(swapped)
    local lines = production:getLines()
    self:check(#lines == #refinery and lines[1].recipe == Recipes.ScrapSmelter, "a station's production runs its alternates")
end

function IndustryRulesTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkDefaults()
    self:checkFactionTypes()
    self:checkSizes()
    self:checkGalaxy()
    self:checkOverrides()
    self:checkConditions()
    self:checkAlternates()
    self:checkModules()
    Log.Info("EconomyIndustryRulesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return IndustryRulesTest

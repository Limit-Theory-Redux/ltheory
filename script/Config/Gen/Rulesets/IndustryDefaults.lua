-- The industry of a star system, for the rulesets that don't name their own (or leave a rule out):
-- which station kinds (`StationEconomyDefs`) its economy plans and which recipes its factions'
-- modules run. EconomyPlanner evaluates it with the system's seed and its generation context, after
-- the `economy` section (`EconomyDefaults`) has said how many stations there are.
--
-- A rule here may carry a condition, as every ruleset rule may: on the system (`Context` on its
-- resources, `Danger`, `Region`, ...), and in `consumers`, `moduleSize` and `recipes` on the faction a
-- station or recipe is drawn for (`FactionType`).
local Rule = Enums.Gen.Rule
local Condition = Enums.Gen.Condition
local Kind = Enums.FactionType

return {
    -- The kinds every system with at least as many stations has, first: together they trade.
    chain = { type = Rule.Fixed, value = { "PowerPlant", "Refinery", "Foundry", "Colony" } },
    -- The production tiers a system adds after the chain when its ruleset gives it `productionTiers`
    -- or it has `shipyardAt` stations or more: a shipyard and what it builds from.
    tiers = { type = Rule.Fixed, value = { "Shipyard", "PartsFactory", "Fabricator", "OreWorks" } },
    shipyardAt = { type = Rule.Fixed, value = 8 },
    -- The kinds a further station is chosen from to make what the stations so far run shortest of
    -- (the first of them that makes it).
    producers = {
        type = Rule.Fixed,
        value = { "PowerPlant", "Refinery", "Foundry", "OreWorks", "Fabricator", "PartsFactory" },
    },
    -- A further station when nothing runs short, drawn with the type of the faction it goes to: the
    -- industrial powers (corporations, empires) favour foundries, tribal unions refineries (raw
    -- materials they sell on), the peoples' states and the trading guilds colonies (the markets their
    -- trade lives on); kingdoms, and a faction of no type listed, as the weights below.
    consumers = {
        type = Rule.Weighted,
        values = { { value = "Colony", weight = 3 }, { value = "Foundry", weight = 1 }, { value = "Refinery", weight = 1 } },
        condition = { type = Condition.FactionType, types = {
            [Kind.Corporation] = { weights = { Colony = 2, Foundry = 2, Refinery = 1 } },
            [Kind.Empire] = { weights = { Colony = 2, Foundry = 2, Refinery = 1 } },
            [Kind.TribalUnion] = { weights = { Colony = 2, Foundry = 1, Refinery = 2 } },
            [Kind.DemocraticUnion] = { weights = { Colony = 4, Foundry = 1, Refinery = 1 } },
            [Kind.TradingGuild] = { weights = { Colony = 4, Foundry = 1, Refinery = 1 } },
        } },
    },
    -- How many times its template's size a station starts at (each module's size times it, at most its
    -- type's largest): larger where the galaxy is dense (its core), a template's own size elsewhere and
    -- in a system made outside a galaxy (no `density` known). The planner counts a station's rates at it.
    moduleSize = {
        type = Rule.Count, min = 1, max = 1, default = 1,
        condition = { type = Condition.Density, ranges = {
            { min = 0.7, from = 2, to = 2 },
            { min = 0.4, from = 1, to = 2 },
        } },
    },
    -- A system with fewer stations than the chain: its first station, and every one after it.
    firstSmall = { type = Rule.Fixed, value = "PowerPlant" },
    restSmall = { type = Rule.Fixed, value = "Outpost" },
    -- Alternate recipes: by a recipe's key (`RecipeDefs`), the recipe a faction's modules run in its
    -- place, drawn once per faction from the faction's seed. A rule that gives the same key, or no
    -- rule, keeps the template's recipe. The alternate must make what the recipe makes; a module type
    -- that doesn't run it is swapped for one that does, at the same size. None by default.
    --
    -- For example, tribal unions melting down scrap for their iron half the time:
    --   IronRefinery = {
    --       type = Rule.Weighted, default = "IronRefinery",
    --       values = { { value = "IronRefinery", weight = 1 }, { value = "ScrapSmelter", weight = 1 } },
    --       condition = { type = Enums.Gen.Condition.FactionType, types = { [Enums.FactionType.TribalUnion] = {} } },
    --   },
    recipes = {},
}

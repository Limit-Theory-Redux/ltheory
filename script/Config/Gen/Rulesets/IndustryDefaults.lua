-- The industry of a star system, for the rulesets that don't name their own (or leave a rule out):
-- which station kinds (`StationEconomyDefs`) its economy plans and which recipes its factions'
-- modules run. EconomyPlanner evaluates it with the system's seed and its generation context, after
-- the `economy` section (`EconomyDefaults`) has said how many stations there are.
--
-- A rule here may carry a condition, as every ruleset rule may: on the system (`Context` on its
-- resources, `Danger`, `Region`, ...), and in `recipes` on the faction (`FactionType`).
local Rule = Enums.Gen.Rule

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
    -- A further station when nothing runs short.
    consumers = {
        type = Rule.Weighted,
        values = { { value = "Colony", weight = 3 }, { value = "Foundry", weight = 1 }, { value = "Refinery", weight = 1 } },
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

-- When a station counts as short of something it runs on (`ShortageSystem`, doc/script/economy.md "Shortages").
return {
    -- Below this share of the stock it keeps of an input (`MarketRules.targetOf`) a station has next to nothing
    -- left of it; from the other share up it has enough again.
    shortAt = 0.25,
    enoughAt = 0.5,
    -- Economy seconds it has to stay that low until it counts: a store runs low now and then as ships come and go.
    afterS = 1200,
    -- And it is no news where the store is always low: it has to be this full as a rule, unless a loss is known to
    -- have emptied it. What is the rule follows the store over `usualS`, and is known once it was watched that long.
    usual = 0.5,
    usualS = 3600,
    -- How often each station's stores are looked at.
    everyS = 60,
    -- How long after a loss (a raid, a convoy, a hauler, a station that made it) a shortage is put down to it.
    causeS = 1800,
}

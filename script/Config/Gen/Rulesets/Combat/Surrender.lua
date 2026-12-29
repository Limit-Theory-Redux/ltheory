-- When a beaten captain gives up, and what for (`SurrenderSystem`). The hull is a share of the whole
-- (0..1), its armor counted with it (`ShipFit.leftOf`); fear is counted in points: 100 for a hull all gone, more or
-- less for the rest.
-- Design: doc/script/surrender.md

local Rule = Enums.Gen.Rule

return {
    -- What a victor asks for: the ship at this much hull or less, above it the cargo, or with an empty hold
    -- a share of its owner's credits.
    terms = { shipHull = 0.3, payShare = 0.2, payMin = 100, payMax = 5000 },
    -- The fear at which a captain gives up cargo or credits, or the ship, when asked; and the ship unasked,
    -- at `lastHull` or less.
    yields = { goods = 50, ship = 85, unasked = 95, lastHull = 0.25 },
    -- Marauders demand from a ship at this much hull or less.
    demandHull = 0.6,
    -- Each armed ship more on the other side than on its own within `oddsM` metres, up to `oddsMost` points.
    perShip = 8, oddsMost = 30, oddsM = 20e3,
    unarmed = 25,
    -- By how the captain is (`RadioVoice.manner`).
    manner = { type = Rule.ByType, parentKey = "manner", types = { nervous = 15, formal = -5, brash = -15 } },
    -- By whom the ship belongs to (an `Enums.FactionType` name).
    faction = { type = Rule.ByType, parentKey = "kind", types = {
        TradingGuild = 10, Corporation = 5, Kingdom = -5, Empire = -10, TribalUnion = -10,
    } },
}

-- Where a star system's rocks gather round its stations (`Modules/Spawning/Managers/DensePlaces`), each
-- rule drawn with a seed of the system's planned economy (`RuleEvaluator`), so the same plan gives the same
-- places on every visit. Rocks in these places yield nothing: the ore is in the plan's ore fields.
-- Lengths are in metres and kilometres, as named.
--
-- What sits in a rock:
-- - `mine`: whether the system's first refinery (its first outpost without one) is built into a rock, a
--   `miningOutpost` (`Config/Gen/Rulesets/Bases`), with the ore field its ore comes from round it;
-- - `den`: whether its first den, or its marauders' den, is built into a rock, a `den`.
--
-- Loose rocks round an ore field and round a den in a rock (`loose`): how many, their radii and how far
-- out they reach.
--
-- The dense places themselves, a few in a system: a broken moon's rocks, close together:
-- - `first`, `second`, `third`: whether there is one, two and three of them. The context has `claimed`: 1
--   in a system a realm holds, or without a history; 0 in a wild one. The first lies near a station and
--   has the mine in its middle, the others by a planet of their own;
-- - `distanceKm`, `aside`: how far the first is from its station, and how many degrees to a side of the
--   way out from the planet;
-- - `radii`, `heightRadii`: where the others are, in planet radii from their planet and over its equator;
-- - `field`: what a dense place is made of. `count` rocks of `minM` to `maxM` radius, small ones far more
--   often the higher `power` is; `radiusKm` out from the middle and `thickKm` up and down; `hills` big
--   rocks of `hillM` radius; `knots` where rocks crowd, `knotKm` in radius, which `knotShare` of the rocks
--   are in; `veins` that string rocks from knot to knot, with `veinShare` of them; `laneM`, the radius of
--   the way swept free of rocks from the middle out;
-- - `trail`: how long the dust the moon left along its orbit is, in kilometres.
-- Design: doc/script/dense-places.md

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition

---A chance in a system a realm holds, and in a wild one.
---@param claimed number
---@param wild number
local function chance(claimed, wild)
    return { type = Rule.Chance, value = claimed, condition = { type = Condition.Context, key = "claimed", ranges = {
        { min = 0.5, chance = claimed },
        { max = 0.5, chance = wild },
    } } }
end

return {
    mine = { type = Rule.Fixed, value = true },
    den = { type = Rule.Fixed, value = true },
    loose = {
        count = { type = Rule.Count, min = 36, max = 52 },
        minM = { type = Rule.Fixed, value = 15 },
        maxM = { type = Rule.Fixed, value = 250 },
        power = { type = Rule.Fixed, value = 2.2 },
        radiusKm = { type = Rule.Range, min = 14, max = 18 },
        thickKm = { type = Rule.Range, min = 4, max = 6 },
    },
    first = chance(0.95, 0.35),
    second = chance(0.35, 0.12),
    third = chance(0.12, 0.03),
    distanceKm = { type = Rule.Range, min = 1000, max = 3000 },
    aside = { type = Rule.Range, min = 15, max = 55 },
    radii = { type = Rule.Range, min = 3.4, max = 4.6 },
    heightRadii = { type = Rule.Range, min = 1.0, max = 1.7 },
    field = {
        count = { type = Rule.Fixed, value = 5500 },
        minM = { type = Rule.Fixed, value = 12 },
        maxM = { type = Rule.Fixed, value = 260 },
        power = { type = Rule.Fixed, value = 3 },
        radiusKm = { type = Rule.Range, min = 36, max = 42 },
        thickKm = { type = Rule.Range, min = 9, max = 11 },
        hills = { type = Rule.Count, min = 16, max = 24 },
        hillM = { type = Rule.Fixed, value = { 300, 850 } },
        knots = { type = Rule.Count, min = 4, max = 6 },
        knotKm = { type = Rule.Range, min = 3.6, max = 4.4 },
        knotShare = { type = Rule.Fixed, value = 0.45 },
        veins = { type = Rule.Count, min = 4, max = 6 },
        veinShare = { type = Rule.Fixed, value = 0.25 },
        laneM = { type = Rule.Fixed, value = 750 },
    },
    trail = { type = Rule.Range, min = 3200, max = 4800 },
}

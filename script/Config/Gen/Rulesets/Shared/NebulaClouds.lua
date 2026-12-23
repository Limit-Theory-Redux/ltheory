-- Where local dust clouds gather in a star system (`NebulaCloudSystem:populate`), each rule drawn with
-- the planet's or belt's own RNG (`RuleEvaluator`, the planet's type in the context as `planetType`), so
-- the same seed gives the same clouds in every run.
--
-- A planet clears the dust near it, so no cloud sits round a planet. Dust stays, or is made anew, at:
--
-- Its Lagrange points L4 and L5, 60 degrees ahead of it and behind it on its orbit, where dust can
-- stay for good (the Kordylewski clouds of the Earth-Moon system, the Trojan swarms of Jupiter):
-- - `trojan`: whether the planet has trojan clouds (a chance by its type: a giant's L4 and L5 hold
--   the most, a small hot world's the least);
-- - `points`: which of its points hold one ("L4", "L5" or "both");
-- - `size`: a cloud's size, in the planet's radii;
-- - `stretch`: how much longer it is along the orbit than across it;
-- - `trail`: how far the star's light has drawn it out into a comet-like trail (0 a cigar .. 1).
--
-- Behind it on its orbit, where a small planet holds drifting dust in step with it (the cloud that
-- trails the Earth in its ring of dust). A giant throws that dust out instead:
-- - `wake`: whether the planet has one, by its type;
-- - `wakeAngle`: how far behind the planet, in degrees round what it orbits;
-- - `wakeSize`: its size, in the planet's radii.
--
-- A star's belts, where asteroids meet now and then and leave a trail of fresh dust (P/2010 A2):
-- - `collisions`: how many a belt has;
-- - `collisionSize`: a trail's size in kilometres (P/2010 A2's grew to about a million).
-- Design: doc/script/nebula-clouds.md

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition
local T = Enums.Gen.PlanetTypes

---A chance by planet type: the types named, every other at `other`.
---@param byType table<string, number>
---@param other number
local function chanceByType(byType, other)
    local types = {}
    for _, t in pairs(T) do types[t] = { chance = byType[t] or other } end
    return { type = Rule.Chance, value = other, condition = { type = Condition.PlanetType, types = types } }
end

return {
    trojan = chanceByType({ [T.GasGiant] = 0.75, [T.Icy] = 0.5, [T.Rocky] = 0.4, [T.Desert] = 0.35 }, 0.3),
    points = {
        type = Rule.Weighted,
        values = {
            { value = "L4", weight = 0.3 },
            { value = "L5", weight = 0.3 },
            { value = "both", weight = 0.4 },
        },
    },
    size = { type = Rule.Range, min = 14, max = 30 },
    stretch = { type = Rule.Range, min = 1.6, max = 2.6 },
    trail = {
        type = Rule.Weighted,
        values = {
            { value = 0, weight = 0.65 },
            { value = 0.6, weight = 0.35 },
        },
    },
    wake = chanceByType({ [T.GasGiant] = 0, [T.Icy] = 0.35, [T.Rocky] = 0.35, [T.Desert] = 0.3 }, 0.25),
    wakeAngle = { type = Rule.Range, min = 14, max = 24 },
    wakeSize = { type = Rule.Range, min = 12, max = 22 },
    collisions = { type = Rule.Count, min = 1, max = 4 },
    collisionSize = { type = Rule.Range, min = 3e5, max = 9e5 },
}

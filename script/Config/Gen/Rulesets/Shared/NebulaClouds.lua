-- Where local dust clouds gather in a star system (`NebulaCloudSystem:populate`), each rule drawn with
-- the planet's own RNG (`RuleEvaluator`, the planet's type in the context as `planetType`), so the
-- same seed gives the same clouds in every run.
--
-- A planet clears the gas near it: what stays gathers at its Lagrange points L4 and L5, 60 degrees
-- ahead of it and behind it on its orbit, where gas and dust can stay for good (the Kordylewski
-- clouds of the Earth-Moon system, the Trojan swarms of Jupiter). A trojan cloud orbits with its
-- planet and is drawn out along the orbit.
--
-- - `trojan`: whether the planet has trojan clouds (a chance by its type: a giant's L4 and L5 hold
--   the most, a small hot world's the least);
-- - `points`: which of its points hold one ("L4", "L5" or "both");
-- - `size`: a cloud's radius, in the planet's radii;
-- - `stretch`: how much longer it is along the orbit than across it.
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
}

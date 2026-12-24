-- What an asteroid base has outside its cut (`AsteroidBaseHulls`; doc/script/asteroid-bases.md), each rule drawn
-- by `RuleEvaluator`. Lengths are shares of the rock's radius, but for the clasp's: kit units (a base's
-- `kitUnitM` metres).

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end

return {
    -- A station's body (`StationBodies`) as massive as the rock's end it breaks out of, half of it still in the rock.
    -- `size`: its radius; `root`: how much of its length is buried; `lean`: how far it follows the ground there instead
    -- of the rock's own axis; `claws`: the braces that hold it, `reach` past its flanks (shares of its own radius).
    grown = {
        size = range(0.85, 1.15), root = range(0.42, 0.56), lean = range(0.1, 0.5), claws = count(5, 9),
        reach = range(0.08, 0.16), berths = count(2, 4),
    },
    -- The same at both ends of the rock's axis, one longer than the other by `second`.
    threaded = {
        size = range(0.7, 0.9), root = range(0.42, 0.54), lean = range(0, 0.25), claws = count(5, 8),
        reach = range(0.08, 0.14), berths = count(1, 3), second = range(0.7, 0.9),
    },
    -- A broad body with the rock in its middle: arms out of the rock all round, or a crescent that holds it between its
    -- horns. `size`: how far it reaches past the rock across it; `tilt` off the plane the rock is slimmest in.
    held = {
        size = range(1.35, 1.65), tilt = range(-0.25, 0.25), claws = count(0, 0), reach = range(0.1, 0.1),
        berths = count(3, 5),
    },
    -- A band round the rock's waist that grips it with claws, works let into it and pads for ships on it.
    clasped = {
        half = range(4.6, 6.2), high = range(2.8, 3.8), claws = count(8, 13), reach = range(2.6, 4.4),
        works = count(6, 10), berths = count(2, 4), bands = weighted({ { 1, 1 }, { 2, 1 } }),
    },
    -- The `kinds` each form builds outside, by weight, and the `other` one it builds where the rock has no place for
    -- that. The body and the rock must read as one thing: a body that only stands on the rock looks like a building on
    -- a hill, so only shapes that point away from it or hold it are here.
    suits = {
        industrial = { kinds = { held = 3, clasped = 3 }, other = "clasped" },
        crystalline = { kinds = { grown = 3, threaded = 2, held = 2 }, other = "grown" },
        organic = { kinds = { held = 3, clasped = 2 }, other = "clasped" },
        ancient = { kinds = { held = 3, clasped = 2 }, other = "clasped" },
    },
    -- The bodies (`StationBodies`' families) each form builds them with: out of the rock's `ends`, `round` it.
    families = {
        industrial = { round = { Crescent = 1 } },
        crystalline = { ends = { Shards = 1 }, round = { Crescent = 1 } },
        organic = { round = { Crescent = 1 } },
        ancient = { round = { Star = 2, Crescent = 1 } },
    },
    -- Which of a body's axes is its length.
    lengths = { Spindle = "z", Monolith = "z", Shards = "z", Saucer = "z", Bloom = "y", Stack = "y", Spine = "y",
        Works = "y", Rig = "y", Crescent = "z", Star = "z" },
    -- How much of its length is buried, of a body whose middle must stand clear of the ground.
    roots = { Bloom = range(0.46, 0.54), Shards = range(0.26, 0.38) },
    -- Bodies that stand head first: a bloom's petals hold the rock, its root with the berths leads away from it.
    headFirst = { Bloom = true },
    -- How large its surface's detail is beside a free station's: only a part of a base.
    detail = 1.5,
}

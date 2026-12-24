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
        size = range(1.25, 1.55), tilt = range(-0.25, 0.25), claws = count(0, 0), reach = range(0.1, 0.1),
        berths = count(3, 5),
    },
    -- One long body over the gap between two humps of the rock, an end buried in each: at least `gap` over the ground
    -- between them, `out` further out than the straight line.
    bridged = {
        root = range(0.12, 0.2), claws = count(4, 6), reach = range(0.12, 0.22), berths = count(2, 4),
        gap = range(0.1, 0.1), out = range(-0.09, -0.03),
    },
    -- A band round the rock's waist that grips it with claws, works let into it and pads for ships on it.
    clasped = {
        half = range(3.8, 5.4), high = range(2.2, 3.2), claws = count(8, 13), reach = range(2.6, 4.4),
        works = count(6, 10), berths = count(2, 4), bands = weighted({ { 1, 3 }, { 2, 1 } }),
    },
    -- The bodies each form builds with (`StationBodies`' families), by where they are: out of one end, `through` the
    -- rock's both ends (as out of one where not given), `over` a gap, `round` the rock. A tower stands only in a pair,
    -- the rock between them: a single one would look like a building on a hill.
    families = {
        industrial = {
            ends = { Stack = 3, Works = 2, Rig = 1 }, over = { Stack = 2, Works = 2, Spine = 2 },
            round = { Star = 3, Crescent = 2 },
        },
        crystalline = {
            ends = { Shards = 1 }, over = { Stack = 2, Spine = 2 }, round = { Crescent = 3, Star = 1 },
        },
        organic = {
            ends = { Bloom = 1 }, over = { Stack = 2, Spine = 2 }, round = { Crescent = 2, Star = 2 },
        },
        ancient = {
            ends = { Stack = 3, Works = 1 }, through = { Monolith = 3, Stack = 1 }, over = { Stack = 3, Works = 1 },
            round = { Crescent = 1, Star = 2 },
        },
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

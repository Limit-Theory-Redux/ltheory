-- What an asteroid base has outside its cut (`AsteroidBaseHulls`; doc/script/asteroid-bases.md), each rule drawn
-- by `RuleEvaluator`. Lengths are shares of the rock's radius, but for the clasp's: kit units (a base's
-- `kitUnitM` metres).

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function fixed(value) return { type = Rule.Fixed, value = value } end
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
    -- A broad body with the rock in its middle: a crescent that holds it between its horns. `grip`: how wide its inner
    -- side is beside the rock there (below 1 it bites in); `least`: how far it reaches past the rock at the least;
    -- `tilt` off the plane the rock is slimmest in.
    held = {
        grip = range(0.84, 0.95), least = range(1.04, 1.12), tilt = range(-0.25, 0.25), claws = count(0, 0),
        reach = range(0.1, 0.1), berths = count(3, 5),
    },
    -- A band round the rock's waist that grips it with claws, works let into it and pads for ships on it.
    clasped = {
        half = range(4.6, 6.2), high = range(2.8, 3.8), claws = count(8, 13), reach = range(2.6, 4.4),
        works = count(6, 10), berths = count(2, 4), bands = weighted({ { 1, 1 }, { 2, 1 } }),
    },
    -- A wheel round the rock on struts rooted in it (`Bases/Halo`): half its `wide` and `high`, how far its inner side
    -- stays off the rock (`off`), the rings turning beside it for their crews' weight, how high each is, its quarters
    -- (`pods`) and the weight at its rim (g).
    ringed = {
        wide = range(1.9, 3), high = range(1.2, 1.9), off = range(0.6, 1.8), struts = count(5, 9),
        turning = weighted({ { 1, 2 }, { 2, 1 } }), tall = range(1, 1.5), pods = count(7, 15),
        gravity = range(0.35, 0.9), works = count(5, 8), berths = count(3, 5),
    },
    -- The kinds each form builds outside, by weight. Where the rock has no place for one, the others are tried. The
    -- body and the rock must read as one thing: a body that only stands on the rock looks like a building on a hill, so
    -- only shapes that point away from it or hold it are here. A crescent of straight plates with its spires is a
    -- sailing ship: only the organic form, whose scales make it a claw, holds a rock in one.
    suits = {
        industrial = { ringed = 3, clasped = 3 },
        crystalline = { grown = 3, ringed = 3, threaded = 2 },
        organic = { held = 3, ringed = 2, clasped = 2 },
        ancient = { ringed = 3, clasped = 3 },
    },
    -- The bodies (`StationBodies`' families) each form that has such a kind builds it with: out of the rock's
    -- `ends`, `round` it.
    families = {
        crystalline = { ends = { Druse = 1 } },
        organic = { round = { Crescent = 1 } },
    },
    -- What a body has only here, over its family's settings: a crescent that holds a rock has `talons` that reach over
    -- it from either side of the arc (pairs of them, how far in and how high) in place of its towers.
    own = {
        Crescent = {
            talons = count(4, 7), talonIn = range(0.3, 0.42), talonHigh = range(0.3, 0.46), inner = fixed(0),
            girth = range(0.14, 0.2),
        },
    },
    -- Which of a body's axes is its length.
    lengths = { Spindle = "z", Monolith = "z", Druse = "z", Saucer = "z", Bloom = "y", Stack = "y", Spine = "y",
        Works = "y", Rig = "y", Crescent = "z", Star = "z" },
    -- How much of its length is buried, of a body whose middle must stand clear of the ground.
    roots = { Bloom = range(0.46, 0.54) },
    -- How far over the ground the heart stands of a body that grows from one (its own radius): crystals break out of
    -- the rock there, they do not stand on it.
    hearts = { Druse = range(-0.02, 0.06) },
    -- Bodies that stand head first: a bloom's petals hold the rock, its root with the berths leads away from it.
    headFirst = { Bloom = true },
    -- How large its surface's detail is beside a free station's: only a part of a base.
    detail = 1.5,
}

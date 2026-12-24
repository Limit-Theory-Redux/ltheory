-- The rules jump gates are built by (`GateBodies`): which families of form a style's gates are drawn from and what
-- each may look like. Read by `RuleEvaluator`, as the other generation rules are. Sizes are in mouth radii.

local Rule = Enums.Gen.Rule

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
local function weighted(pairsOf)
    local values = {}
    for i, v in ipairs(pairsOf) do values[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = values }
end

return {
    -- The mouth's radius in the metres a gate's detail is made for, by its size (1..3): the larger ones have larger
    -- plates, not as many more of them.
    detailM = { 268, 274, 280 },
    -- How often each family is built, and how much more or less a style's form likes it.
    families = {
        -- One heavy ring, housings clamped over it; `outer` a second ring behind it.
        Halo = {
            thick = range(0.18, 0.36), deep = range(0.18, 0.42), clamps = count(3, 9), clampDeep = range(1.3, 2.1),
            clampWide = range(0.07, 0.15), outer = weighted({ { 0, 2 }, { 0.2, 1 }, { 0.34, 1 } }),
            fins = chance(0.5),
        },
        -- Blades out of a ring, reaching forward round the way in and back behind it.
        Crown = {
            thick = range(0.09, 0.15), deep = range(0.1, 0.18),
            blades = weighted({ { 3, 1 }, { 5, 2 }, { 6, 2 }, { 8, 1 } }),
            reach = range(0.9, 1.7), back = range(0.4, 1), flare = range(0.15, 0.5), twist = range(-0.5, 0.5),
            wide = range(0.16, 0.28), other = range(0.5, 1),
        },
        -- Crescents sweeping round the mouth, each closing in on the next, like an iris.
        Iris = {
            thick = range(0.05, 0.08), deep = range(0.07, 0.12), arcs = weighted({ { 2, 2 }, { 3, 3 }, { 4, 1 } }),
            span = range(1.05, 1.5), open = range(0.18, 0.5), wide = range(0.14, 0.26), high = range(0.1, 0.2),
            lean = range(-0.35, 0.35),
        },
        -- A frame of straight beams, a tower at each corner, buttressed behind; `second` a frame stepped back.
        Frame = {
            sides = weighted({ { 3, 1 }, { 4, 2 }, { 6, 2 }, { 8, 1 } }), thick = range(0.17, 0.3),
            deep = range(0.14, 0.28), corner = range(1.25, 1.7), towers = range(0.25, 0.6),
            second = weighted({ { 0, 1 }, { 0.16, 1 }, { 0.3, 1 } }), turned = chance(0.5), buttress = chance(0.6),
        },
        -- Rings one behind another, spars along them: a gun barrel to fly down.
        Gallery = {
            rings = count(2, 4), apart = range(0.3, 0.5), widen = range(0, 0.14), thick = range(0.09, 0.16),
            deep = range(0.08, 0.13), spars = weighted({ { 3, 1 }, { 4, 2 }, { 6, 2 } }), sparWide = range(0.05, 0.11),
            forward = range(0.1, 0.5),
        },
    },
    likes = {
        industrial = { Halo = 2, Crown = 0.3, Iris = 0.2, Frame = 3, Gallery = 3 },
        crystalline = { Halo = 0.7, Crown = 3, Iris = 3, Frame = 0.7, Gallery = 0.7 },
        organic = { Halo = 1.2, Crown = 3, Iris = 3, Frame = 0, Gallery = 0.5 },
        ancient = { Halo = 2, Crown = 0.6, Iris = 0.3, Frame = 5, Gallery = 1 },
    },
    -- What every gate has: its control tower, the plant behind it, its beacons along the way in.
    common = {
        tower = range(0.16, 0.3), towerWide = range(0.06, 0.1), plants = count(2, 5), plantLong = range(0.3, 0.6),
        vanes = chance(0.6), beacons = count(2, 3), beacon = weighted({ { "arc", 2 }, { "blade", 1 } }),
        beaconSpan = range(0.3, 0.6), emitters = weighted({ { 12, 1 }, { 18, 2 }, { 24, 2 } }),
    },
}

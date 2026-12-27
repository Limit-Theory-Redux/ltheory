-- The numbers the signs of a faction's emblem are built with (`StandardEmblems`): for each way of building a sign
-- (`Shared/Generation/Emblems/*Signs`) the ranges and choices its numbers are drawn from. Lengths are in units of the
-- emblem's half height, angles in radians.
-- Design: doc/script/emblems.md

local Rule = Enums.Gen.Rule

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end

---One of `list`'s entries, { value, weight } each.
local function pick(list)
    local values = {}
    for i, entry in ipairs(list) do values[i] = { value = entry[1], weight = entry[2] } end
    return { type = Rule.Weighted, values = values }
end

---As many draws of `of` as `many` gives.
local function several(many, of) return { many = many, of = of } end

-- A sign's middle: a small form, or one with rings and rays only.
local function eye(kinds)
    return { kind = pick(kinds or { { "disc", 2 }, { "ring", 2 }, { "diamond", 2 }, { "drop", 1 }, { "split", 2 } }),
        size = range(0.12, 0.24) }
end

return {
    -- The sky ------------------------------------------------------------------
    sun = {
        core = range(0.2, 0.42), gap = range(0.06, 0.14), short = range(0.55, 0.8), reach = range(0.78, 0.94),
        -- Rays of several lengths, where their number allows it.
        thirds = pick { { 1, 1 }, { 3, 2 } }, halves = pick { { 1, 1 }, { 2, 2 } },
        eye = pick { { "full", 3 }, { "ring", 2 }, { "bands", 1 }, { "dot", 1 } },
        belly = range(0, 0.6), wide = range(0.55, 1),
    },
    redDwarf = {
        core = range(0.18, 0.34), rings = count(1, 2), first = range(0.48, 0.6), thick = range(0.12, 0.24),
        parts = pick { { 0, 1 }, { 3, 1 }, { 5, 2 }, { 6, 1 }, { 7, 2 }, { 8, 2 } }, cut = range(0.04, 0.1),
        turn = count(0, 1), eye = pick { { "full", 3 }, { "ring", 1 } },
    },
    giant = {
        size = range(0.62, 0.8), bands = count(2, 5), from = range(-0.1, 0.35), grow = range(1.15, 1.6),
        lean = pick { { 0, 3 }, { 1, 1 }, { -1, 1 } }, curve = range(0, 0.3), flaring = chance(0.3), flares = count(9,
            14),
    },
    binary = {
        a = range(0.34, 0.54), ratio = range(0.45, 0.95), turn = range(0, 6.25), near = range(0.55, 1.05),
        orbit = range(0, 0.08), breaks = count(0, 3), one = pick { { "full", 3 }, { "ring", 1 }, { "bands", 1 } },
        two = pick { { "full", 2 }, { "ring", 2 } },
    },
    neutron = {
        lean = range(-1, 1), wide = range(0.08, 0.22), core = range(0.13, 0.24), rings = count(1, 3),
        first = range(0.36, 0.46), step = range(0.17, 0.24), open = range(0, 1.1),
    },
    blackHole = {
        hole = range(0.34, 0.56), thick = range(0.1, 0.24), disk = range(0.07, 0.17), reach = range(0.82, 0.95),
        lean = range(-0.7, 0.7), over = count(0, 2), under = count(0, 2), span = range(0.7, 1.3),
    },
    gasGiant = {
        size = range(0.36, 0.54), wide = range(0.8, 0.92), flat = range(0.16, 0.34), lean = range(-0.7, 0.7),
        rings = count(1, 2), bands = count(0, 3), moons = count(0, 2), at = range(0, 3),
    },
    belt = {
        core = range(0.2, 0.36), eye = pick { { "full", 2 }, { "ring", 1 }, { "bands", 1 } }, full = chance(0.6),
        from = range(0, 6.25),
        rocks = several(count(7, 13), { size = range(0, 1), out = range(0.62, 0.8), edge = several(count(5, 7),
            range(0.68, 1)) }),
    },
    moon = {
        size = range(0.4, 0.54), moon = range(0.12, 0.22), at = range(0, 6.25), orbit = range(0.72, 0.8),
        opened = chance(0.4), open = range(1, 2.4),
        craters = several(count(3, 6), { turn = range(0, 6.25), out = range(0.1, 0.7), size = range(0.1, 0.26) }),
    },
    haze = {
        many = count(2, 4), waves = range(3, 6.5), tall = range(0.06, 0.17), turn = range(0, 3.1), thick = range(0.06,
            0.1),
        stars = count(0, 3), lean = range(-0.6, 0.6), at = range(0, 6.25),
    },
    orbits = {
        tilt = range(-0.9, 0.9), flat = range(0.3, 0.62), many = count(2, 3), first = range(0.42, 0.54),
        thick = range(0.04, 0.065), sun = range(0.14, 0.24), at = several(3, range(0, 6.25)),
        size = several(3, range(0.06, 0.13)), cross = chance(0.3),
        core = pick { { "disc", 2 }, { "ring", 1 }, { "split", 1 } },
    },
    corona = {
        many = count(6, 11), step = pick { { 2, 2 }, { 3, 2 }, { 4, 1 } }, long = several(4, range(0.25, 1)),
        rim = range(0.4, 0.52), thick = range(0.06, 0.12), fine = range(0.028, 0.05),
        core = pick { { "none", 2 }, { "disc", 2 }, { "diamond", 1 }, { "split", 1 } },
    },
    comet = {
        way = range(0.4, 1.15), left = chance(0.5), head = range(0.2, 0.32), tails = count(2, 4),
        long = several(4, range(0.8, 1.45)), bend = range(-0.4, 0.4), hollow = chance(0.35), halo = chance(0.4),
        stars = count(0, 3),
    },
    gate = {
        many = count(3, 5), fall = range(0.62, 0.76), dx = range(-0.2, 0.2), dy = range(-0.24, 0.24),
        thick = range(0.09, 0.15), broken = pick { { 0, 2 }, { 5, 1 }, { 7, 1 }, { 9, 1 } }, turn = range(0, 1),
        eye = range(0.06, 0.12),
    },
    inline = {
        worlds = several(count(3, 5), { size = range(0.09, 0.3), kind = pick { { "disc", 3 }, { "ring", 2 },
            { "split", 1 } } }),
        ringed = count(1, 5), gap = range(0.05, 0.1), beside = pick { { "none", 1 }, { "side", 2 }, { "beam", 2 } },
        tilt = range(-0.35, 0.35), lie = range(0.6, 1.3), left = chance(0.5),
    },

    -- How they rule ------------------------------------------------------------
    wings = {
        many = count(3, 6), from = range(0, 0.4), to = range(1.35, 2.3), long = range(0.66, 0.95), fall = range(0.76,
            1.06),
        wide = range(0.065, 0.12), kink = range(-0.12, 0.16), belly = range(0.35, 0.75), up = range(0, 0.95),
        down = range(0, 0.8), off = range(0.06, 0.2), eye = eye(),
    },
    chevrons = {
        many = count(2, 4), slope = range(0.35, 1.25), wide = range(0.5, 0.85), fall = range(0.66, 1.05),
        thick = range(0.13, 0.24), gap = range(0.05, 0.12), slitted = chance(0.45), slit = range(0.03, 0.09),
        down = chance(0.5), top = pick { { "eye", 3 }, { "none", 1 }, { "wide", 2 } }, eye = eye(),
    },
    scrolls = {
        many = pick { { 5, 3 }, { 6, 2 }, { 7, 3 }, { 8, 2 } },
        arms = several(count(1, 2), { from = range(0.2, 0.46), turn = range(0, 1), long = range(0.5, 0.85),
            curl = range(1.4, 4.2), inward = chance(0.5), dot = chance(0.4) }),
        thick = range(0.075, 0.125), spear = range(0, 0.95), eye = eye { { "disc", 2 }, { "ring", 2 } },
        pearl = pick { { "none", 2 }, { "tip", 1 }, { "between", 2 } },
    },
    halo = {
        rings = several(count(2, 3), { gap = range(0.15, 1.1), thick = range(0.07, 0.16),
            at = pick { { "up", 2 }, { "down", 2 }, { "side", 2 }, { "none", 1 } } }),
        eye = eye(), dots = chance(0.6), pins = pick { { "none", 2 }, { "up", 1 }, { "down", 1 }, { "both", 1 } },
    },
    plate = {
        sides = pick { { 4, 3 }, { 6, 1 }, { 8, 2 } }, turned = chance(0.5), nest = count(1, 2), thick = range(0.14,
            0.24),
        notch = range(0.08, 0.24), at = pick { { "up", 2 }, { "down", 2 }, { "sides", 2 }, { "slant", 3 } },
        step = range(0, 0.3), eye = eye(), bars = count(0, 2), corner = range(0.05, 0.3),
    },
    net = {
        many = pick { { 5, 2 }, { 6, 2 }, { 7, 2 }, { 8, 1 } }, at = range(0.6, 0.74), node = range(0.1, 0.16),
        thick = range(0.05, 0.085), round = several(5, chance(0.55)), spoke = several(5, chance(0.5)), big = count(0,
            4),
        joined = count(0, 3), eye = eye(), hollow = chance(0.4),
    },
    stack = {
        parts = several(count(3, 5), { size = range(0.18, 0.5),
            kind = pick { { "disc", 2 }, { "ring", 2 }, { "bar", 2 }, { "up", 3 }, { "arch", 2 }, { "diamond", 2 },
                { "down", 2 } } }),
        thick = range(0.1, 0.15), gap = range(0.05, 0.1), side = pick { { "none", 2 }, { "arc", 2 }, { "dots", 1 } },
    },
    lens = {
        fat = range(0.32, 0.6), thick = range(0.08, 0.15), eye = eye { { "diamond", 2 }, { "none", 1 } },
        outer = count(0, 2), rays = count(0, 3), spread = range(0.3, 0.55),
    },
    iris = {
        many = pick { { 5, 2 }, { 7, 3 }, { 9, 2 } }, turn = range(0.7, 1.7), from = range(0.26, 0.4),
            wide = range(0.13, 0.24),
        out = range(0.8, 0.9), left = chance(0.5), eye = eye { { "disc", 2 }, { "ring", 2 }, { "split", 2 } },
            rim = chance(0.3),
    },
    links = {
        many = pick { { 5, 2 }, { 7, 2 } }, size = range(0.3, 0.37), wide = range(0.075, 0.12), at = range(0.46, 0.56),
        heart = pick { { "none", 1 }, { "dot", 2 }, { "ring", 1 } }, turn = count(0, 1),
    },
    bars = {
        many = count(2, 4), heights = several(4, range(0.35, 1)), feet = several(4, range(0, 0.4)),
            slant = range(-0.6, 0.6),
        gap = range(0.05, 0.1), join = count(0, 2), round = chance(0.3),
    },

    -- Their world --------------------------------------------------------------
    tide = {
        rows = count(2, 3), rings = count(2, 3), wide = range(0.34, 0.56), foam = count(0, 3), at = range(-0.5, 0.5),
        top = range(0.1, 0.4),
    },
    frost = {
        arms = pick { { 6, 3 }, { 8, 1 } }, twigs = count(1, 3), first = range(0.28, 0.42), long = range(0.18, 0.34),
        lean = range(0.6, 1.05), heart = range(0.1, 0.22), hollow = chance(0.5), tip = pick { { "dot", 1 }, { "flat",
            2 } },
    },
    flame = {
        tongues = count(1, 3), wave = range(0.08, 0.2), speed = range(2.6, 4.4), wide = range(0.2, 0.3),
            fall = range(0.55, 0.8),
        heart = pick { { "drop", 2 }, { "none", 1 }, { "eye", 1 } }, left = chance(0.5),
    },
    dunes = {
        many = count(2, 4), high = range(0.1, 0.24), waves = range(1.6, 3.2), turn = range(0, 6.2), step = range(0.2,
            0.3),
        sun = range(0.18, 0.32), at = range(-0.4, 0.4), up = range(0.25, 0.5), rays = chance(0.5),
    },
    bloom = {
        many = pick { { 5, 2 }, { 7, 3 }, { 9, 1 } }, wide = range(0.24, 0.4), bend = range(0.6, 1.2),
        tip = pick { { "pointed", 1 }, { "round", 2 } }, inner = pick { { "vein", 2 }, { "none", 2 } },
        heart = range(0.13, 0.24), double = chance(0.5), ring = chance(0.4),
    },
    crystals = {
        many = count(3, 6), spread = range(0.26, 0.42), wide = range(0.13, 0.22), belly = range(0.6, 0.8),
        size = several(6, range(0.7, 1.2)), base = chance(0.5),
    },
    shards = {
        sides = pick { { 5, 2 }, { 6, 2 }, { 7, 1 }, { 8, 2 } }, tall = range(0.72, 1.1),
        cuts = several(count(2, 4), { turn = range(0.2, 1.45), off = range(-0.45, 0.5) }), gap = range(0.05, 0.09),
        hole = pick { { "none", 2 }, { "disc", 1 }, { "diamond", 2 } }, size = range(0.12, 0.22), drop = range(-0.2,
            0.2),
    },
    frond = {
        pairs = count(2, 4), wide = range(0.13, 0.24), long = range(0.55, 0.8), open = range(0.5, 1.25),
            fall = range(0.7, 0.95),
        top = range(0.4, 0.65), round = chance(0.5), vein = chance(0.4), dots = chance(0.35), step = range(0.24, 0.34),
    },
    spores = {
        middle = range(0.2, 0.36), hollow = chance(0.5),
        around = several(count(3, 6), { turn = range(0.1, 3), out = range(0.42, 0.82), size = range(0.07, 0.21),
            open = chance(0.45), linked = chance(0.4) }),
    },
}

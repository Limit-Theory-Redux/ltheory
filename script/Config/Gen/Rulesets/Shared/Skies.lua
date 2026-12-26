-- What the sky of a star system looks like (`SkyShape`), each rule drawn with the system's own seed
-- (`RuleEvaluator`), so the same system has the same sky in every run.
--
-- A sky is banks of gas and dust far round the system, lit by young stars standing in them
-- (include/sky_nebula). It keeps to one family of colours and leaves most of itself dark, but not
-- black: it is the quiet ground that ships, clouds and storms are seen before.
-- Lengths are in the sky's own unit: a bank lies about 1 to 1.5 away.
--
-- - `kind`: `open` space with little but stars, the usual one; thin veils over a `quiet` sky; `dark` clouds
--   before a faint glow; `glowing` gas lit up by its stars; blue `dust` that only throws their light on; the
--   torn shell of a `remnant`. `kinds` gives
--   each one's numbers:
--   `banks` how many; `size` a bank's radius, the first one's, `lesser` the others' share of it; `away` how
--   far off they lie; `flat` how flattened they are (0..1); `band`: they lie along one circle round the sky;
--   `stars` how many light it; `hollow` how far a star's light is strong, a share of its bank's radius, and
--   `clear` how far it has cleared that of gas (0..1); `near`: how far on this side of a bank's middle its
--   star stands, a share of its radius; `shine` how bright a star is; `ionizing` how much of that lights up
--   the gas itself; `contrast` how strongly the gas's density varies; `threads` how much it is drawn into
--   threads (0..1); `dust` how much of it there is; `glow` how bright the gas is; `scatter` how much light
--   the dust throws on; `far` how bright the band of far stars behind it all is, `wide` how wide it is and
--   `lanes` how much dust lies in it; `strength` how bright the whole sky is; `floor` the light that lies over
--   all of it, in its own deep colour, so that its darkest parts are not black.
-- - `colours`: which of `palettes` it is in (`kinds` may weigh them its own way): `hot` gas near a star,
--   `body` further off, `edge` where the light runs out, `star` its stars' light, `back` the light behind
--   it all (linear).

local Rule = Enums.Gen.Rule

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

return {
    kind = weighted({ { "open", 0.45 }, { "quiet", 0.2 }, { "dark", 0.12 }, { "glowing", 0.12 }, { "dust", 0.07 },
        { "remnant", 0.04 } }),
    kinds = {
        glowing = {
            banks = count(2, 3), size = range(1.0, 1.45), lesser = range(0.6, 0.9), away = range(1.25, 1.55),
            flat = range(0.45, 0.78), band = chance(0.35), stars = count(2, 4), hollow = range(0.24, 0.42),
            near = range(0.2, 0.5), shine = range(1.0, 1.7), ionizing = range(2.6, 4.0),
            contrast = range(3.4, 4.6), threads = range(0.5, 0.9), dust = range(0.5, 0.95), glow = range(1.8, 2.6),
            scatter = range(0.3, 0.6), far = range(0.08, 0.2), clear = range(0.9, 1.0),
            wide = range(0.6, 1.3), lanes = range(1.0, 3.0),
            strength = range(0.45, 0.75), floor = range(0.11, 0.16),
            colours = weighted({ { "ember", 3 }, { "gold", 2 }, { "crimson", 2 }, { "magenta", 2 }, { "violet", 1 },
                { "teal", 1 }, { "azure", 1 } }),
        },
        dust = {
            banks = count(2, 3), size = range(0.9, 1.3), lesser = range(0.6, 0.9), away = range(1.2, 1.5),
            flat = range(0.4, 0.75), band = chance(0.3), stars = count(2, 4), hollow = range(0.2, 0.34),
            near = range(0.35, 0.65), shine = range(1.0, 1.7), ionizing = range(0.02, 0.12),
            contrast = range(3.0, 4.2), threads = range(0.7, 1.0), dust = range(0.6, 1.0), glow = range(0.6, 1.0),
            scatter = range(1.8, 2.8), far = range(0.06, 0.15), clear = range(0.0, 0.3),
            wide = range(0.6, 1.3), lanes = range(1.0, 3.0),
            strength = range(0.42, 0.68), floor = range(0.12, 0.18),
            colours = weighted({ { "azure", 5 }, { "steel", 2 }, { "teal", 1 }, { "violet", 1 }, { "sand", 1 } }),
        },
        dark = {
            banks = count(3, 4), size = range(0.95, 1.3), lesser = range(0.7, 0.95), away = range(1.1, 1.5),
            flat = range(0.45, 0.8), band = chance(0.75), stars = count(1, 2), hollow = range(0.2, 0.34),
            near = range(-0.1, 0.3), shine = range(1.2, 2.0), ionizing = range(2.0, 3.2),
            contrast = range(4.0, 5.2), threads = range(0.4, 0.8), dust = range(0.7, 1.2), glow = range(1.8, 2.6),
            scatter = range(0.5, 0.9), far = range(0.7, 1.2), clear = range(0.7, 1.0),
            wide = range(0.7, 1.6), lanes = range(0.0, 2.0),
            strength = range(0.55, 0.85), floor = range(0.075, 0.1),
            colours = weighted({ { "ember", 2 }, { "gold", 3 }, { "sand", 2 }, { "crimson", 2 },
                { "steel", 1 }, { "teal", 1 },
                { "magenta", 1 } }),
        },
        remnant = {
            banks = count(1, 2), size = range(0.75, 0.95), lesser = range(0.5, 0.7), away = range(1.3, 1.5),
            flat = range(0.0, 0.25), band = chance(0), stars = count(1, 1), hollow = range(0.62, 0.78),
            near = range(-0.08, 0.08), shine = range(1.6, 2.4), ionizing = range(4.0, 6.0),
            contrast = range(4.4, 5.6), threads = range(0.95, 1.0), dust = range(0.2, 0.4), glow = range(2.6, 3.8),
            scatter = range(0.1, 0.3), far = range(0.06, 0.15), clear = range(0.95, 1.0),
            wide = range(0.5, 1.2), lanes = range(1.0, 3.0),
            strength = range(0.4, 0.65), floor = range(0.09, 0.14),
            colours = weighted({ { "teal", 3 }, { "azure", 2 }, { "crimson", 2 }, { "violet", 1 }, { "gold", 1 } }),
        },
        open = {
            banks = count(1, 2), size = range(0.22, 0.6), lesser = range(0.5, 0.9), away = range(1.3, 1.6),
            flat = range(0.2, 0.7), band = chance(0.25), stars = count(1, 1), hollow = range(0.25, 0.4),
            near = range(0.1, 0.4), shine = range(0.8, 1.4), ionizing = range(1.5, 3.0),
            contrast = range(3.4, 4.6), threads = range(0.5, 0.9), dust = range(0.15, 0.6), glow = range(1.2, 2.0),
            scatter = range(0.6, 1.4), far = range(0.04, 0.8), clear = range(0.4, 1.0),
            wide = range(0.4, 1.9), lanes = range(0.3, 4.0),
            strength = range(0.3, 0.55), floor = range(0.1, 0.16),
            colours = weighted({ { "sand", 2 }, { "gold", 2 }, { "ember", 1.5 }, { "azure", 2 }, { "steel", 1.5 },
                { "crimson", 1 }, { "violet", 1 }, { "magenta", 1 }, { "teal", 0.7 } }),
        },
        quiet = {
            banks = count(1, 3), size = range(0.8, 1.2), lesser = range(0.5, 0.9), away = range(1.3, 1.5),
            flat = range(0.55, 0.85), band = chance(0.6), stars = count(1, 1), hollow = range(0.15, 0.3),
            near = range(0.1, 0.5), shine = range(0.5, 0.9), ionizing = range(0.6, 2.0),
            contrast = range(2.8, 4.0), threads = range(0.4, 0.9), dust = range(0.4, 0.8), glow = range(0.9, 1.5),
            scatter = range(0.5, 1.0), far = range(0.3, 0.6), clear = range(0.4, 1.0),
            wide = range(0.5, 1.5), lanes = range(0.5, 3.5),
            strength = range(0.35, 0.6), floor = range(0.09, 0.15),
            colours = weighted({ { "sand", 2 }, { "gold", 2 }, { "steel", 2 }, { "azure", 2 }, { "ember", 1 },
                { "violet", 1 }, { "teal", 1 } }),
        },
    },
    palettes = {
        ember = {
            hot = { 1.00, 0.66, 0.30 }, body = { 0.86, 0.26, 0.07 }, edge = { 0.42, 0.06, 0.03 },
            star = { 1.00, 0.86, 0.70 }, back = { 0.68, 0.42, 0.27 },
        },
        gold = {
            hot = { 1.00, 0.80, 0.46 }, body = { 0.72, 0.36, 0.10 }, edge = { 0.30, 0.10, 0.03 },
            star = { 1.00, 0.92, 0.80 }, back = { 0.64, 0.37, 0.13 },
        },
        sand = {
            hot = { 1.00, 0.88, 0.68 }, body = { 0.62, 0.42, 0.24 }, edge = { 0.24, 0.13, 0.08 },
            star = { 1.00, 0.95, 0.88 }, back = { 0.62, 0.41, 0.23 },
        },
        crimson = {
            hot = { 1.00, 0.52, 0.44 }, body = { 0.82, 0.11, 0.12 }, edge = { 0.36, 0.03, 0.07 },
            star = { 1.00, 0.84, 0.78 }, back = { 0.62, 0.29, 0.30 },
        },
        magenta = {
            hot = { 0.98, 0.60, 0.86 }, body = { 0.72, 0.13, 0.44 }, edge = { 0.28, 0.04, 0.26 },
            star = { 0.96, 0.88, 1.00 }, back = { 0.52, 0.28, 0.50 },
        },
        violet = {
            hot = { 0.76, 0.70, 1.00 }, body = { 0.34, 0.18, 0.76 }, edge = { 0.17, 0.05, 0.34 },
            star = { 0.88, 0.90, 1.00 }, back = { 0.34, 0.27, 0.68 },
        },
        azure = {
            hot = { 0.64, 0.88, 1.00 }, body = { 0.10, 0.36, 0.82 }, edge = { 0.04, 0.10, 0.36 },
            star = { 0.72, 0.86, 1.00 }, back = { 0.20, 0.37, 0.68 },
        },
        teal = {
            hot = { 0.70, 1.00, 0.88 }, body = { 0.08, 0.56, 0.46 }, edge = { 0.03, 0.17, 0.22 },
            star = { 0.84, 0.96, 1.00 }, back = { 0.20, 0.47, 0.45 },
        },
        steel = {
            hot = { 0.86, 0.90, 0.96 }, body = { 0.30, 0.37, 0.47 }, edge = { 0.07, 0.10, 0.19 },
            star = { 0.94, 0.95, 1.00 }, back = { 0.32, 0.39, 0.52 },
        },
    },
}

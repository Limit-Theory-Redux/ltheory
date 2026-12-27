-- Explosions in the game's four sizes. A bigger one has a longer pressure wave, so all of it lies lower, and
-- it takes longer to grow and to die away. The first crack stands well above what follows: fire and debris fall by
-- many decibels within a tenth of a second.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, high, band, sway = P.low, P.high, P.band, P.sway

-- `ms`: the pressure wave; `seconds`: the whole; `root`: where the thump ends, in Hz; `size`: of the space;
-- `dark`: how far the fire of a heavy one is pulled down.
local SIZES = {
    Small = { ms = 3.5, seconds = 2.4, root = 52, size = 20, level = 0, loudness = -14, seed = 101, takes = 2,
        dark = 0.76 },
    Medium = { ms = 6, seconds = 3.6, root = 42, size = 35, level = 2, loudness = -13, seed = 104 },
    Large = { ms = 11, seconds = 5.6, root = 34, size = 60, level = 4, loudness = -12, seed = 107 },
    Huge = { ms = 18, seconds = 8, root = 28, size = 100, level = 6, loudness = -11, seed = 110, dark = 0.68 },
}

-- A tank bursts: a hard crack, then its plates.
local function machine(s)
    local long = s.seconds
    local root, ms = math.max(s.root * 0.76, 29), math.min(s.ms * 1.35, 16)
    return {
        seconds = long * 0.85, takes = s.takes, seed = s.seed, level = s.level, loudness = s.loudness, crush = 5,
        layers = {
            { source = "blast", ms = ms, hits = { { 0.035 + ms * 0.004, -9 }, { 0.09 + ms * 0.011, -12 } },
                drive = P.hard(14), gain = 7 },
            { source = "blast", ms = 1.2, drive = P.hard(14), gain = 5 },
            { source = "tone", hz = { { 0, root * 3.4 }, { 0.05, root * 1.7 }, { long * 0.25, root } },
                envelope = P.fall(long * 0.4, 0.001, 0.02), drive = P.tube(13),
                gain = { { 0, 0 }, { 0.1, -14 }, { long * 0.25, -15 } } },
            { source = "noise", colour = "pink",
                filters = { high(50),
                    low({ { 0, 7000 }, { 0.07, 2200 }, { long * 0.2, 560 }, { long * 0.7, 110 } }) } ,
                motions = { sway(24, 0.45, "random") }, envelope = P.fall(long * 0.6, 0.001, 0.03), drive = P.tube(14),
                width = 0.7,
                gain = { { 0, 5 }, { 0.06, -8 }, { long * 0.12, -12 }, { long * 0.4, -12 } } },
            { source = "strike", at = 0.02, ms = 2.5, rough = 0.6,
                hits = { { long * 0.07, -5 }, { long * 0.13, -8 }, { long * 0.22, -11 } } ,
                body = { kind = "plate", hz = root * 1.7, modes = 40, ring = 0.35 * long, damp = 0.4, tilt = 3.5,
                    split = 14 },
                drive = P.tube(6), width = 0.9, gain = -11 },
            { source = "crackle", at = 0.06, ms = 26, rate = { { 0, 220 }, { long * 0.2, 70 }, { long * 0.6, 6 } },
                range = { 450, 5500 }, rough = 0.5, spread = 24,
                envelope = P.fall(long * 0.8, 0.01), width = 1, gain = -14 },
            P.air(5000, 1, nil, { envelope = P.fall(0.18 + long * 0.05, 0.0004) }),
        },
        space = { size = s.size * 0.5, seconds = long * 0.4, dark = 1700, early = -8, late = -12 },
        filters = { { kind = "bell", hz = 1100, db = -4, q = 0.5 }, { kind = "lowShelf", hz = 75, db = 2 } },
        drive = P.tube(3), top = 14500,
    }
end

-- A mountain falls: the blow, then the ground rolls for a long time.
local function mass(s)
    local long, dark = s.seconds, s.dark or 1
    local root = math.max(s.root * dark, 31)
    return {
        seconds = long, takes = s.takes, seed = s.seed + 1, level = s.level, loudness = s.loudness, crush = 5,
        layers = {
            { source = "blast", ms = s.ms * 1.8, drive = P.tube(18), gain = 4 },
            { source = "noise", colour = "white", filters = { low({ { 0, 6500 }, { 0.12, 1500 * dark } }) },
                envelope = P.fall(0.22 + s.ms * 0.01), drive = P.tube(8), gain = 3 },
            { source = "tone", hz = { { 0, root * 2.6 }, { 0.12, root * 1.3 }, { long * 0.4, root * 0.85 } },
                envelope = P.fall(long * 0.55, 0.002, 0.06), drive = P.tube(16),
                gain = { { 0, 1 }, { 0.12 + s.ms * 0.005, -8 }, { long * 0.4, -11 } } },
            -- The roll: noise pressed into strong saturation, which keeps it thick while it falls.
            { source = "noise", at = 0.02, colour = "brown",
                filters = { high(38),
                    low({ { 0, 2200 * dark }, { long * 0.08, 700 * dark }, { long * 0.4, 240 },
                        { long * 0.9, 90 } }, 0.8, true) },
                motions = { sway(9, 0.65, "random"), sway(2, 0.4, "random") },
                envelope = P.fall(long * 0.95, 0.02, 0.08 + s.ms * 0.01), drive = P.tube(18), width = 0.7,
                gain = { { 0, 1 }, { 0.12 + s.ms * 0.005, -8 }, { long * 0.25, -10 } } },
            { source = "noise", at = 0.05 + s.ms * 0.008, colour = "pink",
                filters = { band({ { 0, 1200 * dark }, { long * 0.5, 260 * dark } }, 0.6) },
                motions = { sway(6, 0.5, "random") },
                envelope = P.fall(long * 0.7, 0.05 + s.ms * 0.006), drive = P.tube(6), width = 1, gain = -12 },
            P.air(3200, -5, { sway(14, 0.5, "random") }, { envelope = P.fall(0.3 + long * 0.1, 0.0005) }),
            { source = "crackle", at = long * 0.06, ms = 80, rate = { { 0, 30 }, { long * 0.6, 5 } },
                range = { 50, 300 }, rough = 0.3, spread = 16, envelope = P.fall(long * 0.9, 0.05),
                drive = P.tube(5), width = 0.9, gain = -9 },
        },
        space = { size = s.size * 1.2, seconds = long * 0.75, dark = 750, early = -11, late = -10 },
        filters = P.clear(5 - 20 * (1 - dark)), drive = P.tube(3), top = 13000,
    }
end

-- A reactor goes: it draws breath, bursts, and its current runs out into space.
local function energy(s)
    local long = s.seconds
    local breath = 0.1 + s.ms * 0.012
    return {
        seconds = long * 0.95, takes = s.takes, seed = s.seed + 2, level = s.level, loudness = s.loudness, crush = 5,
        layers = {
            { source = "tone", hz = { { 0, s.root * 1.5 }, { breath, s.root * 9 } },
                fm = { ratio = 1.41, index = { { 0, 1 }, { breath, 6 } } }, seconds = breath,
                envelope = P.swell(breath * 0.9, 0.004), drive = P.tube(6), gain = -9 },
            { source = "blast", at = breath, ms = s.ms * 1.2, drive = P.hard(14), gain = 6 },
            { source = "tone", at = breath, hz = { { 0, s.root * 3 }, { 0.12, s.root * 1.4 }, { long * 0.3, s.root } },
                envelope = P.fall(long * 0.4, 0.001, 0.03),
                drive = P.tube(12), gain = { { 0, 2 }, { 0.12, -8 } } },
            { source = "tone", at = breath,
                hz = { { 0, s.root * 9 }, { 0.06, s.root * 3 }, { long * 0.15, s.root * 1.4 },
                    { long * 0.6, s.root * 0.9 } },
                fm = { ratio = 1.41, index = { { 0, 9 }, { long * 0.15, 3 }, { long * 0.6, 0.7 } } },
                envelope = P.fall(long * 0.6, 0.001, 0.05), drive = P.tube(13),
                gain = { { 0, -1 }, { 0.1, -11 }, { long * 0.3, -12 } } },
            { source = "noise", at = breath, colour = "pink",
                filters = { high(45),
                    low({ { 0, 7000 }, { 0.1, 2000 }, { long * 0.3, 500 }, { long * 0.8, 130 } }, 1.2) } ,
                motions = { sway({ { 0, 50 }, { long * 0.7, 8 } }, 0.5) }, envelope = P.fall(long * 0.75, 0.002, 0.06),
                drive = P.tube(12), width = 0.9, gain = { { 0, 3 }, { 0.1, -7 }, { long * 0.2, -10 } } },
            { source = "crackle", at = breath, ms = 10,
                rate = { { 0, 1000 }, { long * 0.15, 300 }, { long * 0.8, 10 } }, range = { 900, 9500 }, rough = 0.6,
                spread = 28,
                envelope = P.fall(long * 0.9, 0.001), width = 1, gain = -9 },
            P.air(5000, 1, nil, { at = breath, envelope = P.fall(0.2 + long * 0.06, 0.0004) }),
            { source = "tone", at = breath + 0.05, hz = s.root * 2, wave = "saw", voices = 6, detune = 60,
                filters = { low({ { 0, 1600 }, { long * 0.7, 140 } }, 1.8) } ,
                motions = { sway({ { 0, 22 }, { long * 0.8, 3 } }, 0.7) }, envelope = P.fall(long * 0.9, 0.08),
                width = 1, gain = -16 },
        },
        space = { size = s.size * 0.8, seconds = long * 0.55, dark = 1900, early = -11, late = -11 },
        filters = { { kind = "bell", hz = 1100, db = -4, q = 0.5 } }, drive = P.tube(3), top = 14500,
    }
end

local sounds = {}
for name, size in pairs(SIZES) do
    sounds["Blast" .. name] = { machine = machine(size), mass = mass(size), energy = energy(size) }
end
return sounds

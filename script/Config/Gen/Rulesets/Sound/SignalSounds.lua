-- What the ship tells its pilot: short, clear, and as dark as the rest.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, band, sway = P.low, P.band, P.sway

return {
    -- Somebody calls.
    Radio = {
        machine = {
            seconds = 0.9, seed = 121, level = -9,
            layers = {
                { source = "strike", ms = 0.8, rough = 0.3, hits = { { 0.55, -3 } },
                    body = { kind = "beam", hz = 340, modes = 6, ring = 0.05, damp = 0.4, tilt = 2 }, drive = P.tube(4),
                    gain = -2 },
                { source = "noise", at = 0.03, colour = "white", filters = { band(1100, 0.9) }, seconds = 0.52,
                    motions = { sway(38, 0.6, "random") }, envelope = P.swell(0.01, 0.02), drive = P.hard(6),
                    gain = -7 },
                { source = "tone", at = 0.12, hz = 392, wave = "square", filters = { band(520, 1) }, seconds = 0.11,
                    envelope = P.swell(0.004, 0.01), gain = -4 },
                { source = "tone", at = 0.27, hz = 294, wave = "square", filters = { band(450, 1) }, seconds = 0.2,
                    envelope = P.swell(0.004, 0.02), gain = -3 },
            },
            space = { size = 2, seconds = 0.2, dark = 1500, early = -12, late = -20 },
            top = 4200,
        },
        -- A relay takes, static, and lets go.
        mass = {
            seconds = 1.3, seed = 122, level = -9,
            layers = {
                { source = "strike", ms = 1.4, rough = 0.6, hits = { { 0.72, -4 } },
                    body = { kind = "plate", hz = 118, modes = 24, ring = 0.06, damp = 0.5, tilt = 2 },
                    drive = P.tube(6), gain = -2 },
                { source = "noise", at = 0.03, colour = "white", filters = { band(900, 0.5), low(2600) }, seconds = 0.7,
                    motions = { sway(9, 0.7, "random"), sway(31, 0.4, "random") }, envelope = P.swell(0.03, 0.05),
                    drive = P.tube(8), width = 0.3, gain = -5 },
                { source = "tone", at = 0.02, hz = 100, wave = "saw", filters = { low(420) }, seconds = 0.71,
                    envelope = P.swell(0.02, 0.04), drive = P.tube(6), gain = -9 },
            },
            space = { size = 8, seconds = 0.6, dark = 1100, early = -13, late = -17 },
            top = 5000,
        },
        energy = {
            seconds = 0.9, seed = 123, level = -9,
            layers = {
                { source = "tone", hz = { { 0, 196 }, { 0.09, 294 }, { 0.18, 220 }, { 0.3, 330 }, { 0.45, 247 } },
                    fm = { ratio = 2, index = 1.8 }, seconds = 0.5,
                    motions = { sway(21, 0.8, "square") }, envelope = P.swell(0.005, 0.06), drive = P.tube(4),
                    width = 0.2, gain = 0 },
                { source = "noise", colour = "pink", filters = { band(1300, 2) }, seconds = 0.5,
                    motions = { sway(42, 0.9, "random") }, envelope = P.swell(0.01, 0.08), width = 0.7, gain = -11 },
            },
            space = { size = 6, seconds = 0.6, dark = 1500, early = -13, late = -15 },
            top = 4500,
        },
    },
    -- A missile is on its way: it has to be heard over a battle.
    MissileWarning = {
        machine = {
            seconds = 1.1, seed = 124, level = -1, loudness = -14,
            layers = {
                { source = "tone", hz = 233, wave = "saw", voices = 2, detune = 12, seconds = 0.36,
                    filters = { band(700, 0.6) }, motions = { sway(31, 0.5) }, envelope = P.swell(0.006, 0.02),
                    drive = P.hard(9), gain = 0 },
                { source = "tone", at = 0.46, hz = 185, wave = "saw", voices = 2, detune = 12, seconds = 0.42,
                    filters = { band(620, 0.6) }, motions = { sway(31, 0.5) }, envelope = P.swell(0.006, 0.03),
                    drive = P.hard(9), gain = 0 },
                { source = "strike", ms = 1.2, hits = { { 0.46, 0 } },
                    body = { kind = "beam", hz = 280, modes = 6, ring = 0.06, damp = 0.4 }, gain = -8 },
            },
            space = { size = 3, seconds = 0.3, dark = 1600, early = -11, late = -18 },
            top = 4500,
        },
        -- The hull takes two short knocks and rattles.
        mass = {
            seconds = 0.36, seed = 142, level = -2, crush = 5, loudness = -14,
            layers = {
                { source = "strike", ms = 1.8, rough = 0.6, hits = { { 0.115, -1 } },
                    body = { kind = "plate", hz = 96, modes = 34, ring = 0.08, damp = 0.35, tilt = 1.2 },
                    drive = P.hard(11), width = 0.2, gain = 0 },
                { source = "blast", ms = 4, hits = { { 0.115, -1 } }, drive = P.tube(9), gain = -3 },
                { source = "noise", colour = "white", filters = { P.high(700), low(3600) }, seconds = 0.2,
                    motions = { sway(58, 0.95, "throb") }, envelope = P.fall(0.22, 0.002, 0.05), drive = P.hard(6),
                    gain = -7 },
            },
            space = { size = 2.5, seconds = 0.14, dark = 1500, early = -12, late = -19 },
            top = 5200,
        },
        energy = {
            seconds = 1.2, seed = 126, level = -1, loudness = -14,
            layers = {
                { source = "tone",
                    hz = { { 0, 370 }, { 0.3, 247 }, { 0.31, 370 }, { 0.61, 247 }, { 0.62, 370 }, { 0.95, 247 } },
                    fm = { ratio = 0.5, index = 3 }, seconds = 0.96,
                    motions = { sway(3.23, 0.8, "saw", 0.5) }, envelope = P.swell(0.004, 0.05), drive = P.tube(8),
                    width = 0.2, gain = 0 },
                { source = "tone", hz = 92, wave = "square", seconds = 0.96, filters = { low(900) },
                    motions = { sway(3.23, 0.9, "saw", 0.5) }, envelope = P.swell(0.004, 0.05), gain = -8 },
            },
            space = { size = 8, seconds = 0.7, dark = 1500, early = -13, late = -14 },
            top = 5000,
        },
    },
    JobDone = {
        machine = {
            seconds = 1.8, seed = 127, level = -7,
            layers = {
                { source = "strike", ms = 3, rough = 0.2, hits = { { 0.16, 0 } },
                    body = { kind = "plate", hz = 98, modes = 20, ring = 0.25, damp = 0.7, tilt = 3 },
                    drive = P.tube(5), gain = -2 },
                { source = "strike", at = 0.16, ms = 2.2,
                    body = { kind = "beam", hz = 147, modes = 5, ring = 1.5, damp = 0.8, tilt = 5, split = 5 },
                    gain = 0 },
                { source = "tone", at = 0.16, hz = 294, envelope = P.fall(1.1, 0.003), gain = -7 },
            },
            space = { size = 9, seconds = 1, dark = 1300, early = -11, late = -14 },
            top = 4200,
        },
        mass = {
            seconds = 3, seed = 128, level = -7,
            layers = {
                { source = "tone", hz = 73.4, wave = "triangle", voices = 2, detune = 10,
                    envelope = P.fall(2.4, 0.03, 0.2), drive = P.tube(7), gain = -1 },
                { source = "tone", at = 0.1, hz = 146.8, wave = "saw", voices = 4, detune = 20,
                    filters = { low({ { 0, 300 }, { 0.3, 900 }, { 2, 220 } }) }, envelope = P.fall(2.2, 0.08, 0.2),
                    width = 0.8, gain = -4 },
                { source = "tone", at = 0.22, hz = 220, wave = "saw", voices = 4, detune = 20,
                    filters = { low({ { 0, 400 }, { 0.3, 1000 }, { 2, 260 } }) }, envelope = P.fall(2.1, 0.1, 0.2),
                    width = 0.8, gain = -6 },
                { source = "tone", at = 0.34, hz = 293.7, voices = 2, detune = 12, envelope = P.fall(2, 0.12, 0.2),
                    width = 0.6, gain = -8 },
            },
            space = { size = 40, seconds = 3, dark = 1000, early = -14, late = -8 },
            filters = P.clear(7),
            top = 3200,
        },
        energy = {
            seconds = 1.7, seed = 129, level = -7,
            layers = {
                { source = "tone", hz = 146.8, fm = { ratio = 1, index = { { 0, 3 }, { 0.3, 0.6 } } }, voices = 2,
                    detune = 10, width = 0.4, envelope = P.fall(0.7, 0.004, 0.04), gain = -2 },
                { source = "tone", at = 0.15, hz = 220, fm = { ratio = 1, index = { { 0, 3 }, { 0.5, 0.5 } } },
                    voices = 2, detune = 10, width = 0.4, envelope = P.fall(1.3, 0.004, 0.08), gain = 0 },
                { source = "tone", at = 0.15, hz = 73.4, envelope = P.fall(0.9, 0.01), drive = P.tube(8), gain = -4 },
            },
            space = { size = 16, seconds = 1.6, dark = 1400, early = -13, late = -11 },
            top = 4200,
        },
    },
    Money = {
        machine = {
            seconds = 0.9, seed = 130, level = -9,
            layers = {
                { source = "strike", ms = 0.7, rough = 0.25,
                    hits = { { 0.05, -2 }, { 0.1, -1 }, { 0.15, -2 }, { 0.2, 0 } },
                    body = { kind = "beam", hz = 290, modes = 7, ring = 0.05, damp = 0.4, tilt = 2 }, drive = P.tube(4),
                    width = 0.3, gain = -3 },
                { source = "strike", at = 0.31, ms = 2.4, rough = 0.2,
                    body = { kind = "plate", hz = 112, modes = 24, ring = 0.35, damp = 0.7, tilt = 3 },
                    drive = P.tube(6), gain = 0 },
            },
            space = { size = 4, seconds = 0.4, dark = 1500, early = -11, late = -16 },
            top = 4800,
        },
        -- A counter runs through and a stamp comes down.
        mass = {
            seconds = 1.3, seed = 131, level = -9,
            layers = {
                { source = "strike", ms = 1.6, rough = 0.7,
                    hits = { { 0.06, -3 }, { 0.12, -2 }, { 0.18, -3 }, { 0.24, -1 } },
                    body = { kind = "plate", hz = 146, modes = 24, ring = 0.05, damp = 0.5, tilt = 2.5 },
                    drive = P.tube(5), width = 0.4, gain = -7 },
                { source = "strike", at = 0.36, ms = 4, rough = 0.5,
                    body = { kind = "hull", hz = 58, modes = 18, ring = 0.22, damp = 0.7, tilt = 3 },
                    drive = P.tube(8), width = 0.3, gain = 0 },
                { source = "tone", at = 0.36, hz = { { 0, 84 }, { 0.1, 52 } }, envelope = P.fall(0.4, 0.003),
                    drive = P.tube(8), gain = -3 },
            },
            space = { size = 14, seconds = 0.9, dark = 900, early = -12, late = -15 },
            top = 3600,
        },
        energy = {
            seconds = 0.9, seed = 132, level = -9,
            layers = {
                { source = "tone", hz = { { 0, 220 }, { 0.32, 330 } }, wave = "square", seconds = 0.33,
                    filters = { band(480, 0.8) }, motions = { sway(18, 1, "throb") }, envelope = P.swell(0.002, 0.01),
                    drive = P.tube(3), gain = -2 },
                { source = "tone", at = 0.33, hz = 220, fm = { ratio = 1, index = { { 0, 2.4 }, { 0.3, 0.4 } } },
                    envelope = P.fall(0.5, 0.003, 0.03), gain = 0 },
                { source = "tone", at = 0.33, hz = 110, envelope = P.fall(0.4, 0.003), drive = P.tube(6), gain = -4 },
            },
            space = { size = 8, seconds = 0.7, dark = 1500, early = -13, late = -14 },
            top = 4500,
        },
    },
}

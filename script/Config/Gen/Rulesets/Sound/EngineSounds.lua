-- A ship's own drive, from inside: the hum of the cabin, and the engine at rest, under thrust and boosting.
-- The three states of one engine share their parts and differ in speed and strain.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, high, band, moving, sway = P.low, P.high, P.band, P.moving, P.sway

-- Heavy pistons in a steel block, a gear over them, exhaust noise behind.
---@param rate number strokes a second
---@param strain number 0 at rest .. 1 boosting
local function pistons(rate, strain, level)
    return {
        seconds = 4, looped = true, seed = 11, level = level,
        layers = {
            { source = "pulses", ms = 9 - 3 * strain, rate = rate, pattern = { 1, 0.55, 0.8, 0.5 }, jitter = 0.05,
                rough = 0.25 + 0.2 * strain, filters = { low(500 + 700 * strain) },
                body = { kind = "hull", hz = 58, modes = 14, ring = 0.22, damp = 0.6, tilt = 3, split = 9, mix = 0.75 },
                drive = P.tube(6 + 8 * strain), width = 0.25, gain = 0 },
            { source = "tone", hz = rate * 2, wave = "saw", voices = 3, detune = 14, width = 0.4,
                filters = { low(260 + 420 * strain, 1.1) }, motions = { sway(rate / 4, 0.25) }, gain = -7 },
            { source = "tone", hz = rate * 14.3, wave = "triangle", voices = 2, detune = 9, width = 0.5,
                motions = { sway(rate / 2, 0.5), sway(0.5, 0.3, "random") }, gain = -27 + 8 * strain },
            { source = "noise", colour = "brown", filters = { high(70), low(380 + 1500 * strain, 0.8) },
                motions = { sway(rate, 0.5, "throb"), sway(9, 0.3 + 0.2 * strain, "random") },
                drive = P.tube(4 + 10 * strain), width = 0.7, gain = -9 + 7 * strain },
        },
        space = { size = 4, seconds = 0.5, dark = 900, early = -10, late = -17 },
        filters = P.clear(4),
        drive = P.tube(3 + 3 * strain), top = 4200 + 2500 * strain,
    }
end

-- A furnace the size of a house: a deep roar that rolls, with a slow beat below it and a hull that groans.
local function furnace(root, strain, level)
    return {
        seconds = 5, looped = true, seed = 23, level = level,
        layers = {
            { source = "tone", hz = root, voices = 3, detune = 34, width = 0.2, drive = P.tube(9),
                motions = { sway(0.4, 0.3) }, gain = -3 },
            { source = "tone", hz = root * 2.02, wave = "triangle", voices = 2, detune = 22, width = 0.4,
                filters = { low(420) }, motions = { sway(0.6, 0.45, "random") }, drive = P.tube(6), gain = -10 },
            { source = "noise", colour = "brown", filters = { high(45), low(150 + 330 * strain, 0.8, true) },
                motions = { sway(4 + 5 * strain, 0.45, "random"), sway(0.8, 0.35, "random") },
                drive = P.tube(8 + 8 * strain), width = 0.55, gain = -1 },
            { source = "noise", colour = "pink", filters = { moving(band(330 + 260 * strain, 0.6), 0.4, 0.5, "random"),
                low(700 + 1100 * strain) },
                motions = { sway(12, 0.5, "random") }, width = 0.9, gain = -17 + 11 * strain },
            { source = "noise", colour = "brown", filters = { low(160) }, motions = { sway(1.2, 0.95, "throb") },
                body = { kind = "hull", hz = 74, modes = 10, ring = 1.6, damp = 0.9, tilt = 5, split = 14 },
                width = 0.6, gain = -14 },
        },
        space = { size = 14, seconds = 1.4, dark = 500, early = -12, late = -11 },
        filters = P.clear(15 - 3 * strain),
        drive = P.tube(3 + 3 * strain), top = 2600 + 2600 * strain,
    }
end

-- A reactor: a dark current whose overtones open and close, humming in fifths, with sparks under load.
local function reactor(root, strain, level)
    return {
        seconds = 4, looped = true, seed = 37, level = level,
        layers = {
            { source = "tone", hz = root, fm = { ratio = 1, index = 2.4 + 1.2 * strain },
                vibrato = sway(1.5, 0.35, "random"),
                filters = { moving(low(480 + 900 * strain, 1.4), 0.5, 0.45) },
                motions = { sway(0.75, 0.2), sway(5, 0.35, "random") }, drive = P.tube(5 + 5 * strain), gain = 0 },
            { source = "tone", hz = root, drive = P.tube(8), motions = { sway(1, 0.25, "random") },
                gain = -5 + 4 * strain },
            { source = "tone", hz = root * 1.5, wave = "saw", voices = 5, detune = 26, width = 0.8,
                filters = { moving(low(620 + 1300 * strain, 2.2), 0.25, 0.6), high(70) },
                motions = { sway(8 + 10 * strain, 0.25 + 0.3 * strain) }, gain = -9 + 2 * strain },
            { source = "tone", hz = root * 4, fm = { ratio = 0.503, index = 1.2 + 2 * strain }, width = 0.4, voices = 2,
                detune = 8, filters = { band(root * 6, 0.9) },
                motions = { sway(root / 4, 0.7), sway(0.5, 0.5, "random") },
                gain = -21 + 9 * strain },
            { source = "noise", colour = "pink", filters = { band(170 + 500 * strain, 0.8) },
                motions = { sway(root / 2, 0.8, "throb"), sway(3, 0.4, "random") }, width = 0.8,
                gain = -15 + 7 * strain },
            { source = "crackle", ms = 5, rate = 4 + 40 * strain, range = { 500, 2600 }, rough = 0.5, spread = 22,
                width = 0.9,
                filters = { low(3200) }, gain = -31 + 11 * strain },
        },
        space = { size = 6, seconds = 0.8, dark = 1400, early = -12, late = -15 },
        filters = P.clear(14 - 9 * strain),
        drive = P.tube(2 + 4 * strain), top = 4200 + 2600 * strain,
    }
end

return {
    -- The cabin's hum, always there.
    CabinHum = {
        -- Fans, a transformer, a relay somewhere.
        machine = {
            seconds = 6, looped = true, seed = 5, level = -16,
            layers = {
                { source = "tone", hz = 50, wave = "saw", voices = 2, detune = 6, width = 0.2, filters = { low(320) },
                    drive = P.tube(6), gain = -2 },
                { source = "tone", hz = 100, fm = { ratio = 2, index = 0.9 }, filters = { low(700) },
                    motions = { sway(0.5, 0.3, "random") }, gain = -9 },
                { source = "pulses", ms = 14, rate = 17, pattern = { 1, 0.8, 0.9, 0.7, 0.85 }, rough = 0.5,
                    filters = { band(210, 0.7) }, width = 0.5, gain = -8 },
                { source = "noise", colour = "pink", filters = { high(120), low(900) },
                    motions = { sway(17, 0.25), sway(1, 0.2, "random") } ,
                    width = 0.8, gain = -7 },
                { source = "strike", ms = 1.2, rough = 0.4, hits = { { 2.4, -5 }, { 2.47, -9 } },
                    body = { kind = "beam", hz = 310, modes = 6, ring = 0.12, damp = 0.5, tilt = 3 }, width = 0.7,
                    gain = -19 },
            },
            space = { size = 3, seconds = 0.4, dark = 900, early = -9, late = -16 },
            filters = P.clear(3),
            top = 2600,
        },
        -- A big ship: deep air and a hull that works.
        mass = {
            seconds = 7, looped = true, seed = 6, level = -16,
            layers = {
                { source = "tone", hz = 41, voices = 3, detune = 40, drive = P.tube(8), motions = { sway(0.3, 0.3) },
                    gain = -3 },
                { source = "tone", hz = 82, wave = "triangle", voices = 2, detune = 30, width = 0.4,
                    filters = { low(400) } ,
                    motions = { sway(0.43, 0.5, "random") }, gain = -9 },
                { source = "noise", colour = "brown", filters = { high(60), moving(low(240, 0.9), 0.3, 0.5, "random") },
                    motions = { sway(0.7, 0.4, "random") }, width = 0.8, gain = 0 },
                { source = "strike", ms = 40, rough = 0.6, hits = { { 3.1, -4 }, { 5.2, -9 } },
                    body = { kind = "hull", hz = 66, modes = 12, ring = 1.8, damp = 0.9, tilt = 5, split = 18 },
                    width = 0.7, gain = -11 },
            },
            space = { size = 20, seconds = 2.2, dark = 420, early = -12, late = -8 },
            filters = P.clear(14),
            top = 1900,
        },
        -- A reactor behind the wall.
        energy = {
            seconds = 6, looped = true, seed = 7, level = -16,
            layers = {
                { source = "tone", hz = 55, fm = { ratio = 1, index = 1.8 }, vibrato = sway(0.5, 0.3, "random"),
                    motions = { sway(1, 0.35, "random") } ,
                    filters = { moving(low(360, 1.6), 0.17, 0.5) }, drive = P.tube(5), gain = 0 },
                { source = "tone", hz = 82.5, wave = "saw", voices = 4, detune = 22, width = 0.8,
                    filters = { moving(low(330, 2), 0.33, 0.6) } ,
                    gain = -8 },
                { source = "tone", hz = 220, fm = { ratio = 0.5, index = 0.8 }, voices = 2, detune = 12, width = 0.7,
                    motions = { sway(0.5, 0.9, "random"), sway(5.5, 0.4) }, filters = { low(800) }, gain = -19 },
                { source = "noise", colour = "pink", filters = { band(260, 0.7) },
                    motions = { sway(27.5, 0.6, "throb") }, width = 0.8, gain = -14 },
            },
            space = { size = 7, seconds = 1.2, dark = 900, early = -13, late = -12 },
            filters = P.clear(9),
            top = 2800,
        },
    },
    EngineIdle = { machine = pistons(21, 0, -10), mass = furnace(42, 0, -10), energy = reactor(49, 0, -10) },
    EngineThrust = { machine = pistons(30, 0.5, -6), mass = furnace(48, 0.5, -6), energy = reactor(58, 0.5, -6) },
    EngineBoost = { machine = pistons(43, 1, -3), mass = furnace(56, 1, -3), energy = reactor(73, 1, -3) },
}

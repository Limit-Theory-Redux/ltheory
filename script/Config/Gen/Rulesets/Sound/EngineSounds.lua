-- A ship's own drive, from inside. Each sound stands for one thing the ship does, so that all can sound at once,
-- each as strong as its own value: `EngineIdle` runs always, `EngineThrust` follows acceleration, `EngineSpeed`
-- speed, `EngineTurn` turning, `EngineBoost` boost, and `HullStress` comes when the load on the hull jumps.
-- Idle, thrust and boost of one engine share their parts and differ in rate and strain. In a real engine all pitches
-- swell and sink together with the load, so each has one slow movement over all its layers.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, high, band, moving, sway = P.low, P.high, P.band, P.moving, P.sway

-- Heavy pistons in a steel block, a gear over them, exhaust noise behind.
---@param rate number strokes a second
---@param strain number 0 at rest .. 1 boosting
---@param soft number? how much rounder and quieter the strokes are, 0 to 6; each gets that many milliseconds longer
local function pistons(rate, strain, level, soft)
    soft = soft or 0
    local bright = 1 - soft / 12
    return {
        seconds = 7, looped = true, seed = 11, level = level,
        layers = {
            { source = "pulses", ms = 9 - 3 * strain + soft, rate = rate, pattern = { 1, 0.55, 0.8, 0.5 },
                jitter = 0.05, rough = 0.25 + 0.2 * strain, filters = { low((500 + 700 * strain) * bright) },
                body = { kind = "hull", hz = 58, modes = 14, ring = 0.22, damp = 0.6, tilt = 3, split = 9, mix = 0.75 },
                drive = P.tube(6 + 8 * strain), width = 0.25, gain = -soft },
            { source = "tone", hz = rate * 2, wave = "saw", voices = 3, detune = 14, width = 0.4,
                filters = { low(260 + 420 * strain, 1.1) }, motions = { sway(rate / 4, 0.25) }, gain = -7 },
            { source = "tone", hz = rate * 14.3, wave = "triangle", voices = 2, detune = 9, width = 0.5,
                motions = { sway(rate / 2, 0.5), sway(0.5, 0.3, "random") }, gain = -27 + 8 * strain },
            { source = "noise", colour = "brown", filters = { high(70), low((380 + 1500 * strain) * bright, 0.8) },
                motions = { sway(rate, 0.5, "throb"), sway(9, 0.3 + 0.2 * strain, "random") },
                drive = P.tube(4 + 10 * strain), width = 0.7, gain = -9 + 7 * strain },
            -- Valves and steam.
            P.air(2600, -31 + 8 * strain - soft, { sway(rate, 0.8, "throb"), sway(rate / 4, 0.5) }),
        },
        space = { size = 4, seconds = 0.5, dark = 900, early = -10, late = -17 },
        filters = P.clear(4 - 2 * soft), motions = P.breath(3.5, 0.45),
        drive = P.tube(3 + 3 * strain + soft / 2), top = 14000,
    }
end

-- A furnace the size of a house: a deep roar that rolls, with a slow beat below it and a hull that groans.
---@param hum number? pitch of a reactor that hums quietly inside it
local function furnace(root, strain, level, hum)
    local recipe = {
        seconds = 7, looped = true, seed = 23, level = level,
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
            -- The edge of the fire.
            P.air(1900, -33 + 9 * strain, { sway(9 + 8 * strain, 0.7, "random"), sway(1.3, 0.4, "random") }),
        },
        space = { size = 14, seconds = 1.4, dark = 500, early = -12, late = -11 },
        filters = P.clear(15 - 3 * strain), motions = P.breath(3.5, 0.55),
        drive = P.tube(3 + 3 * strain), top = 13000,
    }
    if hum then
        table.insert(recipe.layers, { source = "tone", hz = hum * 2, fm = { ratio = 0.5, index = 2.2 }, voices = 2,
            detune = 14, width = 0.5, filters = { moving(low(420, 1.3), 0.5, 0.4) },
            motions = { sway(0.75, 0.35, "random") }, drive = P.tube(4), gain = -5 })
        table.insert(recipe.layers, { source = "tone", hz = hum * 3, wave = "saw", voices = 4, detune = 24, width = 0.9,
            filters = { moving(low(380, 2), 0.25, 0.5) }, motions = { sway(1.25, 0.4, "random") }, gain = -11 })
        table.insert(recipe.layers, { source = "tone", hz = hum, drive = P.tube(6), gain = -7 })
    end
    return recipe
end

-- A reactor: a dark current whose overtones open and close, humming in fifths, with sparks under load.
---@param dark number? pulls all its filters down: 1 as they are, 0.5 an octave lower
local function reactor(root, strain, level, dark)
    dark = dark or 1
    return {
        seconds = 7, looped = true, seed = 37, level = level,
        layers = {
            { source = "tone", hz = root, fm = { ratio = 1, index = 2.4 + 1.2 * strain },
                vibrato = sway(1.5, 0.35, "random"),
                filters = { moving(low((480 + 900 * strain) * dark, 1.4), 0.5, 0.45) },
                motions = { sway(0.75, 0.2), sway(5, 0.35, "random") }, drive = P.tube(5 + 5 * strain), gain = 0 },
            { source = "tone", hz = root, drive = P.tube(8), motions = { sway(1, 0.25, "random") },
                gain = -5 + 4 * strain },
            { source = "tone", hz = root * 1.5, wave = "saw", voices = 5, detune = 26, width = 0.8,
                filters = { moving(low((620 + 1300 * strain) * dark, 2.2), 0.25, 0.6), high(70) },
                motions = { sway(8 + 10 * strain, 0.25 + 0.3 * strain) }, gain = -9 + 2 * strain },
            { source = "tone", hz = root * 4, fm = { ratio = 0.503, index = 1.2 + 2 * strain }, width = 0.4, voices = 2,
                detune = 8, filters = { band(root * 6 * dark, 0.9) },
                motions = { sway(root / 4, 0.7), sway(0.5, 0.5, "random") },
                gain = -21 + 9 * strain },
            { source = "noise", colour = "pink", filters = { band((170 + 500 * strain) * dark, 0.8) },
                motions = { sway(root / 2, 0.8, "throb"), sway(3, 0.4, "random") }, width = 0.8,
                gain = -15 + 7 * strain },
            { source = "crackle", ms = 5, rate = 4 + 40 * strain, range = { 500, 2600 }, rough = 0.5, spread = 22,
                width = 0.9, gain = -31 + 11 * strain },
            { source = "tone", hz = root / 2, drive = P.tube(6), motions = { sway(0.6, 0.3, "random") },
                gain = -7 },
            -- Current in the air.
            P.air(3000, -34 + 9 * strain, { sway(root, 0.9, "throb"), sway(2.3, 0.6, "random") }),
        },
        space = { size = 6, seconds = 0.8, dark = 1400, early = -12, late = -15 },
        filters = P.clear((14 - 9 * strain) * (2 * dark - 1)), motions = P.breath(3.5, 0.65),
        drive = P.tube(2 + 4 * strain), top = 14000,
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
    EngineIdle = {
        machine = pistons(21, 0, -10), mass = furnace(42, 0, -10),
        -- Two currents that beat against each other, slow and dark.
        energy = {
            seconds = 6, looped = true, seed = 37, level = -10,
            layers = {
                { source = "tone", hz = 49, fm = { ratio = 1.5, index = 1.4 }, voices = 2, detune = 34, width = 0.4,
                    filters = { low(260, 1.1) }, drive = P.tube(4), gain = 0 },
                { source = "tone", hz = 36.75, drive = P.tube(7), motions = { sway(0.5, 0.3) }, gain = -3 },
                { source = "tone", hz = 98, wave = "saw", voices = 4, detune = 30, width = 0.9,
                    filters = { moving(band(330, 1.4), 0.33, 0.4) }, gain = -14 },
                P.air(3400, -38, { sway(36.75, 0.8, "throb"), sway(1, 0.6, "random") }),
            },
            space = { size = 10, seconds = 1.2, dark = 1300, early = -12, late = -12 },
            filters = P.clear(6), motions = P.breath(6, 0.5), drive = P.tube(3), top = 13000,
        },
    },
    EngineThrust = {
        machine = pistons(30, 0.5, -6), mass = furnace(48, 0.5, -6, 36), energy = reactor(50, 0.5, -6, 0.55),
    },
    EngineBoost = {
        machine = pistons(35, 0.8, -3, 5), mass = furnace(56, 1, -3), energy = reactor(55, 1, -3, 0.75),
    },
    -- How fast the ship goes, whether or not the engine pushes: shafts that run on, and what streams past the hull.
    -- Its pitch is meant to rise with speed.
    EngineSpeed = {
        -- A flywheel and its bearings.
        machine = {
            seconds = 5, looped = true, seed = 47, level = -10,
            layers = {
                { source = "tone", hz = 46, wave = "saw", voices = 3, detune = 18, filters = { low(210, 1.2) },
                    drive = P.tube(6), width = 0.3, gain = 0 },
                { source = "tone", hz = 368, wave = "triangle", voices = 2, detune = 6, width = 0.5,
                    motions = { sway(11.5, 0.5) }, gain = -21 },
                { source = "noise", colour = "brown", filters = { high(90), moving(low(620, 0.8), 0.6, 0.3, "random") },
                    motions = { sway(5.8, 0.3) }, width = 0.8, gain = -4 },
                P.air(3200, -29, { sway(11.5, 0.6), sway(0.8, 0.5, "random") }),
            },
            space = { size = 5, seconds = 0.6, dark = 1000, early = -11, late = -15 },
            filters = P.clear(3), motions = P.breath(5, 0.35), drive = P.tube(3), top = 13000,
        },
        -- A river of weight.
        mass = {
            seconds = 7, looped = true, seed = 48, level = -10,
            layers = {
                { source = "tone", hz = 34, voices = 3, detune = 40, drive = P.tube(10), motions = { sway(0.5, 0.3) },
                    gain = -2 },
                { source = "noise", colour = "brown",
                    filters = { high(48), moving(low(190, 1, true), 0.4, 0.5, "random") },
                    motions = { sway(2.4, 0.4, "random") }, drive = P.tube(8), width = 0.6, gain = 0 },
                { source = "noise", colour = "pink", filters = { moving(band(360, 0.7), 0.3, 0.6, "random") },
                    width = 1, gain = -15 },
                P.air(2200, -32, { sway(1.4, 0.7, "random") }),
            },
            space = { size = 24, seconds = 2, dark = 500, early = -12, late = -9 },
            filters = P.clear(9), motions = P.breath(7, 0.45), drive = P.tube(3), top = 12000,
        },
        -- Two currents that beat against each other.
        energy = {
            seconds = 6, looped = true, seed = 50, level = -10,
            layers = {
                -- What streams past sweeps from bow to stern, again and again.
                { source = "noise", colour = "pink", filters = { moving(band(640, 1.3), 1.5, 1.1, "saw"), high(120) },
                    motions = { sway(1.5, 0.6, "throb"), sway(9, 0.3, "random") }, width = 1, gain = -5 },
                { source = "noise", colour = "brown", filters = { high(60), low(300) }, motions = { sway(12, 0.45) },
                    drive = P.tube(7), width = 0.6, gain = -3 },
                { source = "tone", hz = 87, wave = "saw", voices = 4, detune = 22, width = 0.7,
                    filters = { moving(low(430, 1.8), 1.5, 0.6) }, motions = { sway(12, 0.5) }, drive = P.tube(6),
                    gain = 0 },
                { source = "tone", hz = 43.5, drive = P.tube(8), gain = -4 },
                P.air(3400, -25, { sway(1.5, 0.8, "throb"), sway(12, 0.5) }),
            },
            space = { size = 10, seconds = 0.8, dark = 1500, early = -12, late = -15 },
            filters = P.clear(5), motions = P.breath(6, 0.3), drive = P.tube(4), top = 13000,
        },
    },
    -- The jets that turn the ship, for as long as it turns.
    EngineTurn = {
        -- A gyro spins up against the hull, and gas hisses out.
        machine = {
            seconds = 4, looped = true, seed = 41, level = -9,
            layers = {
                { source = "tone", hz = 56.2, wave = "saw", voices = 2, detune = 12, filters = { low(302, 1.4) },
                    motions = { sway(6.5, 0.3) }, drive = P.tube(6), width = 0.3, gain = 0 },
                { source = "tone", hz = 168, fm = { ratio = 2, index = 0.8 }, vibrato = sway(0.75, 0.2, "random"),
                    motions = { sway(6.5, 0.4) }, width = 0.4, voices = 2, detune = 7, gain = -14 },
                { source = "noise", colour = "pink", filters = { band(374, 0.6) },
                    motions = { sway(13, 0.4, "random") }, width = 0.9, gain = -9 },
                P.air(2400, -23, { sway(13, 0.5, "random") }),
            },
            space = { size = 4, seconds = 0.5, dark = 1100, early = -10, late = -15 },
            filters = P.clear(-6), motions = P.breath(2, 0.35), drive = P.tube(4), top = 13000,
        },
        -- A great weight comes round.
        mass = {
            seconds = 5, looped = true, seed = 42, level = -9,
            layers = {
                { source = "tone", hz = 62, voices = 2, detune = 30, vibrato = sway(0.4, 0.5, "random"),
                    drive = P.tube(5), width = 0.2, gain = 0 },
                { source = "noise", colour = "brown", filters = { high(70), low(260, 0.9) },
                    motions = { sway(5, 0.3, "random") }, drive = P.tube(4), width = 0.7, gain = -2 },
                { source = "noise", colour = "pink", filters = { moving(band(420, 0.8), 0.4, 0.4, "random") },
                    motions = { sway(6, 0.25, "random") }, width = 1, gain = -18 },
                P.air(1700, -35, { sway(9, 0.6, "random") }),
            },
            space = { size = 18, seconds = 1.6, dark = 600, early = -12, late = -8 },
            filters = P.clear(8), motions = P.breath(2.5, 0.45), drive = P.tube(2), top = 12000,
        },
        -- The field bends: dark voices in fifths.
        energy = {
            seconds = 5, looped = true, seed = 43, level = -9,
            layers = {
                { source = "tone", hz = 98, wave = "saw", voices = 5, detune = 24, vibrato = sway(4.4, 0.12),
                    filters = { band(430, 1.6) }, width = 0.8, gain = 0 },
                { source = "tone", hz = 147, wave = "saw", voices = 5, detune = 28, vibrato = sway(5, 0.12),
                    filters = { moving(band(760, 2.2), 0.4, 0.25, "random") }, width = 0.9, gain = -9 },
                { source = "tone", hz = 49, fm = { ratio = 1, index = 1.6 }, filters = { low(260) },
                    drive = P.tube(6), gain = -2 },
                P.air(3000, -27, { sway(49, 0.8, "throb"), sway(3, 0.5, "random") }),
            },
            space = { size = 14, seconds = 1.8, dark = 1200, early = -12, late = -9 },
            filters = P.clear(5), motions = P.breath(2.5, 0.4), drive = P.tube(3), top = 13000,
        },
    },
    -- The hull works under load. Metal that slips and holds makes a row of pushes, and their rate is the groan.
    HullStress = {
        -- Girders and rivets.
        machine = {
            seconds = 2.6, takes = 3, seed = 44, level = -5, crush = 5, loudness = -18,
            layers = {
                { source = "pulses", ms = 5, rate = { { 0, 24 }, { 0.5, 52 }, { 1.1, 38 }, { 1.9, 20 } }, jitter = 0.16,
                    rough = 0.35, pattern = { 1, 0.7, 0.9, 0.5, 0.8 }, seconds = 2, envelope = P.swell(0.35, 0.7),
                    body = { kind = "hull", hz = 61, modes = 20, ring = 0.5, damp = 0.35, tilt = 3, split = 10 },
                    drive = P.tube(8), width = 0.5, gain = 0 },
                { source = "crackle", at = 0.3, ms = 14, rate = { { 0, 5 }, { 0.6, 26 }, { 1.6, 4 } },
                    range = { 700, 5200 }, rough = 0.4, spread = 20, seconds = 1.8, width = 1, gain = -20 },
                { source = "strike", at = 1.32, ms = 1.6, rough = 0.4, hits = { { 0.19, -6 } },
                    body = { kind = "beam", hz = 148, modes = 12, ring = 0.5, damp = 0.25, tilt = 2 }, width = 0.6,
                    gain = -9 },
            },
            space = { size = 9, seconds = 1, dark = 1500, early = -9, late = -12 },
            filters = P.clear(5), drive = P.tube(3), top = 13000,
        },
        -- A whole deck gives way a little, and settles.
        mass = {
            seconds = 4.6, takes = 3, seed = 45, level = -5, crush = 5, loudness = -18,
            layers = {
                { source = "tone", hz = { { 0, 74 }, { 0.8, 86 }, { 1.7, 58 }, { 3.2, 37 } }, wave = "saw", voices = 2,
                    detune = 26, vibrato = sway(6, 0.6, "random"), filters = { low(240, 1.6) }, seconds = 3.4,
                    motions = { sway(9, 0.7, "random") }, envelope = P.swell(0.7, 1.4), drive = P.tube(12),
                    width = 0.3, gain = 0 },
                { source = "pulses", ms = 9, rate = { { 0, 11 }, { 0.9, 31 }, { 1.8, 19 }, { 3, 8 } }, jitter = 0.2,
                    rough = 0.5, seconds = 3.2, envelope = P.swell(0.6, 1.2),
                    body = { kind = "hull", hz = 47, modes = 18, ring = 1.6, damp = 0.5, tilt = 4, split = 16 },
                    drive = P.tube(9), width = 0.6, gain = -2 },
                { source = "crackle", at = 0.7, ms = 30, rate = { { 0, 3 }, { 0.8, 14 }, { 2.2, 2 } },
                    range = { 300, 2600 }, rough = 0.5, spread = 22, seconds = 2.6, width = 1, gain = -18 },
            },
            space = { size = 45, seconds = 3, dark = 700, early = -11, late = -7 },
            filters = P.clear(8), drive = P.tube(3), top = 11000,
        },
        -- The field takes the load, and the frame answers.
        energy = {
            seconds = 3.2, takes = 3, seed = 46, level = -5, crush = 5, loudness = -18,
            layers = {
                { source = "tone", hz = { { 0, 61 }, { 0.7, 98 }, { 1.5, 73 }, { 2.4, 49 } },
                    fm = { ratio = 0.5, index = { { 0, 1 }, { 0.8, 4 }, { 2.4, 1 } } }, seconds = 2.5,
                    vibrato = sway(8, 0.35, "random"), envelope = P.swell(0.5, 1), drive = P.tube(8), gain = 0 },
                { source = "pulses", ms = 4, rate = { { 0, 30 }, { 0.8, 73 }, { 2.2, 30 } }, jitter = 0.1, rough = 0.3,
                    seconds = 2.3, envelope = P.swell(0.4, 0.8),
                    body = { kind = "beam", hz = 98, modes = 12, ring = 0.6, damp = 0.3, tilt = 3, split = 12 },
                    width = 0.7, gain = -9 },
                { source = "crackle", at = 0.5, ms = 5, rate = { { 0, 20 }, { 0.5, 160 }, { 1.6, 10 } },
                    range = { 900, 6500 }, rough = 0.6, spread = 26, seconds = 1.8, width = 1, gain = -21 },
            },
            space = { size = 16, seconds = 1.6, dark = 1500, early = -11, late = -11 },
            filters = P.clear(4), drive = P.tube(3), top = 13000,
        },
    },
}

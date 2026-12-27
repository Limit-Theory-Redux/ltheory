-- The sounds of the game's screens: data that streams. Each is sent `bits`, heard as short dry ticks high up
-- (`grain`) and as a low voice that dims with them (`voice`), over warm tones that stay on for a moment (`ground`)
-- and a soft push (`weight`). A list of `{ name, recipe }`.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, high, band, sway = P.low, P.high, P.band, P.sway

local OFF = -54

---@param made table
---@param changes table|nil
---@return table made
local function with(made, changes)
    for key, value in pairs(changes or {}) do made[key] = value end
    return made
end

---Numbers from 0 to 1, the same for the same seed.
---@param seed integer
---@return fun(): number
local function dice(seed)
    local state = seed * 7919 % 2147483647
    return function()
        state = state * 48271 % 2147483647
        return state / 2147483647
    end
end

---What is sent: `count` bits, each a height from 0 to 1, or -1 for a rest. Words of `size` bits come again with a
---few bits changed, as in any real stream.
---@param seed integer
---@param count integer
---@param size integer
---@param change number The share of bits that change from word to word
---@param rests number The share of rests
---@return number[]
local function bits(seed, count, size, change, rests)
    local roll, word, all = dice(seed), {}, {}
    for i = 1, size do word[i] = roll() < rests and -1 or roll() end
    if word[1] < 0 then word[1] = roll() end
    for i = 1, count do
        local k = (i - 1) % size + 1
        if i > size and roll() < change then word[k] = roll() < rests and -1 or roll() end
        all[i] = word[k]
    end
    return all
end

---The last of a range `{ from, to }`, or the number itself.
local function last(range) return type(range) == "table" and range[2] or range end

---A range, or a number, times `by`, kept between `least` and `most`.
local function shift(range, by, least, most)
    local function one(value) return math.max(least, math.min(most, value * by)) end
    return type(range) == "table" and { one(range[1]), one(range[2]) } or one(range)
end

---The voice of a stream: a low tone that keeps its pitch, or slides, and dims with every second bit.
---@param at number
---@param sent number[]
---@param step number Seconds a bit takes
---@param from number|number[] The lowest it is sent at, in Hz; `{ start, end }` if that slides
---@param to number|number[] The highest
---@param gain number
---@param changes table|nil
---@return table layer
local function voice(at, sent, step, from, to, gain, changes)
    local count = math.max(1, math.floor(#sent / 2 + 0.5))
    local long = #sent * step / count
    local level = {}
    for i = 1, count do
        local bit = sent[math.min(#sent, (i - 1) * 2 + 1)]
        -- It sinks no further than 9 dB: light that dims, not one that goes out.
        local t, on, off = (i - 1) * long, (bit >= 0 and 0 or -9) + gain, gain - 9
        level[#level + 1] = { t + 0.0025, on }
        level[#level + 1] = { t + long * 0.55, on }
        level[#level + 1] = { t + long * 0.8, off }
        level[#level + 1] = { t + long * 0.99, off }
    end
    local lowest, highest = shift(from, 0.75, 85, 300), shift(to, 0.55, 110, 420)
    local first = type(lowest) == "table" and lowest[1] or lowest
    local final = type(highest) == "table" and highest[2] or last(lowest)
    local seconds = count * long
    return with({
        source = "tone", at = at, seconds = seconds, hz = { { 0, first }, { seconds, final } },
        wave = "saw", voices = 5, detune = 18, filters = { low(1100), low(2400) }, gain = level,
        envelope = P.swell(0.006, 0.04), width = 1,
    }, changes)
end

---The light of a stream: short dry ticks, some strong and most faint, that fall now left, now right.
---@param at number
---@param sent number[]
---@param step number
---@param to number|number[] The highest it is sent at, in Hz
---@param gain number
---@param changes table|nil `pan` moves both sides, `envelope`
---@return table[] layers
local function grain(at, sent, step, to, gain, changes)
    changes = changes or {}
    local seconds, long = #sent * step, math.max(0.042, step * 2.2)
    local hz = shift(last(to), 0.8, 2300, 4600)
    local roll, layers = dice(#sent * 31 + math.floor(step * 1e5)), {}
    for side = 1, 2 do
        local points, t = {}, (side - 1) * long * 0.5
        for i = 1, math.max(1, math.floor((seconds - t) / long + 0.5)) do
            local bit = sent[math.min(#sent, math.floor((i - 1) * long / step) + side)] or sent[1]
            -- One in four is strong: an even patter sounds like a machine gun.
            local strong = bit < 0 and -40 or i > 1 and roll() > 0.25 and -7 - 9 * roll() or 0
            local due = t + (i - 1) * long + (i > 1 and 0.008 * roll() or 0)
            points[#points + 1] = { due, OFF }
            points[#points + 1] = { due + 0.002, strong }
            points[#points + 1] = { due + 0.009, strong - 2 }
            points[#points + 1] = { due + 0.031, math.max(OFF, strong - 34) }
        end
        local pan = (changes.pan or 0) * 0.3 + (side == 1 and -0.75 or 0.75)
        local function part(layer, db)
            local level = {}
            for i, p in ipairs(points) do level[i] = { p[1], math.max(OFF, p[2] + gain + db) } end
            layers[#layers + 1] = with(layer, {
                at = at, seconds = points[#points][1] + 0.004, gain = level, width = 0,
                pan = math.max(-0.9, math.min(0.9, pan)), envelope = changes.envelope or P.swell(0.001, 0.003),
            })
        end
        local own = hz * (side == 1 and 1 or 1.189)
        part({ source = "noise", colour = "white", filters = { band(own, 2), band(own, 3) } }, -3)
        part({ source = "tone", wave = "sine", hz = own, voices = 2, detune = 24 }, -15)
    end
    return layers
end

---The warm ground a screen stands on: a stack of soft tones, wide, that comes up with what happens and stays on
---after it.
---@param at number
---@param hz number|number[][] Its pitch, or the points of it
---@param seconds number
---@param gain number
---@return table[] layers
local function ground(at, hz, seconds, gain)
    local stays, layers = seconds * 1.15 + 0.32, {}
    for i, part in ipairs { { 1, 0 }, { 1.5, -6 }, { 2, -7 }, { 3, -13 } } do
        local tone = hz
        if type(hz) == "table" then
            tone = {}
            for k, p in ipairs(hz) do tone[k] = { p[1], p[2] * part[1] } end
        else
            tone = hz * part[1]
        end
        layers[i] = {
            source = "tone", at = at + 0.012 * (i - 1), seconds = stays, hz = tone, wave = "triangle", voices = 4,
            detune = 11, filters = { low(1500) }, motions = { sway(4 + i * 0.7, 0.14) }, width = 1,
            envelope = P.swell(math.min(0.05, seconds * 0.2), stays - seconds * 0.5), gain = gain + part[2],
        }
    end
    return layers
end

---A soft push under it.
local function weight(at, hz, seconds, gain)
    return {
        source = "tone", at = at, hz = { { 0, hz * 1.5 }, { seconds * 0.25, hz } },
        envelope = P.fall(seconds, 0.003, seconds * 0.1), drive = P.tube(9), gain = gain,
    }
end

---A tone of the stream that goes on, breathing by chance.
local function hum(hz, width, gain, speed, depth, filters)
    return {
        source = "tone", hz = hz, wave = "triangle", voices = 4, detune = 11, filters = filters,
        motions = { sway(speed, depth, "random") }, width = width, gain = gain,
    }
end

local list = {}

---@param name string
---@param seconds number
---@param seed integer
---@param level number
---@param layers table[] Layers, and lists of them
---@param changes table|nil
local function sound(name, seconds, seed, level, layers, changes)
    local flat = {}
    for _, layer in ipairs(layers) do
        for _, own in ipairs(layer.source and { layer } or layer) do flat[#flat + 1] = own end
    end
    if not (changes and changes.looped) then seconds = seconds + 0.3 end
    list[#list + 1] = {
        name = name,
        recipe = with({
            seconds = seconds, seed = seed, level = level, loudness = -23, crush = 5, layers = flat,
            filters = { high(65) }, drive = P.tube(1), top = 11000,
            space = { size = 7, seconds = 0.4, dark = 900, early = -17, late = -15 },
        }, changes),
    }
end

-- The room of a screen that fills the view.
local hall = { size = 26, seconds = 1.3, dark = 800, early = -15, late = -9 }

sound("ScreenHover", 0.13, 801, -14, {
    grain(0, bits(3, 4, 4, 0, 0), 0.009, 5200, 0),
    voice(0, bits(5, 2, 2, 0, 0), 0.016, 500, 900, -9),
})
sound("ScreenClick", 0.24, 802, -6, {
    ground(0, 208, 0.16, -4),
    voice(0, bits(11, 5, 5, 0, 0), 0.013, 320, 1100, 0),
    grain(0, bits(12, 9, 4, 0.2, 0), 0.0075, 6000, -3),
    weight(0, 112, 0.08, -3),
})
-- A word goes out, comes back the same, and locks.
sound("ScreenConfirm", 0.62, 803, -4, {
    ground(0.03, 208, 0.3, -3),
    ground(0.2, 312, 0.36, -4),
    voice(0, bits(21, 6, 6, 0, 0), 0.014, 380, 1300, -2),
    voice(0.12, bits(21, 6, 6, 0, 0), 0.014, 380, 1300, 0),
    grain(0, bits(22, 28, 7, 0.1, 0.1), 0.0075, { 5000, 8000 }, -5),
    weight(0.21, 86, 0.24, 1),
    voice(0.21, bits(23, 2, 1, 0, 0), 0.03, 190, 200, 0),
})
sound("ScreenBack", 0.36, 804, -7, {
    ground(0, { { 0, 300 }, { 0.2, 200 } }, 0.3, -3),
    voice(0, bits(31, 11, 4, 0.2, 0.1), 0.013, { 700, 190 }, { 1500, 420 }, 0),
    grain(0, bits(32, 20, 5, 0.2, 0.1), 0.0075, { 7500, 2600 }, -4),
    weight(0.1, 78, 0.12, -2),
})
-- One low word that hangs.
sound("ScreenDeny", 0.5, 805, -4, {
    ground(0, 128, 0.2, 0),
    ground(0.2, 121, 0.26, 1),
    voice(0, bits(41, 8, 2, 0, 0), 0.02, 120, 210, 0),
    voice(0.2, bits(41, 9, 2, 0, 0), 0.02, 112, 190, 0),
    grain(0, bits(42, 24, 3, 0, 0.3), 0.0155, 1700, -7),
    weight(0, 68, 0.12, -1),
    weight(0.2, 62, 0.16, 0),
})
-- Another page: its lines are read in.
sound("ScreenTab", 0.46, 806, -7, {
    ground(0, 208, 0.38, -4),
    grain(0, bits(51, 40, 8, 0.25, 0.12), 0.0075, { 3400, 8000 }, 0),
    voice(0.02, bits(52, 16, 5, 0.25, 0.25), 0.015, { 300, 480 }, { 800, 1500 }, -5),
    weight(0.02, 96, 0.1, -5),
})
sound("ScreenStep", 0.09, 807, -12, {
    voice(0, bits(61, 2, 2, 0, 0), 0.011, 420, 900, 0),
    grain(0, bits(62, 3, 3, 0, 0), 0.007, 5400, -4),
})
sound("ScreenMenuOpen", 1.15, 808, -4, {
    ground(0, { { 0, 104 }, { 0.6, 208 } }, 1, 0),
    ground(0.4, 312, 0.7, -5),
    grain(0, bits(71, 86, 9, 0.2, 0.12), 0.0085, { 1800, 8500 }, 0),
    voice(0, bits(72, 40, 7, 0.2, 0.22), 0.016, { 120, 420 }, { 260, 1500 }, -3),
    weight(0.62, 58, 0.45, 3),
    voice(0.62, bits(73, 4, 1, 0, 0), 0.03, 150, 152, -4),
}, { space = hall })
sound("ScreenMenuClose", 0.85, 809, -6, {
    ground(0, { { 0, 208 }, { 0.5, 104 } }, 0.8, 0),
    grain(0, bits(81, 60, 8, 0.2, 0.15), 0.0082, { 8500, 1300 }, 0),
    voice(0, bits(82, 28, 6, 0.2, 0.25), 0.016, { 480, 95 }, { 1500, 210 }, -3),
    weight(0.45, 50, 0.32, 2),
}, { space = hall })

-- The map: thousands of values arrive from all sides, faster and faster, until the picture stands.
sound("ScreenMapOpen", 2.6, 810, -3, {
    ground(0, { { 0, 78 }, { 1.3, 156 } }, 2.2, 1),
    ground(0.7, 234, 1.8, -4),
    ground(1.1, 312, 1.4, -8),
    grain(0, bits(91, 60, 6, 0.3, 0.3), 0.02, { 1300, 4200 }, -2, { pan = -0.7 }),
    grain(0.25, bits(92, 110, 9, 0.25, 0.2), 0.0095, { 2500, 8500 }, 0, { pan = 0.6 }),
    grain(0.6, bits(93, 100, 5, 0.2, 0.15), 0.0068, { 5000, 10500 }, -3, { pan = -0.3 }),
    voice(0.1, bits(94, 74, 8, 0.2, 0.3), 0.016, { 95, 300 }, { 230, 1300 }, -4),
    weight(1.32, 44, 1, 5),
    voice(1.32, bits(95, 6, 1, 0, 0), 0.032, 118, 120, -3),
    grain(1.4, bits(96, 46, 7, 0.1, 0.45), 0.016, { 7000, 4000 }, -13),
}, { space = { size = 60, seconds = 2.2, dark = 750, early = -14, late = -7 } })
sound("ScreenMapClose", 1.5, 811, -5, {
    ground(0, { { 0, 208 }, { 0.8, 78 } }, 1.3, 1),
    grain(0, bits(101, 80, 7, 0.25, 0.2), 0.0085, { 9500, 1100 }, 0),
    voice(0, bits(102, 42, 6, 0.2, 0.3), 0.016, { 420, 70 }, { 1400, 150 }, -3),
    weight(0.62, 40, 0.55, 3),
}, { space = hall })
-- Flying over it: values rush by.
sound("ScreenMapFly", 1.2, 812, -8, {
    ground(0, { { 0, 139 }, { 0.6, 208 } }, 1.1, -2),
    grain(0, bits(111, 120, 11, 0.35, 0.2), 0.0068, { 3000, 5200 }, 0, { envelope = P.swell(0.25, 0.4) }),
    voice(0, bits(112, 50, 9, 0.3, 0.45), 0.016, 170, 520, -8, { envelope = P.swell(0.2, 0.4) }),
    weight(0.03, 50, 0.5, -3),
}, { space = hall })

sound("ScreenPick", 0.26, 813, -6, {
    ground(0, 234, 0.2, -4),
    voice(0, bits(121, 4, 4, 0, 0), 0.016, 360, 1000, 0),
    grain(0, bits(122, 10, 5, 0, 0), 0.0075, 6500, -5),
    weight(0, 124, 0.08, -3),
})
sound("ScreenPickMany", 0.5, 814, -5, {
    ground(0, 234, 0.4, -4),
    voice(0, bits(121, 4, 4, 0, 0), 0.014, 330, 900, -3),
    voice(0.075, bits(121, 4, 4, 0, 0), 0.014, 330, 900, -2),
    voice(0.15, bits(121, 4, 4, 0, 0), 0.014, 330, 900, 0),
    grain(0, bits(131, 34, 5, 0.1, 0.1), 0.0075, 6500, -5),
    weight(0.15, 94, 0.17, 0),
})

-- Orders: the same word opens all of them; what follows says which it is.
sound("ScreenOrderGo", 0.72, 815, -4, {
    ground(0.03, { { 0, 208 }, { 0.4, 278 } }, 0.6, -2),
    voice(0, bits(141, 5, 5, 0, 0), 0.013, 300, 950, 0),
    weight(0, 98, 0.1, -1),
    grain(0.09, bits(142, 52, 6, 0.1, 0.1), 0.0075, { 2800, 9500 }, -1),
    voice(0.1, bits(143, 20, 4, 0.1, 0.35), 0.017, { 260, 620 }, { 520, 1300 }, -7),
})
sound("ScreenOrderAttack", 0.95, 816, -2, {
    ground(0.05, 110, 0.75, 2),
    ground(0.05, 117, 0.7, -1),
    voice(0, bits(141, 5, 5, 0, 0), 0.013, 300, 950, -1),
    weight(0, 98, 0.08, -2),
    voice(0.09, bits(151, 30, 3, 0, 0), 0.0135, { 210, 72 }, { 420, 130 }, 3),
    grain(0.09, bits(152, 44, 3, 0, 0), 0.0075, { 5200, 1500 }, -4),
    weight(0.09, 52, 0.5, 5),
})
sound("ScreenOrderGuard", 0.8, 817, -4, {
    ground(0.05, 156, 0.7, 0),
    ground(0.05, 234, 0.7, -5),
    voice(0, bits(141, 5, 5, 0, 0), 0.013, 300, 950, -1),
    weight(0, 98, 0.08, -2),
    voice(0.1, bits(161, 24, 4, 0, 0.25), 0.017, 170, 340, 0),
    grain(0.1, bits(162, 50, 4, 0, 0.25), 0.0085, 3300, -6),
    weight(0.1, 68, 0.36, 2),
})
sound("ScreenOrderStop", 0.5, 818, -4, {
    ground(0.03, { { 0, 208 }, { 0.2, 139 } }, 0.4, -1),
    voice(0, bits(141, 5, 5, 0, 0), 0.013, 300, 950, -1),
    grain(0.06, bits(171, 14, 4, 0.1, 0), 0.0075, { 9000, 2400 }, -3),
    weight(0.17, 58, 0.24, 3),
    voice(0.17, bits(172, 2, 1, 0, 0), 0.03, 140, 142, 0),
})

-- An unknown thing: a call without an answer, twice, with noise on the line.
sound("ScreenContact", 1.25, 819, -4, {
    ground(0, 147, 0.4, 0),
    ground(0.36, 139, 0.8, 1),
    voice(0, bits(181, 9, 3, 0, 0.2), 0.022, 130, 300, 0),
    voice(0.36, bits(181, 14, 3, 0.1, 0.2), 0.022, 130, 300, 1),
    weight(0, 62, 0.2, 1),
    weight(0.36, 62, 0.42, 2),
    grain(0, bits(182, 90, 13, 0.5, 0.5), 0.0085, 4800, -9),
}, { space = hall })
-- News is written out, line by line.
sound("ScreenNews", 1, 820, -9, {
    ground(0, 208, 0.9, -4),
    ground(0.4, 312, 0.5, -8),
    grain(0, bits(191, 34, 11, 0.4, 0.2), 0.0095, 4600, 0),
    grain(0.4, bits(192, 44, 11, 0.4, 0.2), 0.0095, 4600, 0),
    voice(0, bits(193, 3, 3, 0, 0), 0.016, 420, 900, -4),
    voice(0.4, bits(193, 3, 3, 0, 0), 0.016, 420, 900, -4),
    weight(0.8, 86, 0.14, -3),
})
-- Text appears; and, behind an open screen, the stream that never stops.
sound("ScreenTyping", 1.2, 821, -13, {
    grain(0, bits(201, 58, 17, 0.7, 0.35), 0.0195, 5600, 0),
    ground(0, 208, 1.15, -12),
})
sound("ScreenStream", 9, 822, -16, {
    grain(0, bits(211, 420, 13, 0.12, 0.45), 0.0214, 4200, 0, { pan = -0.6 }),
    grain(0, bits(212, 700, 21, 0.1, 0.6), 0.01285, 8800, -5, { pan = 0.6 }),
    voice(0, bits(213, 260, 16, 0.08, 0.72), 0.0346, 170, 560, -8, { motions = { sway(0.33, 0.8, "random") } }),
    hum(104, 0.8, -2, 0.22, 0.4),
    hum(156, 1, -6, 0.33, 0.6),
    hum(208, 1, -6, 0.44, 0.6),
    hum(312, 1, -12, 0.55, 0.7, { low(1200) }),
}, { looped = true, loudness = -27, space = hall })

return list

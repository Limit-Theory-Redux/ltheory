-- Guns built as a row of small events: a click, the thump, a clank, a hiss and a scrape each come at their own
-- moment, as the parts of a mechanism do, so a shot is not one burst. Each gun comes in versions that differ a
-- little in when its parts move, how loud they are and how high: no two shots are alike.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, high, band, sway = P.low, P.high, P.band, P.sway

---@param count integer
---@param seed integer
---@param make fun(vary: (fun(most: number): number), seed: integer): table A recipe; `vary` gives -most to most
---@return table[] recipes
local function versions(count, seed, make)
    local dice, made = seed, {}
    local function vary(most)
        dice = (dice * 16807) % 2147483647
        return (dice / 2147483647 * 2 - 1) * most
    end
    -- The first numbers after a small seed are alike.
    for _ = 1, 5 do vary(1) end
    for i = 1, count do made[i] = make(vary, seed + i) end
    return made
end

local function shelf(kind, hz, db) return { kind = kind, hz = hz, db = db } end

return {
    Autocannon = versions(6, 200, function(vary, seed)
        return {
            seconds = 0.8, seed = seed, level = -2, crush = 6, loudness = -16,
            layers = {
                -- The click of the firing pin, then the charge.
                { source = "blast", ms = 1.06, drive = P.hard(12), gain = -4.3 + vary(0.9) },
                { source = "blast", at = 0.0105, ms = 6, drive = P.tube(13), gain = 6.3 + vary(0.8) },
                { source = "tone", at = 0.0105, hz = { { 0, 105 + vary(3) }, { 0.05, 42 + vary(0.8) }, { 0.3, 29.6 } },
                    envelope = P.fall(0.195, 0.001), drive = P.tube(12), gain = -2.3 },
                { source = "tone", at = 0.0105, hz = { { 0, 44.3 }, { 0.4, 27.4 } },
                    envelope = P.fall(0.164, 0.003, 0.02), drive = P.tube(11), gain = 2.9 },
                { source = "noise", colour = "pink",
                    filters = { high(60), low({ { 0, 6970 }, { 0.09, 1460 }, { 0.5, 440 } }) },
                    envelope = P.fall(0.223, 0.0006), drive = P.tube(9), width = 0.09, gain = 0.2 + vary(1) },
                -- The breech.
                { source = "strike", at = 0.0165 + vary(0.003), ms = 1.8, rough = 0.5,
                    body = { kind = "plate", hz = 375 + vary(15), modes = 24, ring = 0.028, damp = 0.4, tilt = 3 },
                    drive = P.tube(7), width = 0.4, gain = -10.2 + vary(2.2) },
                -- Gas.
                { source = "noise", at = 0.01 + vary(0.004), colour = "white", filters = { high(5360, nil, true) },
                    envelope = P.fall(0.14, 0.002, 0.004), width = 0.6, gain = 7.7 + vary(1.6) },
                -- The next round slides in.
                { source = "noise", at = 0.043 + vary(0.005), colour = "white",
                    filters = { band(1160 + vary(58), 0.9), low(5200) }, envelope = P.fall(0.079, 0.001, 0.004),
                    drive = P.hard(6), width = 0.5, gain = 3 + vary(2.2) },
            },
            space = { size = 24, seconds = 0.73, dark = 1800, early = -7.5, late = -13 },
            filters = { shelf("lowShelf", 120, -1), P.bell(650, 0.9, 0.5), shelf("highShelf", 4500, -0.4) },
            drive = P.tube(4.6), top = 17000,
        }
    end),
    -- Current: a growl under each pulse, and bright air that lasts longer than the thump.
    Laser = versions(6, 300, function(vary, seed)
        local thump, growl = 0.0182 + vary(0.002), 279 + vary(14)
        return {
            seconds = 0.9, seed = seed, level = -3, crush = 6, loudness = -16,
            layers = {
                { source = "blast", ms = 0.9, drive = P.hard(12), gain = -0.386 + vary(1) },
                { source = "blast", at = thump, ms = 5.08, drive = P.tube(14), gain = 3.1 + vary(0.8) },
                { source = "tone", at = thump, hz = { { 0, 100 + vary(2) }, { 0.1, 41.1 }, { 0.54, 27.2 } },
                    envelope = P.fall(0.326, 0.0015, 0.03), drive = P.tube(13), gain = -4.1 },
                { source = "tone", at = 0.0129, hz = { { 0, growl }, { 0.05, growl * 0.73 }, { 0.3, 148 + vary(4.4) } },
                    fm = { ratio = 0.5, index = { { 0, 6.04 }, { 0.35, 2.42 } } }, voices = 2, detune = 18, width = 0.3,
                    motions = { sway(43.8, 0.39, "random") }, envelope = P.fall(0.655, 0.001, 0.02),
                    drive = P.tube(9), gain = -10.6 + vary(1.5) },
                { source = "noise", colour = "pink",
                    filters = { high(60), low({ { 0, 4787 }, { 0.15, 2500 }, { 0.72, 750 } }) },
                    motions = { sway(11, 0.4, "random") }, envelope = P.fall(0.152, 0.001, 0.02), drive = P.tube(10),
                    width = 0.6, gain = -7.96 + vary(1.2) },
                { source = "noise", at = 0.0305 + vary(0.004), colour = "white", filters = { high(3313, nil, true) },
                    motions = { sway(24, 0.49, "random") }, envelope = P.fall(0.569, 0.002, 0.005), width = 0.7,
                    gain = -2.19 + vary(1.5) },
                { source = "noise", at = 0.0878 + vary(0.012), colour = "white",
                    filters = { band(661 + vary(40), 0.8), low(5200) }, motions = { sway(30, 0.4, "random") },
                    envelope = P.fall(0.25, 0.002, 0.006), drive = P.hard(6), width = 0.5, gain = -3.31 + vary(2.2) },
            },
            space = { size = 28, seconds = 1.24, dark = 1800, early = -9, late = -15.1 },
            filters = { shelf("lowShelf", 120, -1), P.bell(650, -4, 0.5), shelf("highShelf", 4500, 1.91) },
            drive = P.tube(8), top = 17000,
        }
    end),
    -- A hard slap, the rails that grind behind it, and a long dark tail.
    Railgun = versions(4, 320, function(vary, seed)
        local thump, growl = 0.004 + vary(0.003), 337 + vary(17)
        return {
            seconds = 3.4, seed = seed, level = 1, crush = 6, loudness = -13,
            layers = {
                { source = "blast", ms = 0.9, drive = P.hard(12), gain = 8 + vary(1) },
                { source = "blast", at = thump, ms = 10.6, drive = P.tube(14), gain = 7 + vary(0.8) },
                { source = "tone", at = thump, hz = { { 0, 90.1 + vary(2.7) }, { 0.1, 39.4 }, { 2.04, 26 } },
                    envelope = P.fall(1, 0.0015, 0.03), drive = P.tube(13), gain = -4 },
                { source = "tone", at = 0.00483, hz = { { 0, growl }, { 0.05, growl * 0.54 },
                        { 0.3, 97.7 + vary(3.9) } },
                    fm = { ratio = 0.5, index = { { 0, 3.89 }, { 0.35, 1.55 } } }, voices = 2, detune = 18, width = 0.3,
                    motions = { sway(30.7, 0.61, "random") }, envelope = P.fall(0.388, 0.001, 0.02),
                    drive = P.tube(9), gain = -10.8 + vary(1.5) },
                { source = "noise", colour = "brown",
                    filters = { high(60), low({ { 0, 6318 }, { 0.15, 2065 }, { 2.72, 620 } }) },
                    motions = { sway(11, 0.4, "random") }, envelope = P.fall(0.8, 0.001, 0.02), drive = P.tube(10),
                    width = 0.6, gain = 8 + vary(1) },
                { source = "noise", at = 0.0191 + vary(0.006), colour = "white", filters = { high(4688, nil, true) },
                    motions = { sway(24, 0.48, "random") }, envelope = P.fall(0.45, 0.002, 0.005), width = 0.7,
                    gain = 5 + vary(1.5) },
                { source = "noise", at = 0.0471 + vary(0.015), colour = "white",
                    filters = { band(1251 + vary(88), 0.8), low(5200) }, motions = { sway(30, 0.4, "random") },
                    envelope = P.fall(0.25, 0.002, 0.006), drive = P.hard(6), width = 0.5, gain = -8.19 + vary(2.2) },
            },
            space = { size = 70, seconds = 3.6, dark = 1800, early = -9, late = -6 },
            filters = { shelf("lowShelf", 120, -1), P.bell(650, -7.38, 0.5), shelf("highShelf", 4500, 0.0999) },
            drive = P.tube(1.4), top = 17000,
        }
    end),
}

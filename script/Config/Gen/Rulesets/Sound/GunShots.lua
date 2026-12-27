-- Guns built as a row of small events: a click, the thump, a clank, a hiss and a scrape each come at their own
-- moment, as the parts of a mechanism do, so a shot is not one burst. Each gun comes in versions that differ a
-- little in when its parts move, how loud they are and how high: no two shots are alike.

local P = require("Config.Gen.Rulesets.Sound.SoundParts")
local low, high, band = P.low, P.high, P.band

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
}

-- Long crystals grown out of one heart, a slender dock ring round them.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, X, Z, smooth, row, along, plates, dock, mounts = Parts.HEX, Parts.X, Parts.Z, Parts.smooth, Parts.row,
    Parts.along, Parts.plates, Parts.dock, Parts.mounts
local cos, sin, pi = math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local long = { row(1, "step", { tone = main, length = 170, height = 6, run = 520, inset = 0.24 }) }
    local lit = { row(1, "plate", { tone = main, length = 170, across = 1 }), row(0.25, "line"),
        row(1, "plate", { tone = main, length = 170, across = 1 }) }
    local decks = { row(1, "plate", { tone = main, length = 150, across = 1 }), row(0.8, "windows", { across = 3 }),
        row(1, "plate", { tone = main, length = 150, across = 1 }) }
    ---A crystal along `v` from the heart, `ahead` long that way and `back` the other.
    local function shard(v, ahead, back, w, turn)
        local a = HullSkin.unit(HullSkin.cross(v, math.abs(v[3]) > 0.9 and X or Z))
        local b = HullSkin.cross(a, v)
        local c, s = cos(turn), sin(turn)
        local x = { a[1] * c + b[1] * s, a[2] * c + b[2] * s, a[3] * c + b[3] * s }
        local whole = ahead + back
        skin:beam(function(t)
            local at = -back + whole * t
            local e = 1 - 0.94 * (at > 0 and smooth(at / ahead * 1.15 - 0.15) ^ 1.3 or smooth(-at / back) ^ 1.2)
            return { o = { v[1] * at, v[2] * at, v[3] * at }, x = x, y = HullSkin.cross(x, v), w = w * e,
                h = w * 0.72 * e }
        end, 0, 1, HEX, { long, lit, decks }, { k = 32, cap = true })
        return v
    end
    shard(Z, d.top, d.bottom, d.girth, 0.3)
    skin:needle({ 0, 0, d.top - 0.02 }, { 0, 0, d.top + 0.2 }, 0.004)
    -- Quarters turning round it, well up and well down.
    local out = d.girth * 0.75 + 0.055
    for _, q in ipairs({ 1, -1 }) do
        local whole = q == 1 and d.top or d.bottom
        Movers.collar(body, { 0, 0, q * whole * 0.6 }, Z, out, 0.016, 0.013, 3, d.girth * 0.2, q)
    end
    -- Its plant may lie off its ring, on a boom out of the heart, no crystal over it.
    local behind = d.beside and body.plant
    -- The others lean out round it, long and short in turn.
    local first = pi / 2 - pi / d.shards
    ---How far one leans, `r` long and `w` wide: less where it would stand in the quarters' way.
    local function leaning(tilt, r, w)
        local sign, whole = tilt < 0 and -1 or 1, tilt < 0 and d.bottom or d.top
        local at, rim = whole * 0.6 - 0.02, out + 0.03
        tilt = math.abs(tilt)
        while tilt > 0 and r * sin(tilt) > at - w and at * cos(tilt) - rim * sin(tilt) < w + 0.01 do
            tilt = tilt - 0.03
        end
        return sign * math.max(tilt, 0)
    end
    for i = 0, d.shards - 1 do
        local a = first + i * 2 * pi / d.shards
        local r, w = d.reach * (i % 2 == 0 and 1 or 0.72), d.girth * (i % 2 == 0 and 0.62 or 0.46)
        local tilt = leaning(d.tilt * (i % 2 == 0 and 1 or d.other), r, w)
        if not behind or sin(a) > -0.9 then
            shard({ cos(a) * cos(tilt), sin(a) * cos(tilt), sin(tilt) }, r, d.girth * 0.35, w, a)
        end
    end
    -- The still ring its docks are on.
    local r, g = d.ring, 0.024
    skin:turn({ { r + g, -0.008 }, { r + g, 0.008 }, { r, 0.02 }, { r - g, 0.008 }, { r - g, -0.008 }, { r, -0.02 } },
        { { row(1, "windows", { across = 1 }) }, { row(1.4, "plate", { tone = main, length = 120, across = 1 }),
            row(0.4, "line") },
            plates(body, 120), { row(1, "windows", { across = 1 }) }, plates(body, 120, Fitted.Hull) }, { k = 112 })
    for i = 0, 3 do
        local a = pi / 4 + i * pi / 2
        skin:beam(function(t)
            local q = d.girth * 0.6 + (r - d.girth * 0.6) * t
            return { o = { q * cos(a), q * sin(a), 0 }, x = { -sin(a), cos(a), 0 }, y = Z, w = 0.02 - 0.008 * t,
                h = 0.009 }
        end, 0, 1, HEX, { plates(body, 120) }, { k = 8 })
    end
    if behind then
        skin:beam(function(t)
            return { o = { 0, -d.girth * 0.5 - (r + 0.03 - d.girth * 0.5) * t, 0 }, x = X, y = Z, w = 0.04 - 0.012 * t,
                h = 0.03 - 0.008 * t }
        end, 0, 1, HEX, { plates(body, 120), lit }, { k = 12, cap = true })
        body.plantAt = { o = { 0, -r - 0.02, 0 }, d = { 0, -1, 0 } }
    end
    local gap = behind and 0.85 or 0
    for i = 0, d.berths - 1 do
        local a = gap - pi / 2 + (i + 0.25 + (behind and 0.25 or 0)) * 2 * (pi - gap) / d.berths
        dock(body, { (r + g + 0.012) * cos(a), (r + g + 0.012) * sin(a), 0 }, { cos(a), sin(a), 0 }, 0.035, 0.018)
    end
    for _, at in ipairs({ { "line", 0.3, 1 }, { "pdUp", 1, 1 }, { "heavyTop", -0.4, 1 }, { "pdDown", 0.6, -1 },
        { "heavyBottom", -0.7, -1 } }) do
        mounts(body, at[1], { r * cos(at[2]), r * sin(at[2]), at[3] * 0.008 }, { 0, 0, at[3] }, 0.028)
    end
end

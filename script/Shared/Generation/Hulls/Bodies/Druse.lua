-- A cluster of crystals grown from one root in a rock: straight six-sided prisms, each with a short pointed end, the
-- longest upright, the others fanned out round it. Only an asteroid base has it: its root is the rock's.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")

local HEX, X, Z, row, dock, mounts = Parts.HEX, Parts.X, Parts.Z, Parts.row, Parts.dock, Parts.mounts
local cos, sin, pi, max = math.cos, math.sin, math.pi, math.max

-- A prism's height by its width across its corners, and how much narrower it is where its point begins.
local FLAT, SLIM = 0.87, 0.1
-- Between one prism and the next round the root: the golden angle, so none hides another.
local GOLDEN = pi * (3 - math.sqrt(5))

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local long = { row(1, "step", { tone = main, length = 170, height = 6, run = 520, inset = 0.24 }) }
    local lit = { row(1, "plate", { tone = main, length = 170, across = 1 }), row(0.2, "line"),
        row(1, "plate", { tone = main, length = 170, across = 1 }) }
    local decks = { row(1, "plate", { tone = main, length = 150, across = 1 }), row(0.9, "windows", { across = 4 }),
        row(1, "plate", { tone = main, length = 150, across = 1 }) }
    local bare = { row(1, "plate", { tone = main, length = 190, across = 2 }) }

    ---A prism along `v` from `back` under the root, `ahead` long and `w` half as wide, its last `d.point` widths its
    ---point, which lies `aside` (of `w`) off its middle: no crystal ends evenly.
    local function prism(v, back, ahead, w, turn, aside, faces)
        local a = HullSkin.unit(HullSkin.cross(v, math.abs(v[3]) > 0.9 and X or Z))
        local b = HullSkin.cross(a, v)
        local c, s = cos(turn), sin(turn)
        local x = { a[1] * c + b[1] * s, a[2] * c + b[2] * s, a[3] * c + b[3] * s }
        local y, tip = HullSkin.cross(x, v), ahead - d.point * w
        local function part(from, to, wide, narrow, off, k, sides)
            skin:beam(function(t)
                local at, e = from + (to - from) * t, wide + (narrow - wide) * t
                local q = off * w * t
                return { o = { v[1] * at + x[1] * q, v[2] * at + x[2] * q, v[3] * at + x[3] * q }, x = x, y = y,
                    w = w * e, h = w * FLAT * e }
            end, 0, 1, HEX, sides, { k = k, cap = true })
        end
        part(-back, tip, 1, 1 - SLIM, 0, 24, faces)
        part(tip, ahead, 1 - SLIM, 0.05, aside, 8, { bare, lit })
    end

    -- Its broad sides face along x.
    prism(Z, d.root, d.top, d.girth, 0, d.aside, { long, lit, decks })
    -- Its quarters turn round it, over the crystals beside it.
    local out, at = d.girth + 0.05, d.top * d.quartersAt
    Movers.collar(body, { 0, 0, at }, Z, out, 0.017, 0.014, 3, d.girth * 0.3)

    for i = 1, d.crystals do
        -- The more upright, the longer; each bends no nearer the quarters than they need.
        local lean = (i - 0.5) / d.crystals
        local tilt = d.upright + (d.spread - d.upright) * lean
        local r = d.top * (0.86 - 0.42 * lean) * (i % 2 == 0 and 0.8 or 1)
        local w = d.girth * (0.8 - 0.34 * lean)
        while r * cos(tilt) > at - w - 0.05 and at * math.tan(tilt) - w / cos(tilt) < out + 0.05 do
            tilt = tilt + 0.03
        end
        local a = d.first + i * GOLDEN
        prism({ cos(a) * sin(tilt), sin(a) * sin(tilt), cos(tilt) }, w, r, w, a,
            d.aside * (i % 3 - 1), i % 2 == 0 and { long, bare, lit }
            or { decks, long, lit })
    end

    -- Its docks: in the upright crystal's broad sides, where no other stands before them.
    local rise = at - 0.09
    for i = 0, d.berths - 1 do
        local s = i % 2 == 0 and 1 or -1
        local wide = d.girth * FLAT * (1 - SLIM * 0.5)
        local z = rise - math.floor(i / 2) * 0.09
        dock(body, { s * wide, 0, max(z, 0.1) }, { s, 0, 0 }, 0.035, 0.018)
    end
    local tip = d.top - d.point * d.girth
    for _, m in ipairs({ { "line", 0.86 }, { "pdUp", 0.95 }, { "heavyTop", 0.22 } }) do
        mounts(body, m[1], { d.girth * 0.78, 0, tip * m[2] }, { 1, 0, 0 }, 0.03)
    end
end

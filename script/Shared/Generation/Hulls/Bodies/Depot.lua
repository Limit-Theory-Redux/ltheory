-- A building depot (`Modules/Construction`): a slim hub with four docks on a mast that ends in a head for a large ship
-- either way, and open racks out from both rims of the hub, crates in their cells. The racks are hinged at the rims:
-- folded they lie along the mast, side by side, and the whole is a rod its ship carries (`info.fold`). What lies in
-- them is built in `loads`, each a part of its own that is drawn when there are goods for it (`info.load`).
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local X, Y, Z, row, plates, dock = Parts.X, Parts.Y, Parts.Z, Parts.row, Parts.plates, Parts.dock
local cos, sin, pi, min, max, floor = math.cos, math.sin, math.pi, math.min, math.max, math.floor

-- What the crates are painted in.
local TONES = { Fitted.Light, Fitted.Hull, Fitted.Panel, Fitted.Light, Fitted.Accent, Fitted.Hull }

---A bare face.
local function plain(tone) return { row(1, "plain", { tone = tone }) } end

---The frame a rack is built in: its hinge at the hub's rim, z out along it, y along the mast away from the hub.
local function rackFrame(r, h, a, s)
    local out, up = { cos(a), 0, sin(a) }, { 0, s, 0 }
    return { o = { out[1] * r, s * h, out[3] * r }, x = HullSkin.cross(up, out), y = up, z = out }
end

---The open frame of a rack: four rails, a frame between every two rows, braced on its two sides.
local function rack(body, w, deep, long, rows)
    local skin, b = body.skin, 0.0055
    for _, q in ipairs({ -1, 1 }) do
        for _, y in ipairs({ b, deep - b }) do
            skin:bar({ q * (w - b), y, 0 }, { q * (w - b), y, long }, b, nil, y == b and body.main or Fitted.Hull)
        end
    end
    for i = 0, rows do
        local z, c = b + (long - 2 * b) * i / rows, b * (i % rows == 0 and 1 or 0.6)
        for _, y in ipairs({ b, deep - b }) do skin:bar({ -w + b, y, z }, { w - b, y, z }, c, nil, Fitted.Hull) end
        for _, q in ipairs({ -1, 1 }) do
            skin:bar({ q * (w - b), b, z }, { q * (w - b), deep - b, z }, c, nil, Fitted.Hull)
            if i < rows then
                local z1, odd = z + (long - 2 * b) / rows, i % 2 == 0
                skin:bar({ q * (w - b), odd and b or deep - b, z }, { q * (w - b), odd and deep - b or b, z1 },
                    b * 0.45, nil, Fitted.Dark)
            end
        end
    end
    -- The keel the crates hang on, its lamps, and a light at its tip.
    skin:beam(function(t) return { o = { 0, deep / 2, long * t }, x = X, y = Y, w = b * 1.1, h = deep / 2 - b } end,
        0, 1, Parts.BOX, { plain(Fitted.Dark) }, { k = 1, cap = true, straight = true })
    skin:beam(function(t) return { o = { 0, deep / 2, long - 0.004 + 0.016 * t }, x = X, y = Y, w = w * (1 - 0.3 * t),
        h = deep / 2 * (1 - 0.3 * t) } end, 0, 1, Parts.SLAB, { plain(Fitted.Accent) },
        { k = 1, cap = true, straight = true, capTone = Fitted.Hull })
    local e, builder = 2 * body.m, skin.builder
    builder:tagged(builder.Tag.Light + builder.Light.DimAmber, function()
        builder:panel({ -e, deep / 2, long + 0.012, 0, e, e }, { e, deep / 2, long + 0.012, 0, e, e })
    end)
end

---One crate in the middle of its cell, `long` out along its rack.
local function crate(body, at, w, h, long, tone)
    local skin, d = body.skin, body.d
    local far = skin.plainOnly
    skin:beam(function(t)
        -- Its ends drawn in as its make has them.
        local s = far and 1 or 1 - d.ends * max(0, 3 * math.abs(t - 0.5) - 0.5)
        return { o = { at[1], at[2], at[3] + long * (t - 0.5) }, x = X, y = Y, w = w * s, h = h * s }
    end, 0, 1, far and Parts.BOX or Parts[d.crate], { plain(tone) },
        { k = d.ends > 0 and not far and 3 or 1, cap = true, straight = far, capTone = tone })
    if far then return end
    -- The bands it is held by.
    for _, q in ipairs({ -0.28, 0.28 }) do
        skin:beam(function(t) return { o = { at[1], at[2], at[3] + long * (q + 0.07 * (t - 0.5)) }, x = X, y = Y,
            w = w * 1.05, h = h * 1.05 } end, 0, 1, Parts[d.crate], { plain(Fitted.Dark) }, { k = 1, cap = true })
    end
end

---The head at one end of the mast: an open ring on spokes that a large ship lays its nose in, lit within, claws round
---it. It has as many sides as its form's sections.
local function head(body, s, y, slim, rim)
    local skin, sides = body.skin, body.d.sides
    local flat, spokes = cos(pi / sides), sides % 4 == 0 and 4 or 3
    skin.builder:framed({ o = { 0, s * y, 0 }, x = X, y = { 0, 0, -s }, z = { 0, s, 0 } }, function()
        local r = 0.9 * rim / flat
        skin:turn({ { r, -0.018 }, { r, 0.02 }, { r * 0.88, 0.04 }, { r * 0.74, 0.022 }, { r * 0.76, -0.018 } },
            { plain(body.main), plain(Fitted.Hull), { row(1, "plain", { tone = Fitted.Dark }),
                row(0.5, "plain", { tone = Fitted.Window }), row(1, "plain", { tone = Fitted.Dark }) },
                plain(Fitted.Hull), plain(Fitted.Hull) }, { k = sides, a0 = pi / sides, a1 = pi / sides + 2 * pi })
        for i = 0, spokes - 1 do
            local a = i * 2 * pi / spokes
            local x, z, out = cos(a), sin(a), r * flat
            skin:bar({ x * slim * 0.7, z * slim * 0.7, 0 }, { x * out * 0.8, z * out * 0.8, 0 }, 0.014, 0.009,
                Fitted.Hull)
            skin:bar({ x * out * 0.86, z * out * 0.86, 0.02 }, { x * out * 1.02, z * out * 1.02, 0.1 }, 0.013, nil,
                body.main)
        end
    end)
end

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local builder, section = skin.builder, Parts[d.section]
    local hub, core, deep, long, rows = d.hub, d.core, d.deep, d.long, d.rows
    local rim = core + deep
    -- Folded, a rack lies `core` off the axis: no wider than its neighbours leave it.
    local w = min(d.wide, 0.94 * core * math.tan(pi / d.racks))
    local reach = hub + long

    -- The hub: its rims carry the hinges, its waist the docks.
    skin:beam(function(t)
        local far = math.abs(2 * t - 1)
        local r = rim * (0.86 + 0.14 * Parts.smooth((far - 0.7) / 0.2))
        return { o = { 0, hub * (2 * t - 1), 0 }, x = X, y = Z, w = r, h = r }
    end, 0, 1, section, { { row(1, "plate", { tone = main, length = 30 }), row(0.5, "windows", { across = 2 }),
        row(1, "plate", { tone = main, length = 30 }) }, plates(body, 24),
        { row(1, "plate", { length = 26 }), row(0.35, "trench", { depth = 3, pitch = 12 }),
            row(1, "plate", { length = 26 }) } }, { k = 20, cap = true, capTone = Fitted.Dark })
    for _, s in ipairs({ -1, 1 }) do
        -- The mast, and the head a large ship comes to with its nose.
        local slim = core * 0.62
        skin:beam(function(t) return { o = { 0, s * (hub * 0.9 + (reach + 0.045 - hub * 0.9) * t), 0 }, x = X, y = Z,
            w = slim, h = slim } end, 0, 1, section, { plates(body, 20), { row(1, "plate", { length = 24 }),
            row(0.6, "windows", { across = 1 }), row(1, "plate", { length = 24 }) },
            { row(1, "ribs", { pitch = 16, depth = 2 }) } }, { k = 14, cap = true })
        head(body, s, reach + 0.03, slim, rim)
        -- Two docks on either flank, on short collars.
        for _, q in ipairs({ -1, 1 }) do
            local y, out = s * hub * 0.46, rim + 0.05
            skin:beam(function(t) return { o = { q * (rim * 0.5 + (out - rim * 0.5) * t), y, 0 }, x = Y, y = Z,
                w = hub * 0.4, h = 0.1 } end, 0, 1, Parts.SLAB, { plates(body, 20), { row(1, "plate", { tone = main,
                    length = 20 }) }, plates(body, 20), { row(1, "windows", { across = 1 }) } }, { k = 4, cap = true })
            dock(body, { q * (out + 0.004), y, 0 }, { q, 0, 0 }, hub * 0.36, 0.085)
        end
    end

    -- The racks, and the cells in them.
    local cells, columns, tiers = {}, max(1, floor(2 * w / 0.1 + 0.5)), max(1, floor(deep / 0.085 + 0.5))
    local rng = RNG.Create(d.mix)
    for _, s in ipairs({ -1, 1 }) do
        for i = 0, d.racks - 1 do
            -- Those at one end half a turn from the others': an odd number leaves the mast in the hull's middle.
            local frame = rackFrame(rim, hub, d.turn + (s < 0 and pi or 0) + i * 2 * pi / d.racks, s)
            builder:framed(frame, function()
                -- Its hinge: a knuckle either side on the hub's rim.
                for _, q in ipairs({ -1, 1 }) do
                    skin:bar({ q * w * 0.55, 0, -0.03 }, { q * w * 0.55, 0, 0.012 }, w * 0.16, 0.014, Fitted.Dark)
                end
                -- They open one after another, both ends alike.
                local from = d.lag * i / d.racks
                Movers.moving(body, { 0, 0, 0 }, X, { kind = "rack",
                    fold = { angle = -pi / 2, from = from, to = from + 1 - d.lag } },
                    function() rack(body, w, deep, long, rows) end)
            end)
            for r = 0, rows - 1 do
                for c = 0, columns - 1 do
                    for k = 0, tiers - 1 do
                        -- Filled from the hub out, with gaps, as goods come and go.
                        cells[#cells + 1] = { frame = frame, r = r, c = c, k = k, tone = TONES[rng:getInt(1, #TONES)],
                            order = r + rng:getUniform() * d.scatter, i = #cells }
                    end
                end
            end
        end
    end
    table.sort(cells, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.i < b.i
    end)
    -- A cell's size, and how much of it its crate fills.
    local cw, ch, cl, n = 2 * w / columns, deep / tiers, long / rows, min(d.loads, #cells)
    for i = 1, n do
        builder:part({ 0, 0, 0 }, { 0, 1, 0 }, { kind = "load", load = (i - 1) / n }, function()
            for j = floor((i - 1) * #cells / n) + 1, floor(i * #cells / n) do
                local cell = cells[j]
                builder:framed(cell.frame, function()
                    crate(body, { -w + cw * (cell.c + 0.5), ch * (cell.k + 0.5), cl * (cell.r + 0.5) }, cw * 0.4,
                        ch * 0.38, cl * 0.8, cell.tone)
                end)
            end
        end)
    end

    -- A crane on one face of the hub, a sensor on the other: small ones, their detail with them.
    skin:larger(0.3, function()
        Movers.crane(body, { 0, 0, rim * 0.84 }, Z, X, 0.06, 1)
        Movers.sensor(body, { 0, 0, -rim * 0.84 }, { 0, 0, -1 }, 0.05)
    end)
end

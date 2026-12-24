-- A blade tower through turning wheels on swept spokes, a still dock ring above them.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, BLADE, FLAT, X, Y, Z, smooth, row, plates = Parts.HEX, Parts.BLADE, Parts.FLAT, Parts.X, Parts.Y, Parts.Z,
    Parts.smooth, Parts.row, Parts.plates
local dock, mounts, tower = Parts.dock, Parts.mounts, Parts.tower
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local builder = skin.builder
    local span = d.top + d.bottom
    local function wide(z)
        if z > 0.1 then return d.blade * (1 - d.slim * smooth((z - 0.1) / max(d.top - 0.1, 0.1))) end
        return d.blade * (0.19 + 0.81 * smooth((z + d.bottom) / (d.bottom + 0.1)) ^ 1.35)
    end
    local step = { row(1, "step", { tone = main, length = 150, height = 7, inset = 0.2, run = 520 }) }
    local side = { row(2.4, "step", { tone = main, length = 120, height = 6, run = 430 }),
        row(1.2, "trench", { depth = 10, pitch = 90 }), row(2, "plate", { length = 120, across = 1 }) }
    local middle = { row(1.2, "plate", { tone = main, length = 120, across = 1 }), row(0.9, "windows", { across = 3 }),
        row(0.35, "line"), row(0.9, "windows", { across = 3 }), row(1.2, "plate", { tone = main, length = 120,
            across = 1 }) }
    -- One blade, or two side by side.
    local apart = d.twin and d.blade * 0.62 or 0
    for _, q in ipairs(d.twin and { -1, 1 } or { 0 }) do
        local short, slim = q == 1 and d.top * 0.3 or 0, d.twin and 0.55 or 1
        skin:beam(function(t)
            local z = -d.bottom + (span - short) * t
            return { o = { 0, q * apart, z }, x = X, y = Y, w = wide(z), h = wide(z) * d.thick * slim }
        end, 0, 1, BLADE, { step, side, middle, side, step, step, side, middle, side, step }, { k = 40, cap = true })
    end
    -- Fins carry the tower's line on past its top.
    local tip = wide(d.top)
    if d.fins and not d.twin then
        for _, s in ipairs({ -1, 1 }) do
            skin:beam(function(t)
                return { o = { s * tip * (1.02 - 0.35 * t), 0, d.top - 0.05 + 0.3 * t * (s > 0 and 1 or 0.62) },
                    x = X, y = Y,
                    w = 0.013 * (1 - 0.75 * t), h = 0.026 * (1 - 0.6 * t) }
            end, 0, 1, HEX, { step }, { k = 6, cap = true })
        end
    end
    skin:needle({ 0, -apart, d.top - 0.01 }, { 0, -apart, d.top + 0.36 }, 0.004)
    skin:needle({ 0, 0, -d.bottom + 0.01 }, { 0, 0, -d.bottom - 0.16 }, 0.003)

    for _, at in ipairs({ { "line", 0.42 }, { "pdUp", 0.54 }, { "pdDown", 0.24 }, { "heavyTop", 0.1 },
        { "heavyBottom", -0.18 } }) do
        local what, z = at[1], at[2]
        if z < d.top - 0.05 then mounts(body, what, { wide(z) * 0.7, -apart, z }, X, wide(z) * 0.3 + 0.03) end
    end

    -- A wheel at height `z`: its collar, rim and swept spokes, turning as one. What the station runs glazes and
    -- opens its rim.
    local function wheel(z, r, w, turn)
        local h = w * 0.5
        local g = d.blade + 0.02
        skin:turn({ { g, z - 0.05 }, { g + 0.035, z - 0.03 }, { g + 0.05, z - 0.012 }, { g + 0.05, z + 0.012 },
            { g + 0.035, z + 0.03 }, { g, z + 0.05 } }, { plates(body, 60), { row(1, "windows", { across = 1 }) },
                { row(1, "line") },
            { row(1, "windows", { across = 1 }) }, plates(body, 60) }, { open = true, solid = true })
        local inner = body.bays[1] or { kind = "glass" }
        for _, b in ipairs(body.bays) do if b.kind == "glass" then inner = b end end
        local function rim(a0, a1)
            skin:turn({ { r + w, z - h * 0.35 }, { r + w, z + h * 0.35 }, { r + w * 0.62, z + h },
                { r - w * 0.55, z + h },
            { r - w, z + h * 0.3 }, { r - w, z - h * 0.3 }, { r - w * 0.55, z - h }, { r + w * 0.62, z - h } }, {
            { row(1, "plate", { tone = main, length = 120, across = 1 }), row(1.5, "windows", { across = 2 }),
                row(1, "plate", { tone = main, length = 120, across = 1 }) },
            plates(body, 160),
            { row(1.4, "plate", { tone = main, length = 140, across = 1 }), row(0.8, "trench", { depth = 8,
                pitch = 100 }),
                row(1.8, "step", { tone = main, length = 110, height = 6, run = 330 }), row(0.3, "line"),
                row(0.6, "plate", { length = 90, across = 1 }) },
            { row(1, inner.kind, inner) }, { row(1, "windows", { across = 2 }) }, plates(body, 120, Fitted.Hull),
            { row(2, "plate", { length = 130, across = 1 }), row(1, "trench", { depth = 8 }),
                row(2, "plate", { length = 130, across = 1 }) },
            plates(body, 160, Fitted.Hull) }, { a0 = a0, a1 = a1, k = math.ceil(144 * (a1 - a0) / (2 * pi)),
                cap = d.gap > 0 })
        end
        -- Whole, or an arc held by each spoke.
        local held = 2 * pi / d.spokes
        for i = 0, d.gap > 0 and d.spokes - 1 or 0 do
            local a = i * held + 0.3 + turn * d.sweep
            if d.gap > 0 then rim(a - (held - d.gap) / 2, a + (held - d.gap) / 2) else rim(0, 2 * pi) end
        end
        for i = 0, d.spokes - 1 do
            local a0 = i * 2 * pi / d.spokes + 0.3
            local function at(t)
                local q, a = d.blade + 0.03 + (r - w * 0.7 - d.blade - 0.03) * t, a0 + turn * d.sweep * t ^ 1.35
                return { q * cos(a), q * sin(a), z }
            end
            skin:beam(function(t)
                local v = HullSkin.unit(HullSkin.sub(at(min(t + 0.01, 1)), at(max(t - 0.01, 0))))
                return { o = at(t), x = { -v[2], v[1], 0 }, y = Z,
                    w = 0.05 * (1 - 0.55 * smooth(t * 1.25)) + 0.022 * smooth((t - 0.8) / 0.2),
                    h = 0.0155 * (1 - 0.35 * t) }
            end, 0, 1, FLAT, { plates(body, 150), { row(1, "plate", { tone = main, length = 130, across = 1 }),
                row(0.35, "line"), row(1, "plate", { tone = main, length = 130, across = 1 }) }, plates(body, 150) },
                    { k = 28 })
        end
    end
    local function turning(z, r, w, sign)
        builder:part({ 0, 0, 0 }, { 0, 0, 1 }, { kind = "ring", gravity = 0.6, sign = sign }, function() wheel(z, r,
            w, sign) end)
    end
    turning(0, d.wheel, d.wheelWidth, 1)
    if d.wheels > 1 then turning(d.secondAt, d.wheel * d.nested, d.wheelWidth * 0.8, -1) end
    if d.wheels > 2 then turning(d.secondAt * 1.75, d.wheel * d.nested ^ 2, d.wheelWidth * 0.65, 1) end

    -- The still dock ring, open at one end, its berths round it: most look aside, where no large berth's space closes
    -- their way in.
    local r, z = d.dockRing, d.dockAt
    local open = d.dockGap - pi / 2
    skin:turn({ { r + 0.02, z - 0.006 }, { r + 0.02, z + 0.006 }, { r + 0.004, z + 0.013 }, { r - 0.02, z + 0.008 },
        { r - 0.02, z - 0.008 }, { r + 0.004, z - 0.013 } }, { { row(1, "windows", { across = 1 }) }, plates(body, 80),
        { row(2, "plate", { tone = main, length = 80 }), row(0.6, "line") }, { row(1, "windows", { across = 1 }) },
        plates(body, 80, Fitted.Hull), plates(body, 80, Fitted.Hull) },
        { a0 = open, a1 = pi - open, k = 80, cap = true })
    for i = 0, 2 do
        local a = i * pi / 2
        local c, s = cos(a), sin(a)
        skin:beam(function(t)
            local q = wide(z) * 0.5 + (r - 0.015 - wide(z) * 0.5) * t
            return { o = { c * q, s * q, z }, x = { -s, c, 0 }, y = Z, w = 0.017 - 0.007 * t, h = 0.007 }
        end, 0, 1, HEX, { plates(body, 120) }, { k = 6 })
    end
    -- One in two may look along a large berth's space, which closes it.
    local berths = math.max(d.berths, 6)
    for i = 0, berths - 1 do
        local a = open + 0.25 + i * (2 * pi - 2 * d.dockGap - 0.5) / (berths - 1)
        local c, s = cos(a), sin(a)
        dock(body, { c * (r + 0.045), s * (r + 0.045), z }, { c, s, 0 }, 0.024, 0.016)
    end
end

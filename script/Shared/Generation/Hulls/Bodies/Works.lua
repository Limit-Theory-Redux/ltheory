-- One heavy works, its plan a cross: tanks in its own frame at one end, piers out to both sides at the other, radiators
-- off one flank of its hall and its plant off the other.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local BLOCK, ROUND, BOX_SECTION, X, Y, Z, row, along, plates = Parts.BLOCK, Parts.ROUND, Parts.BOX, Parts.X, Parts.Y,
    Parts.Z, Parts.row, Parts.along, Parts.plates
local dock, mounts, tower = Parts.dock, Parts.mounts, Parts.tower
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

return function(body)
    local skin, d = body.skin, body.d
    local G, T, L = d.girth, d.height, d.hall
    -- Two hulls stand `apart` from one another: `E` is how much farther out that puts each.
    local E = d.double and G * d.apart or 0
    local plain = { row(1, "plate", { width = 45, length = 60 }) }
    local bayA = body.bays[1] or { kind = "trench", depth = 20, pitch = 60 }
    local bayB = body.bays[2] or { kind = "trench", depth = 16 }
    local deckTop = { row(1, "plate", { length = 60, width = 45 }), row(0.9, "trench", { depth = 20, pitch = 60,
        each = 500 }),
        row(1.3, "plate", { length = 50, width = 40 }), row(0.5, "trench", { depth = 16, each = 400 }),
        row(0.8, "plate", { length = 60, width = 40 }) }
    local flank = { row(1, "plate", { length = 50, width = 40 }), row(0.7, "windows", { across = 2 }),
        row(0.8, bayA.kind, bayA), row(0.6, bayB.kind, bayB), row(1, "plate", { length = 50, width = 40 }) }
    -- Its hull: one mass, stepped in from the hall both ways.
    local y0 = -0.18
    local steps = { { y0 - 0.37 * d.stern - 0.05, G * 0.58, T * 0.56 }, { y0 - 0.37 * d.stern, G * 0.72, T * 0.7 },
        { y0 - 0.02, G * 0.85,
        T * 0.8 },
        { y0, G, T }, { y0 + L, G, T }, { y0 + L + 0.02, G * 0.81, T * 0.87 }, { y0 + L + 0.17, G * 0.77, T * 0.84 },
        { y0 + L + 0.21, G * 0.64, T * 0.7 } }
    -- One hull, or two abreast that its frames join, one of them shorter.
    for _, q in ipairs(d.double and { -1, 1 } or { 0 }) do
        local slim, x = q == 0 and 1 or 0.55, q * (G * 0.55 + E)
        for i = q == 1 and 3 or 1, #steps - 1 do
            local a, b = steps[i], steps[i + 1]
            skin:beam(function(t)
                return { o = { x, a[1] + (b[1] - a[1]) * t, 0 }, x = X, y = Z, w = (a[2] + (b[2] - a[2]) * t) * slim,
                    h = a[3] + (b[3] - a[3]) * t }
            end, 0, 1, BLOCK, { plain, deckTop, plain, flank, plain, deckTop, plain, flank }, { k = 6, cap = true })
        end
    end
    local fore = steps[#steps][1]
    local longSide = d.portSide and -1 or 1
    -- Upper works: a second hall over the first.
    if d.upper > 0 then
        local w, y1 = G * 0.62 + E, y0 + L * (0.35 + 0.65 * d.upperAt)
        skin:beam(function(t) return { o = { 0, y1 - L * 0.62 + (L * 0.62 + 0.06) * t, T * 0.8 + d.upper / 2 }, x = X,
            y = Z, w = w, h = d.upper / 2 + T * 0.2 } end, 0, 1, BLOCK, { plain, deckTop, plain, flank, plain, deckTop,
                plain, flank }, { k = 8, cap = true })
    end
    -- Frames girdle the hall, low heat vaults between them.
    local n = d.frames
    for i = 0, n - 1 do
        local y = y0 + 0.01 + (L - 0.032) * i / (n - 1)
        skin:beam(function(t) return { o = { 0, y + 0.012 * t, 0 }, x = X, y = Z, w = G * 1.07 + E, h = T * 1.1 } end,
            0,
            1, BLOCK,
            { { row(1, "plain", { tone = Fitted.Accent }) }, { row(1, "plain") }, { row(1, "plain") }, { row(1,
                "plain") } },
            { k = 1, cap = true, capTone = Fitted.Hull })
        if i < n - 1 then
            local half = (L - 0.032) / (n - 1) / 2
            for _, q in ipairs({ -1, 1 }) do
                skin:beam(function(t)
                    local a = pi * t
                    return { o = { q * (G * 0.3 + E) - cos(a) * G * 0.2, y + half + 0.006, T + sin(a) * 0.026 }, x = Y,
                        y = { -cos(a), 0, sin(a) }, w = half * 0.62, h = 0.006 }
                end, 0.02, 0.98, BOX_SECTION, { { row(1, "fins", { pitch = 14, height = 3 }) }, { row(1, "plain") } },
                    { k = 10, cap = true, straight = true })
            end
        end
    end
    -- Tanks in a cradle along the flanks of its stern: round ones, or long ones lying along it. None beside a plant,
    -- which spreads out over that flank.
    local shell = { row(1, "plate", { length = 36, across = 1, height = 1 }) }
    for _, q in ipairs(body.plant and { longSide } or { -1, 1 }) do
        local r = min(d.tankSize, 0.21 * d.stern / d.tanks)
        local x = q * (G * 0.8 + E + r)
        for i = 0, d.long and -1 or d.tanks - 1 do
            local y = y0 - 0.04 - r - i * r * 2.25
            local points = {}
            for k = 0, 8 do points[k + 1] = { r * sin(k * pi / 8), r * cos(k * pi / 8) } end
            skin:turn(points, { shell, shell, shell, { row(1, "plain", { tone = Fitted.Light }) },
                { row(1, "plain", { tone = Fitted.Accent }) }, shell },
                { open = true, solid = true, c = { x, y, 0 }, k = 32 })
            skin:bar({ x, y, -r * 1.6 }, { x, y, r * 1.6 }, 0.004, nil, Fitted.Dark)
        end
        if d.long then
            local reach = d.tanks * r * 2.25
            for _, z in ipairs({ -1, 1 }) do
                skin:beam(function(t)
                    local e = r * 0.72 * math.sqrt(max(0.04, 1 - (2 * t - 1) ^ 10))
                    return { o = { x, y0 - 0.05 - reach * t, z * r * 0.76 }, x = X, y = Z, w = e, h = e }
                end, 0, 1, ROUND, { shell, shell, { row(1, "plate", { length = 30, across = 1, height = 1,
                    tone = Fitted.Light }) } }, { k = 20, cap = true })
            end
        end
        local a, b = y0 - 0.02, y0 - 0.06 - d.tanks * r * 2.25
        skin:lattice({ x + q * r * 1.45, b, 0 }, { x + q * r * 1.45, a, 0 }, 0.02, 0.0032)
        for _, z in ipairs({ -1, 1 }) do
            skin:bar({ x, b, z * r * 1.55 }, { x, a, z * r * 1.55 }, 0.0045)
            skin:bar({ x, b, z * r * 1.55 }, { x + q * r * 1.45, b, 0 }, 0.0035)
        end
        -- Radiators on one yoke: flat in the plane, edge-on to the star, or raised or lowered (`cant`).
        if q == longSide then
            local root, across = G * 0.9 + E, 0.36 / d.radiators
            local mid = y0 + L / 2
            -- Steep ones stand one up, one down.
            local cx, cz = q * cos(d.cant), sin(d.cant) * (math.abs(d.cant) > 1 and q or 1)
            local function out(o, y) return { q * root + cx * o, y, cz * o } end
            skin:bar(out(-0.02, mid), out(0.15, mid), 0.014, nil, Fitted.Dark)
            for j = 0, d.radiators - 1 do
                local y = mid + (j - (d.radiators - 1) / 2) * across
                local face = { row(0.1, "plain"), row(1, "fins", { pitch = 18, height = 2 }), row(0.12, "plain"),
                    row(1, "fins", { pitch = 18, height = 2 }), row(0.1, "plain") }
                skin:beam(function(t) return { o = out(0.15 + d.span * t, y), x = Y, y = { -cz * q, 0, cx * q },
                    w = across * 0.44, h = 0.0055 } end, 0, 1, BOX_SECTION, { face, { row(1, "plain") } },
                    { k = 8, cap = true, straight = true })
            end
            skin:bar(out(0.15, mid - 0.19), out(0.15, mid + 0.19), 0.007)
            skin:bar(out(0.15 + d.span, mid - 0.19), out(0.15 + d.span, mid + 0.19), 0.004, nil, Fitted.Accent)
        end
    end
    -- Two hulls stand in one yoke across their sterns.
    local stern = steps[1][1]
    if d.double then
        skin:beam(function(t) return { o = { (2 * t - 1) * (G * 0.6 + E), stern + 0.1, 0 }, x = Y, y = Z,
            w = 0.07, h = T * 0.42 } end, 0, 1, BLOCK, { plain, deckTop, plain, flank }, { k = 10, cap = true })
    end
    -- Its kind's plant out from the hall's flank, across the hull, or a furnace on a boom there, away from the crew:
    -- at its stern it would be a ship's engine.
    local wall, mid = -longSide * (G * 1.05 + E), y0 + L / 2
    if body.plant then
        body.plantAt = { o = { wall, mid, 0 }, d = { -longSide, 0, 0 } }
    else
        local far = wall - longSide * d.boom
        skin:lattice({ wall + longSide * 0.03, mid, 0 }, { far, mid, 0 }, 0.03, 0.0042)
        skin:turn({ { 0, 0.06 }, { 0.03, 0.058 }, { 0.06, 0.05 }, { 0.078, 0.02 }, { 0.078, -0.02 }, { 0.06, -0.05 },
            { 0.03, -0.058 },
            { 0, -0.06 } }, { { row(1, "line", { tone = Fitted.Accent }) }, plates(body, 30), { row(1, "fins",
                { pitch = 9 }) },
            { row(1, "windows", { across = 2, tone = Fitted.Accent }) }, { row(1, "fins", { pitch = 9 }) }, plates(body,
                30),
            plates(body, 30) }, { open = true, solid = true, c = { far - longSide * 0.05, mid, 0 }, k = 36 })
    end
    -- The crew tower, forward or aft, off the middle, and a lesser one under it.
    local tx, ty = d.double and (d.tower > 0 and 1 or -1) * (G * 0.5 + E) or d.tower, d.aft and y0 - 0.16 or fore - 0.17
    if d.aft and tx > 0 then tx = -tx end
    for _, q in ipairs({ 1, -0.6 }) do
        local z = q > 0 and T * 0.7 or -T * 0.7
        skin:beam(function(t) return { o = { tx, ty + 0.02 * t, z + q * d.towerHigh * t }, x = X, y = Y,
            w = 0.075 - 0.02 * t, h = 0.05 - 0.012 * t } end, 0, 1, BLOCK, { { row(1, "windows", { across = 2 }),
                row(0.5, "plate", { length = 30 }), row(1, "windows", { across = 2 }) } }, { k = 5, cap = true })
    end
    local top = T * 0.7 + d.towerHigh - 0.005
    skin:needle({ tx, ty + 0.02, top }, { tx, ty + 0.03, top + 0.25 }, 0.004)
    skin:needle({ tx + 0.03, ty, top }, { tx + 0.03, ty, top + 0.12 }, 0.0025)
    Movers.sensor(body, { tx, ty + 0.02, -T * 0.7 - 0.6 * d.towerHigh + 0.005 }, { 0, 0, -1 }, 0.03)
    -- A crane at the root of its piers, over what they hold.
    Movers.crane(body, { d.double and longSide * (G * 0.55 + E) or 0, fore - 0.05, T * 0.62 }, Z, Y, 0.05, longSide)
    local side, deck = G * (d.double and 0.5 or 0.4) + E, T * 0.7
    for _, at in ipairs({ { "line", y0 + L + 0.045 }, { "pdUp", y0 - 0.05 }, { "heavyTop", y0 - 0.26 * d.stern } }) do
        local what, y = at[1], at[2]
        mounts(body, what, { side, y, deck }, Z, T * 0.12 + 0.02)
    end
    for _, at in ipairs({ { "pdDown", y0 - 0.07 }, { "heavyBottom", y0 + L + 0.045 } }) do
        local what, y = at[1], at[2]
        mounts(body, what, { side, y, -deck }, { 0, 0, -1 }, T * 0.12 + 0.02)
    end
    -- Piers of unlike length out to either side of its other end, docks along their outer sides and at their tips.
    local head = fore - 0.075
    for _, q in ipairs(d.piers == 1 and { longSide } or { -1, 1 }) do
        local root = G * (d.double and 0.7 or 0.55) + E
        local out = G * (d.double and 1.1 or 0.8) + E + (q == longSide and d.pierLong or d.pierShort)
        skin:beam(function(t) return { o = { q * (root + (out - root) * t), head, -0.02 }, x = Y, y = Z, w = 0.036,
            h = 0.03 } end, 0, 1,
            BLOCK, { plain, { row(1, "plate", { length = 40 }), row(1, "trench", { depth = 9, each = 300 }), row(1,
                "plate", { length = 40 }) },
                plain, { row(1, "ribs", { pitch = 30 }) } }, { k = 10, cap = true })
        dock(body, { q * (out + 0.006), head, -0.02 }, { q, 0, 0 }, 0.036, 0.024)
        for j = 0, 3 do
            local x = out - 0.06 - 0.13 * j
            if x > G * (d.double and 1.1 or 0.85) + E + 0.03 then
                dock(body, { q * x, head + 0.046, -0.02 }, { 0, 1, 0 }, 0.045, 0.024)
            end
        end
    end
    for _, q in ipairs(d.double and { -1, 1 } or { 0 }) do
        if q ~= 1 then dock(body, { q * (G * 0.55 + E), fore + 0.004, 0 }, { 0, 1, 0 }, 0.036, 0.024) end
    end
end

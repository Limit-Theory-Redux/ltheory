-- A grown giant: a long arched body under shells that overlap down its back, a hooded head with jaws, ribs under it,
-- fins that trail, siphons for drives: a capital ship.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local CapitalParts = require("Shared.Generation.Hulls.Ships.CapitalParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, ROUND, Z, smooth, row, plates = BodyParts.HEX, BodyParts.ROUND, BodyParts.Z, BodyParts.smooth, BodyParts.row,
    BodyParts.plates
local abs, max, min, cos, sin, pi = math.abs, math.max, math.min, math.cos, math.sin, math.pi

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local fore, tail = -1 + d.jaw, 0.84
    -- The body: broad behind the head, a waist, a second swell, drawn down to its tail.
    local function swell(z)
        local t = max(0, min(1, (z - fore) / (tail - fore)))
        local first = sin(pi * min(1, t / d.waistAt)) * (t < d.waistAt and 1 or 0)
        local second = t >= d.waistAt and sin(pi * (0.08 + 0.92 * (t - d.waistAt) / (1 - d.waistAt)) * 0.86) or 0
        return d.waist + (1 - d.waist) * max(first, second * d.second) ^ 0.8
    end
    local function drawn(z)
        return swell(z) * (1 - 0.35 * smooth((z - 0.55) / 0.3)) * (0.7 + 0.3 * smooth((z - fore) / 0.16))
    end
    local function w(z) return d.width * drawn(z) end
    local function h(z) return d.height * drawn(z) end
    local function lift(z) return d.arch * (1 - z * z) - d.arch * 0.5 end
    -- (Plain over its back, where its shells lie.)
    local hidden, faces = { row(1, "plain", { tone = Fitted.Hull }) }, {}
    for i = 1, 6 do faces[i] = hidden end
    for i = 7, 12 do
        faces[i] = (i == 7 or i == 12) and { row(1, "windows", { across = 2 }), row(1, "ribs", { pitch = 40,
            depth = 12 }) }
            or i % 2 == 0 and { row(1, "ribs", { pitch = 40, depth = 12 }) } or plates(body, 120)
    end
    ShipParts.fuselage(body, fore, tail, w, h, lift, { k = 34, section = ROUND, faces = faces })
    -- Its shells, fore over aft: each an arch over its back, lifting toward its hind edge.
    local n, wrap = d.shells, d.wrap * pi / 180
    local z0, z1 = fore + 0.02, tail - 0.04
    local long = (z1 - z0) / n
    local function shell(i, t)
        local z = z0 + long * (i - 1) + long * 1.42 * t
        local by = 1.03 + d.flare * smooth(t) + (i == 1 and 0.05 or 0)
        return z, w(z) * by, h(z) * by
    end
    local armour, edge = { row(1, "step", { tone = main, length = 80, height = 7, run = 300 }) },
        { row(1, "plain", { tone = main }) }
    -- Each is smooth where the next one lies over it, a seam of lights between its lobes; its hind edge is scaled.
    local smoothed = { row(1, "plain", { tone = main }), row(0.1, "windows", { across = 1 }),
        row(0.5, "plain", { tone = main }), row(0.12, "trench", { depth = 5 }), row(0.5, "plain", { tone = main }),
        row(0.1, "windows", { across = 1 }), row(1, "plain", { tone = main }) }
    local lobes = 7
    local function shellPart(i, t0, t1, over, faces, k)
        for q = 0, lobes - 1 do
            local a0, a1 = pi / 2 - wrap + 2 * wrap * q / lobes, pi / 2 - wrap + 2 * wrap * (q + 1) / lobes
            body.skin:sweep(function(t)
                local z, rx, ry = shell(i, t)
                -- Its hind edge is drawn back at the middle, in points.
                local function at(a, off)
                    local back = z + d.point * long * smooth(t) * (0.5 - abs(a - pi / 2) / wrap)
                    return { cos(a) * (rx + over - off), lift(z) + sin(a) * (ry + over - off), min(back, 0.95) }
                end
                local thick = over + d.height * (0.04 + 0.08 * smooth(t))
                return { at(a0, 0), at(a1, 0), at(a1, thick), at(a0, thick) }
            end, t0, t1, faces, { k = k, cap = true, capTone = Fitted.Hull })
        end
    end
    local under = { row(1, "ribs", { pitch = 40, depth = 5 }) }
    for i = 1, n do
        shellPart(i, 0, 0.84, 0, { smoothed, edge, under, edge }, 6)
        body.skin:larger(1.05, function()
            shellPart(i, 0.78, 1, d.height * 0.018, { armour, edge, under, edge }, 4)
        end)
    end
    -- The head's hood and what it hides, a lit maw.
    local r = min(w(fore), h(fore))
    body.skin:turn({ { r * 0.72, 0.03 }, { r * 1.02, 0.03 }, { r * 1.06, -0.03 }, { r * 0.86, -0.05 }, { r * 0.62,
        0.01 },
        { r * 0.3, -0.02 }, { 0, -0.03 } }, { plates(body, 60), plates(body, 60), { row(1, "fins", { pitch = 14 }) },
        { row(1, "ribs", { pitch = 30, depth = 6 }), row(0.3, "windows", { across = 1 }) },
        { row(1, "plain", { tone = Fitted.Accent }) }, { row(1, "plain", { tone = Fitted.Dark }) } },
        { open = true, solid = true, c = { 0, lift(fore), fore }, k = 40 })
    for i = 0, d.jaws - 1 do
        local a = pi / 2 + (d.jaws == 3 and pi or pi / d.jaws) + i * 2 * pi / d.jaws
        local c, s = cos(a), sin(a)
        body.skin:larger(1.5, function()
            body.skin:beam(function(t)
                local q = 0.8 + d.gape * sin(pi * min(1, t * 1.02)) - 0.42 * t * t
                return { o = { c * w(fore) * q, lift(fore) + s * h(fore) * q, fore + 0.14 - (d.jaw + 0.14) * t },
                    x = { -s, c, 0 }, y = { c, s, 0 }, w = d.width * d.jawWide * (1 - 0.8 * smooth(t)),
                    h = d.width * d.jawWide * 0.55 * (1 - 0.72 * smooth(t)) }
            end, 0, 1, HEX, { armour, plates(body, 90), armour, plates(body, 90, Fitted.Hull), { row(1, "ribs",
                { pitch = 26, depth = 6 }) }, plates(body, 90, Fitted.Hull) }, { k = 18, cap = true,
                capTone = Fitted.Accent })
        end)
    end
    -- Ribs under it, open to space.
    for i = 1, d.ribs do
        local z = fore + (tail - fore) * (0.2 + 0.6 * (i - 0.5) / d.ribs)
        for _, s in ipairs({ -1, 1 }) do
            body.skin:beam(function(t)
                local a = -0.15 - (pi / 2 - 0.3) * t
                local out = 1.06 + d.belly * sin(pi * t)
                return { o = { s * cos(a) * w(z) * out, lift(z) + sin(a) * h(z) * out, z + 0.05 * t }, x = Z,
                    y = { s * cos(a), sin(a), 0 }, w = 0.013 * (1 - 0.5 * t), h = 0.01 * (1 - 0.4 * t) }
            end, 0, 1, HEX, { { row(1, "plate", { tone = main, length = 40, across = 1 }) } }, { k = 10, cap = true })
        end
    end
    -- Its reactors, a row of hearts half sunk in its belly, behind the ribs.
    for i = 1, body.reactors or 0 do
        local each = (tail - fore) * 0.6 / body.reactors
        local z = fore + (tail - fore) * 0.2 + each * (i - 0.5)
        local r = min(w(z), h(z)) * 0.55
        CapitalParts.reactor(body, 0, lift(z) - h(z) * 0.8, z, r, min(each * 0.92, r * 3))
    end
    -- Fins from under its shells, trailing, and a comb along its back.
    for i = 1, d.fins do
        local z = fore + (tail - fore) * (d.finAt + (0.82 - d.finAt) * (i - 0.5) / d.fins)
        local by = 1 - 0.18 * (i - 1)
        body.skin:larger(1.7, function()
            ShipParts.wings(body, { x = w(z) * 0.8, y = lift(z) - h(z) * 0.1, z = z, span = d.fin * by,
                root = d.finRoot * by, tip = 0.03, sweep = min(d.fin * d.trail * by, 0.98 - z),
                rise = d.fin * d.curl * by, thick = d.height * 0.12, curve = 2 })
        end)
    end
    for i = 1, d.comb do
        local z = z0 + long * (i * n / (d.comb + 1))
        local _, _, high = shell(1, 0)
        high = max(high, h(z) * 1.05)
        ShipParts.fins(body, { x = 0, y = lift(z) + h(z) * 1.05, z = z, high = d.height * 0.5, root = 0.14, tip = 0.02,
            sweep = 0.14, thick = 0.01 })
    end
    -- Its drives: siphons round its tail, their mouths flared.
    local count = body.engines
    r = min(w(tail), h(tail)) * 0.5
    for i = 1, count do
        local a = pi / 2 + (count % 2 == 1 and 0 or pi / count) + (i - 1) * 2 * pi / count
        local x, y = cos(a) * w(tail) * 0.72, lift(tail) + sin(a) * h(tail) * 0.72
        if x > -1e-6 then
            x = x < 1e-4 and 0 or x
            for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
                body.skin:beam(function(t)
                    local e = 1 - 0.3 * sin(pi * t)
                    return { o = { s * x * (0.7 + 0.3 * smooth(t)),
                        lift(tail) + (y - lift(tail)) * (0.7 + 0.3 * smooth(t)),
                        tail - 0.12 + 0.2 * t }, x = BodyParts.X, y = BodyParts.Y, w = r * e, h = r * e }
                end, 0, 1, ROUND, { { row(1, "ribs", { pitch = 24, depth = 6 }) } }, { k = 8, cap = true,
                    capTone = Fitted.Dark })
            end
            ShipParts.engine(body, x, y, tail + 0.1, r * 0.92, 0)
        end
    end
    -- Guns between the shells: along its back, down its flanks and under it, no two kinds level with each other.
    local guns = { heavy = {}, line = {}, ["point-defense"] = {} }
    for i = 1, n do
        local function on(a, t, list)
            local z, rx, ry = shell(i, t)
            list[#list + 1] = { cos(a) * rx, lift(z) + sin(a) * ry, z, n = { cos(a) / rx, sin(a) / ry, 0 } }
        end
        local low = pi / 2 - wrap * 0.92
        on(1.12, 0.45, guns.heavy)
        on((1.12 + low) / 2, 0.72, guns.line)
        on(low, 0.3, guns["point-defense"])
    end
    return { guns = guns, top = function(z, u) return w(z) * u, lift(z) + h(z), w(z) end }
end

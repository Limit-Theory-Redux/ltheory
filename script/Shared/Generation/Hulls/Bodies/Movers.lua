-- What moves on a station (`HullBuilder:part`, driven by `StationMotionSystem`): round rings that turn for their
-- crews' weight, and works that turn, swing or run on rails at a steady pace. Nothing but a round ring turns for
-- weight: its floor alone stays level as it goes. How large, how fast and of what make they are is the station's own
-- (`movers` in `Config/Gen/Rulesets/Stations/StationBodies`, in `body.move`).

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local BLOCK, SLAB, FLAT, X, Y, Z, row, plates = Parts.BLOCK, Parts.SLAB, Parts.FLAT, Parts.X, Parts.Y, Parts.Z,
    Parts.row, Parts.plates
local cos, sin, pi = math.cos, math.sin, math.pi

---@class StationMovers
local Movers = {}

---A moving part about `o`, turning about `axis` (or, with `info.slide`, running that far either way along it): both,
---and the slide, in the frame the body is built in.
---@param body StationBody
---@param info table {kind, gravity | rate, sign, swing, slide}
---@param build fun()
function Movers.moving(body, o, axis, info, build)
    local builder = body.skin.builder
    local a = builder:dirToWorld(axis)
    local long = math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
    if info.slide then info.slide = info.slide * long end
    builder:part({ builder:toWorld(o[1], o[2], o[3]) }, { a[1] / long, a[2] / long, a[3] / long }, info, build)
end

---Builds in a frame standing at `o`, z along `up`, x along `ahead` (square to `up`).
local function standing(body, o, up, ahead, build)
    ahead = ahead or (math.abs(up[1]) > 0.9 and Y or X)
    body.skin.builder:framed({ o = o, x = ahead, y = HullSkin.cross(up, ahead), z = up }, build)
end

-- How far, metres, plates, windows and trim stand off the surface they lie on, at most.
local TRIM = 10

---How far a collar `h` high reaches along its axis, either way: its quarters and what lies on them.
---@param body StationBody
---@param h number
---@return number
function Movers.tall(body, h) return h * 1.35 + TRIM * body.skin.m end

---How far a collar's middle must stay from the hull it turns beside, for what lies on both to pass.
---@param body StationBody
---@param h number
---@return number
function Movers.apart(body, h) return Movers.tall(body, h) + TRIM * body.skin.m end

---How far a collar's inner side must stay from the hull it turns round, for what lies on both to pass.
---@param body StationBody
---@return number
function Movers.beside(body) return 3 * TRIM * body.skin.m end

---A ring round `o` about `axis`, `r` to its middle, `w` broad and `h` high (half sizes), crew quarters standing out
---of it all round, so its turning is seen. `spokes`: how many hold it, from `from` out; none rides on what it rings.
function Movers.collar(body, o, axis, r, w, h, spokes, from, sign)
    local skin, move = body.skin, body.move
    standing(body, o, axis, nil, function()
        Movers.moving(body, { 0, 0, 0 }, Z, { kind = "ring", gravity = move.gravity, sign = sign or 1 }, function()
            skin:turn({ { r + w, -h * 0.5 }, { r + w, h * 0.5 }, { r + w * 0.4, h }, { r - w, h * 0.7 },
                { r - w, -h * 0.7 }, { r + w * 0.4, -h } }, { { row(1, "windows", { across = 2 }) }, plates(body, 70),
                { row(1, "plate", { tone = body.main, length = 80 }), row(0.4, "line", { tone = Fitted.Window }) },
                plates(body, 70, Fitted.Hull), { row(1, "plate", { length = 80 }), row(0.5, "trench", { depth = 7 }) },
                plates(body, 70, Fitted.Hull) }, { k = 72 })
            local n = move.pods
            for i = 0, n - 1 do
                local a = i * 2 * pi / n
                local c, s = cos(a), sin(a)
                local long = math.min(0.32 * 2 * pi * r / n, w * 2.4)
                skin:beam(function(t)
                    return { o = { c * (r - w * 0.5 + w * 1.9 * t), s * (r - w * 0.5 + w * 1.9 * t), 0 },
                        x = { -s, c, 0 }, y = Z, w = long * (1 - 0.15 * t), h = h * (1.35 - 0.2 * t) }
                end, 0, 1, SLAB, { plates(body, 50), { row(1, "plate", { tone = body.main, length = 50 }),
                    row(0.4, "trench", { depth = 6 }) }, plates(body, 50), { row(1, "windows", { across = 2 }) } },
                    { k = 5, cap = true, capTone = Fitted.Hull })
                skin:bar({ c * (r + w * 1.42) - s * long * 0.7, s * (r + w * 1.42) + c * long * 0.7, 0 },
                    { c * (r + w * 1.42) + s * long * 0.7, s * (r + w * 1.42) - c * long * 0.7, 0 }, h * 0.12, nil,
                    Fitted.Accent)
            end
            for i = 0, (spokes or 0) - 1 do
                local a = (i + 0.5) * 2 * pi / spokes
                local c, s = cos(a), sin(a)
                skin:beam(function(t)
                    local q = from + (r - w * 0.8 - from) * t
                    return { o = { c * q, s * q, 0 }, x = { -s, c, 0 }, y = Z, w = h * (0.8 - 0.25 * t), h = h * 0.4 }
                end, 0, 1, FLAT, { plates(body, 60) }, { k = 6 })
            end
        end)
    end)
end

-- What a turning sensor carries, about its mast's head, `s` half as wide as it is.
local HEADS = {}

-- A broad array: a panel of elements leaning back on its frame.
function HEADS.array(body, s)
    local skin = body.skin
    local lean = { 0, 0.34, 0.94 }
    skin:beam(function(t)
        local a = (t - 0.5) * 1.1
        return { o = { s * (2 * t - 1), s * 0.3 * (1 - cos(a)) * 2 - s * 0.12, s * 0.52 }, x = lean,
            y = { -sin(a) * 0.4, -0.94, 0.34 }, w = s * 0.44, h = s * 0.045 }
    end, 0, 1, Parts.BOX, { { row(0.12, "plain"), row(1, "ribs", { pitch = 9, depth = 2 }),
        row(0.1, "line", { tone = Fitted.Accent }), row(1, "ribs", { pitch = 9, depth = 2 }), row(0.12, "plain") },
        plates(body, 40) }, { k = 14, cap = true })
    for _, q in ipairs({ -1, 1 }) do
        skin:bar({ 0, s * 0.1, s * 0.08 }, { q * s * 0.6, s * 0.12, s * 0.5 }, s * 0.03)
    end
end

-- A long bar, a counterweight behind it.
function HEADS.bar(body, s)
    local skin = body.skin
    skin:beam(function(t) return { o = { s * 1.25 * (2 * t - 1), -s * 0.1, s * 0.3 }, x = Y, y = Z, w = s * 0.09,
        h = s * 0.17 * (1 - 0.5 * math.abs(2 * t - 1)) } end, 0, 1, SLAB, { plates(body, 40), plates(body, 60),
        plates(body, 40), { row(1, "line", { tone = Fitted.Accent }) } }, { k = 14, cap = true })
    skin:beam(function(t) return { o = { 0, s * 0.4 * t, s * 0.2 }, x = X, y = Z, w = s * (0.1 + 0.08 * t),
        h = s * (0.08 + 0.05 * t) } end, 0, 1, BLOCK, { plates(body, 30) }, { k = 3, cap = true })
end

-- A hoop on edge, wires of its cross within it.
function HEADS.hoop(body, s)
    local skin = body.skin
    body.skin.builder:framed({ o = { 0, 0, s * 0.95 }, x = X, y = { 0, 0, -1 }, z = Y }, function()
        skin:turn({ { s * 0.8, -s * 0.07 }, { s * 0.88, 0 }, { s * 0.8, s * 0.07 }, { s * 0.74, 0 } },
            { plates(body, 50), plates(body, 50), { row(1, "line", { tone = Fitted.Window }) },
                { row(1, "line", { tone = Fitted.Window }) } }, { k = 40 })
        for i = 0, 2 do
            local a = pi / 6 + i * pi / 3
            skin:bar({ -cos(a) * s * 0.78, -sin(a) * s * 0.78, 0 }, { cos(a) * s * 0.78, sin(a) * s * 0.78, 0 },
                s * 0.022, nil, Fitted.Accent)
        end
    end)
end

---A mast at `o` along `up`, from inside the hull `high` out of it, and on it a sensor that turns.
function Movers.sensor(body, o, up, high)
    local skin, move, s = body.skin, body.move, body.move.sensorSize
    standing(body, o, up, nil, function()
        skin:beam(function(t) return { o = { 0, 0, -s * 0.4 + (high + s * 0.4) * t }, x = X, y = Y,
            w = s * (0.26 - 0.1 * t), h = s * (0.26 - 0.1 * t) } end, 0, 1, Parts.ROUND, { plates(body, 40) },
            { k = 5, cap = true })
        Movers.moving(body, { 0, 0, high }, Z, { kind = "radar", rate = move.sensorRate }, function()
            skin:beam(function(t) return { o = { 0, 0, high + s * 0.12 * t }, x = X, y = Y, w = s * 0.22,
                h = s * 0.22 } end, 0, 1, Parts.ROUND, { plates(body, 30) }, { k = 1, cap = true, straight = true })
            skin.builder:framed({ o = { 0, 0, high + s * 0.06 }, x = X, y = Y, z = Z }, function()
                HEADS[move.sensor](body, s)
            end)
        end)
    end)
end

---A dish on a mast at `o` along `up`, sweeping slowly either side of `ahead`.
function Movers.dish(body, o, up, ahead, sign)
    local skin, move, s = body.skin, body.move, body.move.dishSize
    standing(body, o, up, ahead, function()
        skin:beam(function(t) return { o = { 0, 0, -s * 0.5 + s * 1.1 * t }, x = X, y = Y, w = s * 0.3,
            h = s * 0.3 } end, 0, 1, BLOCK, { plates(body, 40) }, { k = 3, cap = true })
        Movers.moving(body, { 0, 0, s * 0.6 }, Z, { kind = "dish", rate = move.dishRate, swing = 0.9, sign = sign },
            function()
                for _, q in ipairs({ -1, 1 }) do
                    skin:bar({ -s * 0.1, q * s * 0.3, s * 0.58 }, { -s * 0.1, q * s * 0.36, s * 1.25 }, s * 0.07)
                end
                -- The bowl looks ahead and a little up.
                local d = HullSkin.unit({ 0.86, 0, 0.5 })
                skin.builder:framed({ o = { 0, 0, s * 1.3 }, x = Y, y = HullSkin.cross(d, Y), z = d }, function()
                    skin:turn({ { 0, -s * 0.16 }, { s * 0.5, -s * 0.02 }, { s, s * 0.3 }, { s * 0.99, s * 0.34 } },
                        { plates(body, 40), plates(body, 50, Fitted.Hull), { row(1, "line",
                            { tone = Fitted.Accent }) } }, { open = true, solid = true, k = 32 })
                    skin:turn({ { s * 0.99, s * 0.34 }, { s * 0.5, s * 0.05 }, { 0, -s * 0.06 } },
                        { plates(body, 50, Fitted.Light), plates(body, 40, Fitted.Light) },
                        { open = true, from = { s * 0.7, -s * 0.6 }, k = 32 })
                    for i = 0, 2 do
                        local a = i * 2 * pi / 3
                        skin:bar({ cos(a) * s * 0.8, sin(a) * s * 0.8, s * 0.22 }, { 0, 0, s * 0.72 }, s * 0.022)
                    end
                    skin:beam(function(t) return { o = { 0, 0, s * (0.66 + 0.16 * t) }, x = X, y = Y, w = s * 0.09,
                        h = s * 0.09 } end, 0, 1, Parts.ROUND, { plates(body, 20, Fitted.Accent) },
                        { k = 1, cap = true, straight = true })
                end)
            end)
    end)
end

---A jib crane on a post at `o` along `up`, `high` out of the hull, slewing either side of `ahead`.
function Movers.crane(body, o, up, ahead, high, sign)
    local skin, move, L = body.skin, body.move, body.move.jib
    local g = L * 0.055
    standing(body, o, up, ahead, function()
        skin:beam(function(t) return { o = { 0, 0, -g + (high + g) * t }, x = X, y = Y, w = g * (1.5 - 0.4 * t),
            h = g * (1.5 - 0.4 * t) } end, 0, 1, BLOCK, { plates(body, 40), { row(1, "ribs", { pitch = 16 }) } },
            { k = 5, cap = true })
        Movers.moving(body, { 0, 0, high }, Z, { kind = "crane", rate = move.craneRate, swing = move.craneSwing,
            sign = sign }, function()
            -- Its cab, the jib ahead of it and a short one behind with its counterweight.
            skin:beam(function(t) return { o = { -g * 0.6, 0, high + g * 2.4 * t }, x = X, y = Y,
                w = g * (1.9 - 0.5 * t), h = g * (1.3 - 0.3 * t) } end, 0, 1, SLAB, { plates(body, 30),
                { row(1, "windows", { across = 1 }) } }, { k = 3, cap = true })
            local z = high + g * 1.5
            skin:lattice({ g, 0, z }, { L, 0, z + g * 0.5 }, g * 0.75, g * 0.14)
            skin:lattice({ -g, 0, z }, { -L * 0.34, 0, z }, g * 0.7, g * 0.14)
            skin:beam(function(t) return { o = { -L * (0.24 + 0.12 * t), 0, z - g * 0.3 }, x = Y, y = Z, w = g * 1.2,
                h = g * 1.1 } end, 0, 1, BLOCK, { plates(body, 30, Fitted.Accent) }, { k = 2, cap = true })
            -- Stays over a kingpost.
            local top = high + g * 5
            skin:bar({ 0, 0, high + g * 2 }, { 0, 0, top }, g * 0.3)
            skin:bar({ 0, 0, top }, { L * 0.72, 0, z + g }, g * 0.09)
            skin:bar({ 0, 0, top }, { -L * 0.3, 0, z + g * 0.8 }, g * 0.09)
            -- The trolley out along it, its hoist drawn up.
            skin:beam(function(t) return { o = { L * 0.66, 0, z - g * (0.6 + 1.6 * t) }, x = X, y = Y,
                w = g * (0.9 - 0.3 * t), h = g * (0.8 - 0.3 * t) } end, 0, 1, SLAB,
                { plates(body, 20, Fitted.Accent) }, { k = 2, cap = true, straight = true })
        end)
    end)
end

return Movers

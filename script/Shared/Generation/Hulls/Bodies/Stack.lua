-- A stack: great drums and halls one behind another along a trunk, no two alike, piers out where it is widest. Built
-- up its own z and laid down along y: standing, it would be a tower with a ground to stand on.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local BLOCK, ROUND, SLAB, BOX, X, Y, Z, row, plates = Parts.BLOCK, Parts.ROUND, Parts.SLAB, Parts.BOX, Parts.X,
    Parts.Y, Parts.Z, Parts.row, Parts.plates
local dock, mounts = Parts.dock, Parts.mounts
local cos, sin, pi = math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local n, gap = d.halls, d.gap
    local bays = { body.bays[1] or { kind = "trench", depth = 14 }, body.bays[2] or { kind = "fins", pitch = 16 },
        { kind = "ribs", pitch = 34, depth = 9 } }
    local low, high = -d.high * 0.5, d.high * 0.5
    local each = (high - low) / n
    local at = math.min(n - 1, math.floor(d.widest * n))
    -- A round hall that holds neither piers nor radiators turns, a drum its crew live in: the outermost.
    local drum
    for i = 0, n - 1 do
        if (i + d.first) % 2 == 0 and (i - at) % n >= math.ceil(d.arms / 2) and (d.wings == 0 or i ~= (at + 1) % n)
            and n > 3 then drum = i end
    end
    local function wide(i) return d.girth * (1 - d.fall * math.abs(i - at) / math.max(1, n - 1)) end
    -- Its trunk runs clear through the one that turns.
    local trunk = drum and math.min(d.trunk, wide(drum) * 0.44) or d.trunk
    -- The square halls hang off the trunk by turns to either face, the trunk still inside them.
    local function off(i)
        if (i + d.first) % 2 == 0 then return 0 end
        local r = wide(i)
        return (math.floor(i / 2) % 2 == 0 and 1 or -1) * math.min(d.shift * r, math.max(0, r * d.deep - trunk))
    end
    local flat = plates(body, 80)
    skin.builder:framed({ o = { 0, 0, 0 }, x = X, y = { 0, 0, -1 }, z = Y }, function()
        skin:beam(function(t) return { o = { 0, 0, low - 0.06 + (high - each * gap - low + 0.12) * t }, x = X, y = Y,
            w = trunk, h = trunk } end, 0, 1, SLAB, { { row(1, "ribs", { pitch = 40 }) },
                { row(1, "plate", { length = 80 }), row(1, "trench", { depth = 9 }) } }, { k = 24, cap = true })
        -- Each hall's width swells toward one of them (`widest`) and falls off from it.
        for i = 0, n - 1 do
            local r, o = wide(i), off(i)
            local z0, long = low + each * i, each * (1 - gap)
            local round = (i + d.first) % 2 == 0
            local bay = bays[i % 3 + 1]
            local wall = { row(1, "plate", { tone = main, length = 70 }), row(0.8, bay.kind, bay),
                row(1, "plate", { length = 70 }) }
            local lit = bays[1].kind == "doors" and Parts.side(body, 3) or { row(1, "windows", { across = 3 }),
                row(0.5, "plate", { tone = main, length = 60 }) }
            local function hall(s0, s1, a, b)
                skin:beam(function(t) return { o = { 0, o, z0 + long * (s0 + (s1 - s0) * t) }, x = X, y = Y,
                    w = r * (a + (b - a) * t), h = r * (a + (b - a) * t) * (round and 1 or d.deep) } end, 0, 1,
                    round and ROUND or BLOCK, round and { wall, lit, wall } or { flat, wall, flat, lit },
                    { k = 6, cap = true })
            end
            local function whole()
                hall(0, 0.18, 0.62, 0.95)
                hall(0.18, 0.8, 1, 1)
                hall(0.8, 1, 0.92, 0.7)
            end
            if i == drum then
                Movers.moving(body, { 0, 0, z0 }, Z, { kind = "ring", gravity = body.move.gravity }, whole)
            else
                whole()
            end
            -- Piers out to either side, the first pair from the widest hall, the next from those after it.
            for j = 0, d.arms - 1 do
                if (at + math.floor(j / 2)) % n == i then
                    local z, c = z0 + long * 0.5, j % 2 == 0 and 1 or -1
                    local out = r + d.reach * (c == d.turn and 1 or d.other)
                    skin:beam(function(t) local q = r * 0.8 + (out - r * 0.8) * t
                        return { o = { c * q, o, z }, x = Z, y = Y, w = 0.05 * (1 - 0.35 * t),
                            h = 0.034 * (1 - 0.3 * t) } end, 0, 1, SLAB, { flat, { row(1, "step", { tone = main,
                                length = 90, height = 7, run = 260 }) }, flat, { row(1, "windows", { across = 2 }) } },
                        { k = 12, cap = true })
                    for _, q in ipairs({ -1, 1 }) do
                        skin:beam(function(t) return { o = { c * (out - 0.01 + 0.1 * t), o, z + q * 0.058 }, x = Z,
                            y = Y,
                            w = 0.0135 * (1 - 0.45 * t), h = 0.018 * (1 - 0.4 * t) } end, 0, 1, SLAB,
                                { plates(body, 70) },
                            { k = 8, cap = true })
                    end
                    dock(body, { c * (out + 0.006), o, z }, { c, 0, 0 }, 0.036, 0.022)
                end
            end
            if i ~= drum and (i - at) % n >= math.ceil(d.arms / 2) then
                for _, q in ipairs({ -1, 1 }) do
                    dock(body, { q * (r + 0.006), o, z0 + long * 0.5 }, { q, 0, 0 }, 0.036, 0.022)
                end
            end
            if i == (at + 1) % n then
                -- Radiators over and under a neighbour.
                local z = z0 + long * 0.5
                for j = 0, d.wings - 1 do
                    local s, x = j % 2 == 0 and 1 or -1, d.wings > 2 and (j < 2 and -1 or 1) * r * 0.45 or 0
                    skin:bar({ x, s * r * 0.4, z }, { x, s * (r + 0.07), z }, 0.016, nil, Fitted.Dark)
                    skin:beam(function(t) return { o = { x, s * (r + 0.05 + d.span * t), z }, x = Z, y = X,
                        w = long * 0.42, h = 0.007 } end, 0, 1, BOX, { { row(0.08, "plain"),
                            row(1, "fins", { pitch = 18, height = 2 }), row(0.08, "plain") }, { row(1, "plain") } },
                        { k = 8, cap = true, straight = true })
                end
            end
        end
        -- A docking head closes it, blunt, its command tower across it both ways: a tower along the trunk would be a
        -- ship's nose.
        local roof = low + each * (n - 1) + each * (1 - gap)
        local neck, head = math.max(trunk * 1.25, 0.075), roof + 0.17
        -- Its face a large ship's port: a dark hatch, a lit rim round it, petals to guide a collar in.
        skin:turn({ { 0, head - 0.04 }, { neck * 0.4, head - 0.04 }, { neck * 0.44, head - 0.018 },
            { neck * 0.52, head - 0.018 }, { neck * 0.56, head - 0.026 }, { neck * 0.74, head - 0.026 },
            { neck * 0.8, head }, { neck * 0.9, head }, { neck, head - 0.014 }, { neck, head - 0.05 },
            { neck * 0.82, head - 0.06 }, { neck * 0.82, roof - 0.02 } },
            { { row(1, "plate", { length = 14, across = 2, tone = Fitted.Dark }) }, { row(1, "plain") },
                { row(1, "line", { tone = Fitted.Window }) }, { row(1, "plain") }, { row(1, "ribs", { pitch = 8 }) },
                { row(1, "plain") }, { row(1, "fins", { pitch = 12 }) }, plates(body, 40),
                { row(1, "windows", { across = 2 }) }, plates(body, 40), plates(body, 60) },
            { open = true, solid = true, k = 32 })
        for _, q in ipairs({ -1, 1 }) do
            local long = neck * 0.7 + d.tower * (q < 0 and 1 or 0.55)
            skin:beam(function(t)
                return { o = { 0, q * (neck * 0.5 + long * t), roof + 0.055 }, x = X, y = Z, w = 0.055 * (1 - 0.35 * t),
                    h = 0.034 * (1 - 0.25 * t) }
            end, 0, 1, SLAB, { flat, { row(1, "windows", { across = 2 }), row(0.4, "line"),
                row(1, "windows", { across = 2 }) }, flat, { row(1, "windows", { across = 2 }) } },
                { k = 12, cap = true })
        end
        local top = neck * 1.2 + d.tower
        skin:needle({ 0, 0.01 - top, roof + 0.055 }, { 0, -top - 0.2, roof + 0.055 }, 0.004)
        Movers.sensor(body, { 0, neck * 1.2 + d.tower * 0.55 - 0.005, roof + 0.055 }, Y, 0.035)
    end)
    -- Guns look out from the halls' flanks, which nothing overhangs: from the bow back, the widest hall's (its piers in
    -- the way) last.
    local places, long = {}, each * (1 - gap)
    local levels = math.max(1, math.min(3, math.floor(long / 0.12)))
    for _, last in ipairs({ false, true }) do
        for i = n - 1, 0, -1 do
            if i ~= drum and ((i - at) % n < math.ceil(d.arms / 2)) == last then
                for level = levels, 1, -1 do
                    for _, side in ipairs({ -0.4, 0.4 }) do
                        places[#places + 1] = { i, low + each * i + long * (0.18 + 0.62 * (level - 0.5) / levels),
                            side }
                    end
                end
            end
        end
    end
    for j, what in ipairs({ "pdUp", "heavyTop", "line", "heavyBottom", "pdDown" }) do
        -- Spread over all the places there are.
        local i, z, side = table.unpack(places[1 + math.floor((j - 1) * #places / 5)])
        local r = wide(i)
        local deep = (i + d.first) % 2 == 0 and 1 or d.deep
        mounts(body, what, { r * 0.85, z, -off(i) - side * r * deep }, X, r * 0.15 + 0.012)
    end
    body.plantAt = { o = { 0, low - 0.02, 0 }, d = { 0, -1, 0 } }
end

-- The modules of an asteroid base that works in the open (`BaseModules`): quarters, a control tower, the plants its
-- stations have too (`Bodies/Plants`), what brings ore in and what is lit and guarded round them. Each is built z up
-- from the ground at z = 0, in kit units, from its settings `body.d` (`Rulesets.Bases.Modules`).

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local plantOf = require("Shared.Generation.Hulls.Bodies.Plants")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Fitted = HullBuilder.Fitted

local X, Y, Z, SLAB, row, plates = Parts.X, Parts.Y, Parts.Z, Parts.SLAB, Parts.row, Parts.plates
local cos, sin, pi = math.cos, math.sin, math.pi

---@type table<string, fun(body: BaseBody): table|nil> Each kind's build; it may say how deep it is sunk ({sink})
local Works = {}

---A station's plant standing on the ground, `body.d.size` long; a gun's pad at `top` of that along it.
local function plant(body, build, top)
    local skin, s = body.skin, body.d.size
    local m, weld, thin = skin.m, skin.weld, skin.thin
    skin.m, skin.weld, skin.thin = m / s, weld / s, thin / s
    -- Its trunk reaches a little below the ground: `BaseModules:stand` founds it there.
    skin.builder:framed({ o = { 0, 0, 0.12 * s }, x = { s, 0, 0 }, y = { 0, s, 0 }, z = { 0, 0, s } },
        function() plantOf(body, build, body.d) end)
    skin.m, skin.weld, skin.thin = m, weld, thin
    if top then Base.pad(body, 0, 0, (top + 0.06) * s, (top + 0.12) * s + 0.12, 0.36) end
end

-- Quarters: tiers of decks set back on each other, a tower out of the last, a landing and a gun on its shoulder.
function Works.hab(body)
    local d, skin = body.d, body.skin
    local z, w, points, faces = d.rise * 0.35, d.wide, { { d.wide * 1.06, 0 }, { d.wide * 1.06, d.rise * 0.3 } },
        { plates(body, 30, Fitted.Hull), { row(1, "ribs", { pitch = 14, depth = 3 }) } }
    points[3] = { w, z }
    for i = 1, d.tiers do
        local rise = d.rise * (1 - 0.12 * (i - 1))
        points[#points + 1] = { w, z + rise * 0.86 }
        points[#points + 1] = { w * 0.965, z + rise }
        faces[#faces + 1] = Base.decks(body, 2)
        faces[#faces + 1] = plates(body, 26)
        z = z + rise
        local inner = i < d.tiers and w * d.back or 0
        points[#points + 1] = { inner, z }
        faces[#faces + 1] = Base.roof(body)
        w = inner
    end
    Base.stack(body, points, faces, { aspect = d.aspect })
    -- The last tier's half width and length: what stands on it.
    local top = d.wide * d.back ^ (d.tiers - 1)
    local long = top + d.wide * (d.aspect - 1)
    local tx = d.offset * long * 0.7
    local side = tx > 0 and -1 or 1
    Parts.tower(body, tx, 0, z - 0.1, z + d.tower, top * 0.42, top * 0.34, 0.62, Parts.SLAB)
    -- Its bridge, a broad deck round the tower's head.
    local h = z + d.tower * 0.72
    Base.stack(body, { { top * 0.3, h - 0.16 }, { top * 0.62, h }, { top * 0.62, h + 0.2 }, { top * 0.5, h + 0.28 },
        { 0, h + 0.28 } }, { plates(body, 24, Fitted.Hull), { row(1, "windows", { across = 1, lit = 0.8 }) },
        plates(body, 24), plates(body, 24) }, { x = tx })
    skin:needle({ tx + top * 0.2, 0, z + d.tower - 0.05 }, { tx + top * 0.2, 0, z + d.tower + 1.5 }, 0.07)
    skin:needle({ tx - top * 0.16, top * 0.1, z + d.tower - 0.05 }, { tx - top * 0.16, top * 0.1, z + d.tower + 0.8 },
        0.045)
    if d.dish then Movers.dish(body, { tx + side * top * 0.62, top * 0.45, z }, Z, X, side) end
    Base.pad(body, tx + side * long * 0.62, -top * 0.3, z - 0.06, z + 0.24, 0.34)
    Base.lamp(body, { tx, -top * 0.64, h + 0.1 }, { 0, -1, 0 }, 0.05)
end

-- A control tower: a waisted mast on a stepped foot, decks of glass out of its head, a sensor turning on top.
function Works.tower(body)
    local d, H = body.d, body.d.high
    Base.stack(body, { { d.girth * 2, 0 }, { d.girth * 2, 0.35 }, { d.girth * 1.5, 0.5 }, { d.girth * 1.35, 1.1 },
        { d.girth * 0.9, 1.3 } }, { plates(body, 30, Fitted.Hull), plates(body, 24),
        { row(1, "windows", { across = 2 }) }, plates(body, 24) })
    Parts.tower(body, 0, 0, 0.9, H + 0.4, d.girth, d.girth * 0.8, 0.72)
    local z, r = H, d.deck
    for _ = 1, d.decks do
        Base.stack(body, { { d.girth * 0.7, z - 0.42 }, { r * 0.92, z - 0.08 }, { r, z }, { r * 1.03, z + 0.26 },
            { r * 0.86, z + 0.36 }, { d.girth * 0.5, z + 0.36 } }, { { row(1, "ribs", { pitch = 13, depth = 3 }) },
            { row(1, "line", { tone = Fitted.Accent }) }, { row(0.3, "plain"), row(1, "windows", { across = 1,
                lit = 0.85 }), row(0.3, "plain") }, plates(body, 26), Base.roof(body) })
        z, r = z - 0.95, r * 0.74
    end
    for i = 1, d.dishes do
        local a = i * 2.4 + 0.6
        Movers.dish(body, { cos(a) * d.deck * 0.6, sin(a) * d.deck * 0.6, H + 0.36 }, Z, { cos(a), sin(a), 0 },
            i % 2 * 2 - 1)
    end
    Movers.sensor(body, { 0, 0, H + 0.34 }, Z, 0.75)
end

function Works.tanks(body)
    local d = body.d
    plant(body, "tanks", 0.175 + d.tiers * d.ball * d.tall * 2.12)
end

function Works.smelter(body) plant(body, "furnace") end

function Works.reactor(body) plant(body, "reactor") end

function Works.hopper(body) plant(body, "intake") end

-- An antenna mast: a lattice, hoops up it, needles out of its head.
function Works.antenna(body)
    local d, skin, H = body.d, body.skin, body.d.high
    Base.stack(body, { { 0.62, 0 }, { 0.62, 0.3 }, { 0.5, 0.42 }, { 0, 0.42 } }, { plates(body, 26, Fitted.Hull),
        plates(body, 24), plates(body, 24) })
    skin:lattice({ 0, 0, 0.3 }, { 0, 0, H * 0.72 }, 0.17, 0.03)
    for i = 1, d.hoops do
        local z = H * (0.28 + 0.42 * i / d.hoops)
        local r = 0.62 * (1.15 - 0.3 * i / d.hoops)
        skin:turn({ { r, -0.035 }, { r + 0.06, 0 }, { r, 0.035 }, { r - 0.05, 0 } }, { plates(body, 30),
            plates(body, 30), { row(1, "line", { tone = Fitted.Accent }) } }, { c = { 0, 0, z }, k = 32 })
        for k = 0, 2 do
            local a = k * 2 * pi / 3
            skin:bar({ 0, 0, z }, { cos(a) * r, sin(a) * r, z }, 0.022)
        end
    end
    skin:beam(function(t) return { o = { 0, 0, H * (0.7 + 0.05 * t) }, x = X, y = Y, w = 0.26, h = 0.26 } end, 0, 1,
        Parts.BLOCK, { plates(body, 20) }, { k = 1, cap = true })
    skin:needle({ 0, 0, H * 0.74 }, { 0, 0, H }, 0.075)
    for i = 1, d.needles do
        local a = i * 2 * pi / d.needles + 0.4
        local x, y = cos(a) * 0.18, sin(a) * 0.18
        skin:needle({ x, y, H * 0.74 }, { x * 2, y * 2, H * (0.8 + 0.08 * (i % 2)) }, 0.035)
    end
end

-- A gun emplacement: a stepped drum with its magazine's ribs, blast walls standing round it where it is rough.
function Works.battery(body)
    local d, skin = body.d, body.skin
    local r, h = d.wide, d.rise
    Base.stack(body, { { r * 1.12, 0 }, { r * 1.12, h * 0.35 }, { r, h * 0.45 }, { r * 0.94, h * 0.85 },
        { r * 0.8, h }, { 0, h } }, { plates(body, 28, Fitted.Hull), plates(body, 22), { row(1, "ribs", { pitch = 15,
            depth = 4 }), row(0.3, "line", { tone = Fitted.Accent }) }, plates(body, 26), Base.roof(body) })
    Base.pad(body, 0, 0, h - 0.05, h + 0.16, r * 0.52)
    if body.rough > 0.3 then
        local turn = body.rng:getUniformRange(0, 2 * pi)
        for i = 0, d.walls - 1 do
            local a0 = turn + (i + 0.13) * 2 * pi / d.walls
            local a1 = turn + (i + 0.87) * 2 * pi / d.walls
            local wh = h * body.rng:getUniformRange(0.85, 1.3)
            skin:turn({ { r * 1.62, -0.1 }, { r * 1.46, wh * 0.85 }, { r * 1.4, wh }, { r * 1.32, wh },
                { r * 1.36, -0.1 } }, { { row(1, "step", { tone = body.main, length = 30, height = 3, run = 60 }) },
                plates(body, 26), plates(body, 26, Fitted.Hull), { row(1, "ribs", { pitch = 13, depth = 3 }) },
                { row(1, "plain") } }, { a0 = a0, a1 = a1, k = 10, cap = true })
        end
    end
    for i = 0, (body.rough > 0.3 and 0 or 3) do
        local a = (i + 0.5) * pi / 2
        Base.lamp(body, { cos(a) * r * 1.02, sin(a) * r * 1.02, h * 0.62 }, { cos(a), sin(a), 0 }, 0.05)
    end
end

-- A docking pier: a boom standing out from a block on the ground to a collar that holds a ship off its end.
function Works.pier(body)
    local d, skin, L = body.d, body.skin, body.d.long
    Base.stack(body, { { 1.15, 0 }, { 1.15, 0.5 }, { 0.95, 0.65 }, { 0.9, 1.25 }, { 0.62, 1.45 }, { 0, 1.45 } },
        { plates(body, 30, Fitted.Hull), plates(body, 26), Base.decks(body, 1), plates(body, 26), Base.roof(body) })
    skin:beam(function(t) return { o = { 0, 0, 1.2 + (L - 1.2) * t }, x = X, y = Y, w = d.girth * (1.05 - 0.25 * t),
        h = d.girth * (0.8 - 0.2 * t) } end, 0, 1, SLAB, { plates(body, 40), { row(1, "plate", { tone = body.main,
            length = 36 }), row(0.6, "trench", { depth = 4 }), row(1, "plate", { tone = body.main, length = 36 }) },
            plates(body, 40), { row(1, "windows", { across = 1 }) } }, { k = 14, cap = true })
    for _, z in ipairs({ 0.45, 0.72 }) do
        skin:turn({ { d.girth * 1.35, -0.07 }, { d.girth * 1.35, 0.07 }, { d.girth * 0.7, 0.1 }, { d.girth * 0.7,
            -0.1 } }, { { row(1, "ribs", { pitch = 9, depth = 2 }) }, plates(body, 24) }, { c = { 0, 0, L * z },
            k = 28 })
    end
    -- Its head: a collar, pads round it for the ship's hull, guides that light its berth.
    skin:turn({ { d.head, L - 0.1 }, { d.head * 1.05, L + 0.12 }, { d.head * 0.8, L + 0.2 }, { d.head * 0.55,
        L + 0.1 }, { d.head * 0.55, L - 0.16 } }, { { row(1, "line", { tone = Fitted.Accent }), row(1, "plate",
            { length = 26 }) }, plates(body, 26), { row(1, "line", { tone = Fitted.Window }) }, plates(body, 24,
            Fitted.Dark), { row(1, "trench", { depth = 3 }) } }, { k = 40 })
    for i = 0, 3 do
        local a = (i + 0.5) * pi / 2
        local c, s = cos(a), sin(a)
        skin:bar({ c * d.girth * 0.5, s * d.girth * 0.5, L - 0.25 }, { c * d.head * 0.75, s * d.head * 0.75, L }, 0.08)
        skin:beam(function(t) return { o = { c * d.head * (0.95 + 0.28 * t), s * d.head * (0.95 + 0.28 * t),
            L + 0.6 * t }, x = { -s, c, 0 }, y = { c, s, 0 }, w = 0.16 * (1 - 0.35 * t), h = 0.09 * (1 - 0.3 * t) }
        end, 0, 1, SLAB, { plates(body, 24) }, { k = 4, cap = true })
        Base.lamp(body, { c * d.head * 1.2, s * d.head * 1.2, L + 0.62 }, Z, 0.045, HullBuilder.Light.Green)
    end
    -- The ship lies off its end, clear of the pads.
    skin.builder:port(0, 0, L + 1.9, 0, 0, 1)
end

-- A conveyor: an enclosed belt from its head house down into the rock, on trestles.
function Works.conveyor(body)
    local d, skin = body.d, body.skin
    local a, b, w = { -d.long / 2, 0, d.high }, { d.long / 2, 0, -d.deep }, d.wide
    skin:beam(function(t) return { o = HullSkin.lerp(a, b, t), x = Y, y = HullSkin.unit(HullSkin.cross(
        HullSkin.sub(b, a), Y)), w = w, h = w * 0.72 } end, 0, 1, SLAB, { plates(body, 34), { row(1, "plate",
            { tone = body.main, length = 34 }), row(0.7, "ribs", { pitch = 9, depth = 3 }), row(1, "plate",
            { tone = body.main, length = 34 }) }, plates(body, 34), { row(1, "windows", { across = 1, lit = 0.5 }) } },
        { k = 14, cap = true })
    -- Its head house, a chute under its overhang.
    Base.stack(body, { { 0.5, 0 }, { 0.5, 0.2 }, { 0.36, 0.3 }, { 0.36, d.high - 0.5 }, { 0.72, d.high - 0.3 },
        { 0.72, d.high + 0.45 }, { 0.6, d.high + 0.62 }, { 0, d.high + 0.62 } }, { plates(body, 26, Fitted.Hull),
        plates(body, 24), { row(1, "trench", { depth = 4 }) }, plates(body, 24, Fitted.Accent), Base.decks(body, 1),
        plates(body, 24), Base.roof(body) }, { x = a[1] - 0.3 })
    for k = 1, 3 do
        local p = HullSkin.lerp(a, b, k / 4.6)
        if p[3] > 0.4 then
            for _, q in ipairs({ -1, 1 }) do
                Base.leg(body, { p[1], q * w * 0.7, p[3] - w * 0.4 }, { p[1], q * w * 2, -0.12 }, 0.07)
            end
        end
    end
    -- A collar where it runs into the rock.
    local foot = HullSkin.lerp(a, b, d.high / (d.high + d.deep))
    skin:beam(function(t) return { o = { foot[1] - 0.1 + 0.35 * t, 0, 0.02 }, x = Y, y = Z, w = w * 1.7, h = w * 1.4 }
        end, 0, 1, SLAB, { plates(body, 24, Fitted.Hull) }, { k = 3, cap = true, capTone = Fitted.Hull })
    Base.lamp(body, { a[1] - 1.04, 0, d.high + 0.3 }, { -1, 0, 0 }, 0.07)
    return { sink = d.deep + w * 0.72 }
end

-- A pipe run: pipes side by side arching over the rock, on bents, diving into it at both ends.
function Works.pipes(body)
    local d, skin, L, deep = body.d, body.skin, body.d.long, 0.45
    local function high(t) return -deep + (d.arch + deep) * math.max(0, sin(pi * t)) ^ 0.35 end
    local span = 0
    for i = 1, d.count do
        local r = body.rng:getUniformRange(0.09, 0.16)
        span = span + (i > 1 and r or 0)
        local y = span - d.count * 0.14
        span = span + r + 0.05
        local tone = i == 1 and Fitted.Accent or i % 2 == 0 and body.main or Fitted.Hull
        skin:beam(function(t)
            local e = (high(math.min(t + 0.01, 1)) - high(math.max(t - 0.01, 0))) / 0.02
            local tangent = HullSkin.unit({ L, 0, e })
            return { o = { -L / 2 + L * t, y, high(t) }, x = Y, y = HullSkin.cross(tangent, Y), w = r, h = r }
        end, 0, 1, Parts.ROUND, { plates(body, 38, tone) }, { k = 24, cap = true })
    end
    local w = span * 0.62
    for _, t in ipairs({ 0.24, 0.5, 0.76 }) do
        local x, top = -L / 2 + L * t, high(t) - 0.2
        for _, q in ipairs({ -1, 1 }) do Base.leg(body, { x, q * w, top + 0.1 }, { x, q * w * 1.15, -0.1 }, 0.06) end
        skin:beam(function(s) return { o = { x, w * 1.2 * (2 * s - 1), top }, x = X, y = Z, w = 0.12, h = 0.07 } end,
            0, 1,
            SLAB, { plates(body, 24) }, { k = 3, cap = true })
        -- A valve house on every other.
        if t == 0.5 then
            Base.stack(body, { { 0.34, high(t) + 0.1 }, { 0.34, high(t) + 0.36 }, { 0.24, high(t) + 0.46 },
                { 0, high(t) + 0.46 } }, { { row(1, "trench", { depth = 3 }) }, plates(body, 20), plates(body, 20) },
                { x = x, y = 0 })
        end
    end
    return { sink = deep + 0.15 }
end

-- A floodlight mast: a lattice, banks of lights across its head facing one way.
function Works.floodMast(body)
    local d, skin, H = body.d, body.skin, body.d.high
    Base.stack(body, { { 0.52, 0 }, { 0.52, 0.28 }, { 0.4, 0.4 }, { 0, 0.4 } }, { plates(body, 26, Fitted.Hull),
        plates(body, 24), plates(body, 24) })
    skin:lattice({ 0, 0, 0.3 }, { 0, 0, H }, 0.16, 0.028)
    for i = 0, d.banks - 1 do
        local z, wide = H - i * 0.55, 0.75 - i * 0.12
        skin:beam(function(t) return { o = { wide * (2 * t - 1), -0.06, z }, x = Y, y = Z, w = 0.13, h = 0.2 } end, 0,
            1,
            SLAB, { plates(body, 20), { row(1, "ribs", { pitch = 8, depth = 2 }) } }, { k = 6, cap = true })
        for k = -2, 2 do
            Base.lamp(body, { k * wide * 0.4, -0.24, z - 0.02 }, { 0, -1, -0.35 }, 0.085, HullBuilder.Light.Work)
        end
    end
end

return Works

-- A long straight spine through turning drums, no two alike, a dock fork at one end and its power far off at the other.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local SLAB, BOX_SECTION, X, Y, Z, smooth, row, plates, dock = Parts.SLAB, Parts.BOX, Parts.X, Parts.Y, Parts.Z,
    Parts.smooth, Parts.row, Parts.plates, Parts.dock
local mounts, tower, prongs = Parts.mounts, Parts.tower, Parts.prongs
local max, cos, sin, pi = math.max, math.cos, math.sin, math.pi

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local builder = skin.builder
    local w = d.girth
    local decks = Parts.side(body, 2)
    local armour = row(1, "step", { tone = main, length = 130, height = 7, run = 400 })
    ---A length of spine from `a` to `b`, `s` of the whole's girth.
    local function run(a, b, s, k)
        local v = HullSkin.unit(HullSkin.sub(b, a))
        skin:beam(function(t)
            local e = s * (1 - 0.3 * smooth((t - 0.75) / 0.25) - 0.35 * smooth((0.12 - t) / 0.12))
            return { o = HullSkin.lerp(a, b, t), x = { -v[2], v[1], 0 }, y = Z, w = w * e, h = w * 0.72 * e }
        end, 0, 1, SLAB, { plates(body, 140), { armour, row(0.6, "trench", { depth = 12, pitch = 90 }), armour },
            plates(body, 140), decks, plates(body, 140, Fitted.Hull), { row(1, "plate", { length = 120 }),
            row(0.6, "trench", { depth = 12 }), row(1, "plate", { length = 120 }) }, plates(body, 140, Fitted.Hull),
                decks },
            { k = k, cap = true })
    end
    run({ 0, -0.92, 0 }, { 0, 0.8, 0 }, 1, 40)
    -- The drums crew live in, turning about it, every second one the other way.
    local bay = body.bays[1] or { kind = "glass" }
    local span = 1.0 / d.drums
    for i = 0, d.drums - 1 do
        local y, r = -0.5 + span * (i + 0.5), d.drum * (1 - d.fall * i / max(d.drums, 1))
        local long = span * d.fill / 2
        -- Every second one is short and broad, a wheel between drums: alike, they would be a coil's windings.
        if i % 2 == d.broad and d.drums > 1 then r, long = r * d.wheel, long * 0.42 end
        builder:part({ 0, y, 0 }, { 0, 1, 0 }, { kind = "ring", gravity = 0.5, sign = i % 2 == 0 and 1 or -1 },
            function()
            builder:framed({ o = { 0, y, 0 }, x = X, y = { 0, 0, -1 }, z = Y }, function()
                skin:turn({ { w * 1.12, long * 0.55 }, { r * 0.86, long }, { r, long * 0.8 }, { r, long * 0.22 },
                    { r * 0.93, long * 0.16 }, { r * 0.93, -long * 0.16 }, { r, -long * 0.22 }, { r, -long * 0.8 },
                    { r * 0.86, -long }, { w * 1.12, -long * 0.55 } }, { { row(1, "plate", { length = 90, across = 1 }),
                    row(0.8, "trench", { depth = 9 }), row(1, "plate", { tone = main, length = 90, across = 1 }) },
                    plates(body, 100), { row(1, "plate", { tone = main, length = 110, across = 1 }),
                        row(0.8, "windows", { across = 3 }),
                            row(1, "plate", { tone = main, length = 110, across = 1 }) },
                    plates(body, 80, Fitted.Hull), { row(1, bay.kind, bay) }, plates(body, 80, Fitted.Hull),
                    { row(1, "plate", { tone = main, length = 110, across = 1 }), row(0.8, "windows", { across = 3 }),
                        row(1, "plate", { tone = main, length = 110, across = 1 }) }, plates(body, 100),
                    { row(1, "plate", { tone = main, length = 90, across = 1 }), row(0.8, "trench", { depth = 9 }),
                        row(1, "plate", { length = 90, across = 1 }) } }, { open = true, solid = true, k = 72 })
            end)
        end)
    end
    -- A branch across it: a T, a cross or, from its head, an L.
    if d.branch ~= "none" then
        local y = d.branch == "head" and 0.72 or d.branchAt
        for _, q in ipairs(d.branch == "cross" and { -1, 1 } or { 1 }) do
            local reach = d.reach * (q == 1 and 1 or 0.75)
            run({ q * w * 0.4, y, 0 }, { q * reach, y, 0 }, 0.8, 24)
            prongs(body, { q * reach, y, 0 }, { q, 0, 0 }, w * 0.7, 0.12, 0.02)
            dock(body, { q * (reach + 0.008), y, 0 }, { q, 0, 0 }, w * 0.4, w * 0.35)
            for i = 1, 2 do
                dock(body, { q * reach * (0.35 + 0.25 * i), y + w * 0.85, 0 }, { 0, 1, 0 }, 0.03, 0.017)
            end
        end
    end
    prongs(body, { 0, 0.78, 0 }, { 0, 1, 0 }, w * 0.8, 0.17, 0.022)
    -- The fork holds the ship in the large berth past it; the small ones' docks are behind it, on both sides.
    for _, q in ipairs({ -1, 1 }) do
        for _, y in ipairs({ 0.57, 0.66 }) do dock(body, { q * w * 0.95, y, 0 }, { q, 0, 0 }, 0.03, 0.018) end
    end
    -- Its command tower forward, reaching both ways, and at its stern its kind's plant, or its power, a sphere:
    -- between radiators.
    tower(body, 0, 0.6, w * 0.4, w * 0.6 + d.tower, w * 0.7, w * 0.95, 0.5)
    tower(body, 0, 0.6, -w * 0.4, -w * 0.6 - d.tower * d.under, w * 0.7, w * 0.95, 0.5)
    skin:needle({ 0, 0.6, w * 0.6 + d.tower - 0.01 }, { 0, 0.6, w * 0.6 + d.tower + 0.2 }, 0.004)
    Movers.sensor(body, { 0, 0.6, -w * 0.6 - d.tower * d.under + 0.005 }, { 0, 0, -1 }, 0.03)
    if body.plant then
        body.plantAt = { o = { 0, -0.88, 0 }, d = { 0, -1, 0 } }
    else
        local r, points = d.core, {}
        for k = 0, 10 do points[k + 1] = { r * sin(k * pi / 10), r * cos(k * pi / 10) } end
        skin:turn(points, { plates(body, 50), plates(body, 60), plates(body, 70), { row(1, "fins", { pitch = 13 }) },
            { row(1, "windows", { across = 1, tone = Fitted.Accent }) },
                { row(1, "windows", { across = 1, tone = Fitted.Accent }) },
            { row(1, "fins", { pitch = 13 }) } }, { open = true, solid = true, c = { 0, -0.92 - r * 0.7, 0 }, k = 48 })
    end
    for _, q in ipairs({ -1, 1 }) do
        skin:beam(function(t)
            return { o = { q * (w * 0.8 + d.wing * t), -0.76, 0 }, x = Y, y = Z, w = 0.1 * (1 - d.sweep * t),
                h = 0.006 }
        end, 0, 1, BOX_SECTION, { { row(0.08, "plain"), row(1, "fins", { pitch = 18, height = 2 }),
            row(0.08, "plain") },
            { row(1, "plain") } }, { k = 10, cap = true, straight = true })
    end
    -- Fore and aft of the drums, which would turn through a gun between them.
    for _, at in ipairs({ { "line", 0.73, 1 }, { "pdUp", -0.58, 1 }, { "heavyTop", -0.66, 1 }, { "pdDown", 0.73, -1 },
        { "heavyBottom", -0.62, -1 } }) do
        mounts(body, at[1], { math.max(w * 0.62, math.min(w * 0.85, 0.05)), at[2], at[3] * w * 0.4 }, { 0, 0, at[3] },
            w * 0.32 + 0.022)
    end
end

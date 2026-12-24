-- What a station's work cannot keep inside its hull: a reactor and its radiators, tank farms, a foundry's hot
-- end, an ore works' intake, a shipyard's slip (`plants` in `Config/Gen/Rulesets/Stations/StationBodies`, a
-- form's own shapes in `plantsOf`). Everything else a station makes, it makes inside.
-- A plant is built in a frame of its own, z out from the hull it stands on, about 1 long;
-- `StationBodies` places and sizes it.

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local X, Y, Z, BOX, SLAB, row, plates = Parts.X, Parts.Y, Parts.Z, Parts.BOX, Parts.SLAB, Parts.row, Parts.plates
local cos, sin, pi, max = math.cos, math.sin, math.pi, math.max
local min = math.min

---The points of a half circle from pole to pole: a ball's section to turn, `n` faces.
local function half(r, n)
    local points = {}
    for i = 0, n do points[i + 1] = { r * sin(i * pi / n), r * cos(i * pi / n) } end
    return points
end

local SOLID = { open = true, solid = true, k = 40 }
local function solid(c, k) return { open = true, solid = true, c = c, k = k or 40 } end

---The trunk a plant stands on, from inside the hull out to `z`, half width `w`.
local function trunk(body, z, w)
    body.skin:beam(function(t) return { o = { 0, 0, -0.12 + (z + 0.12) * t }, x = X, y = Y, w = w, h = w } end, 0, 1,
        SLAB, { plates(body, 90), { row(1, "plate", { length = 80, across = 1 }), row(0.7, "trench", { depth = 9 }),
            row(1, "plate", { length = 80, across = 1 }) } }, { k = 6, cap = true })
end

-- What is seen down an open throat: rows of a dark grate and of the light that comes up between its rings, which goes
-- out with the station.
local GRATE, HEAT = { row(1, "ribs", { pitch = 9, depth = 6 }) }, { row(1, "plain", { tone = Fitted.Line }) }

local PLANTS = {}

-- What a refinery stores its goods in, by its builders' shapes: a tank's section to turn, half as wide as `r`, half as
-- high as `h`, and how many sides it turns in.
local STORES = {}

function STORES.ball(r, h)
    local points = half(1, 12)
    for _, p in ipairs(points) do p[1], p[2] = p[1] * r, p[2] * h end
    return points, 40
end

-- A long tank, domed at both ends.
function STORES.capsule(r, h)
    local points, dome = {}, min(r * 0.8, h)
    for i = 0, 5 do
        local a = i * pi / 10
        points[i + 1] = { r * sin(a), h - dome * (1 - cos(a)) }
        points[12 - i] = { r * sin(a), -h + dome * (1 - cos(a)) }
    end
    return points, 36
end

-- A cut crystal, long and six-sided.
function STORES.prism(r, h)
    return { { 0, h }, { r * 0.34, h * 0.86 }, { r * 0.94, h * 0.3 }, { r, h * 0.12 }, { r, -h * 0.12 },
        { r * 0.94, -h * 0.3 }, { r * 0.34, -h * 0.86 }, { 0, -h } }, 6
end

-- A pod that swells toward its outer end, drawn to a tip at its root.
function STORES.pod(r, h)
    local points = {}
    for i = 0, 12 do
        local t = i / 12
        points[i + 1] = { r * sin(pi * t ^ 0.72) ^ 0.8, h * (1 - 2 * t) }
    end
    points[1][1], points[13][1] = 0, 0
    return points, 36
end

-- A drum of courses, each set in from the one below.
function STORES.drum(r, h)
    return { { 0, h }, { r * 0.5, h }, { r * 0.56, h * 0.8 }, { r * 0.8, h * 0.78 }, { r * 0.84, h * 0.4 },
        { r, h * 0.38 }, { r, -h * 0.38 }, { r * 0.84, -h * 0.4 }, { r * 0.8, -h * 0.78 }, { r * 0.56, -h * 0.8 },
        { r * 0.5, -h }, { 0, -h } }, 8
end

---Thin radiators standing off the trunk's axis, `n` round it from `z0` to `z1`, each a run of `panels` whose edge draws
---in from `wide` to `slim`: what is hot at the outer end keeps them in its shield's shadow, so they are broad only
---close to the station.
local function sails(body, n, z0, z1, root, wide, slim, panels)
    local skin, run = body.skin, (z1 - z0) / panels
    local face = { row(0.07, "plain"), row(1, "fins", { pitch = 15, height = 1.5 }), row(0.07, "plain") }
    local function reach(z) return wide + (slim - wide) * (z - z0) / (z1 - z0) end
    for i = 0, n - 1 do
        local a = i * 2 * pi / n
        local c, s = cos(a), sin(a)
        for k = 0, panels - 1 do
            local from, to = z0 + run * k, z0 + run * (k + 0.9)
            skin:beam(function(t)
                local z = from + (to - from) * t
                local w = reach(z) / 2
                return { o = { c * (root + w), s * (root + w), z }, x = { c, s, 0 }, y = { -s, c, 0 }, w = w,
                    h = 0.005 }
            end, 0, 1, BOX, { face, { row(1, "plain") } }, { k = 4, cap = true, straight = true })
            -- The pipe that feeds it, and its root on the mast.
            skin:bar({ c * root * 0.3, s * root * 0.3, from + 0.012 }, { c * (root + reach(from) * 0.96), s * (root
                + reach(from) * 0.96), from + 0.012 }, 0.0075, 0.009, Fitted.Dark)
        end
        skin:bar({ c * root, s * root, z0 }, { c * root, s * root, z1 }, 0.008)
    end
end

-- A refinery: long tanks clustered close about a slim mast, clasped to it, their pipes along it to a pump house.
function PLANTS.tanks(body, d)
    local skin, r, n = body.skin, d.ball, d.count
    local h = r * d.tall
    local out = max(r * 1.06 / sin(pi / max(n, 2)), r + 0.05)
    trunk(body, 0.05, 0.075)
    local last = 0.1 + d.tiers * h * 2.12
    skin:lattice({ 0, 0, 0 }, { 0, 0, last + 0.03 }, 0.03, 0.0045)
    for tier = 0, d.tiers - 1 do
        local z = 0.1 + h + tier * h * 2.12
        for i = 0, n - 1 do
            local a = (i + 0.5 * tier * d.turned) * 2 * pi / n
            local c, s = cos(a), sin(a)
            local x, y = c * out, s * out
            -- Some smaller than others, by turns.
            local by = 1 - d.uneven * ((i * 2 + tier) % 3) / 2
            local points, k = STORES[d.store](r * by, h * by)
            local faces = {}
            for j = 1, #points - 1 do faces[j] = plates(body, j % 4 == 1 and 70 or 80, j % 2 == 1 and Fitted.Light) end
            -- Many tanks: larger plates on each.
            skin:larger(max(1, min(1.5, n * d.tiers / 5)), function()
                skin:turn(points, faces, solid({ x, y, z }, k))
            end)
            -- Two clasps hold it to the mast, a belt round it at each.
            for _, q in ipairs({ -0.34, 0.34 }) do
                local at, belt = z + q * h * by, r * 0.05
                skin:bar({ 0, 0, at }, { c * (out - r * by * 0.6), s * (out - r * by * 0.6), at }, 0.012, 0.02,
                    Fitted.Dark)
                skin:turn({ { r * by * 0.9, -belt }, { r * by * 1.025, -belt }, { r * by * 1.025, belt },
                    { r * by * 0.9, belt } }, { plates(body, 40, Fitted.Hull), { row(1, "plain") } },
                    { open = true, solid = true, c = { x, y, at }, k = k })
            end
            -- Its pipe, from its foot in to the mast: bare, as one that shone would hang there alone in the dark.
            skin:bar({ x, y, z - h * by * 0.94 }, { c * 0.03, s * 0.03, z - h * by - 0.02 }, 0.011, nil, Fitted.Hull)
        end
    end
    for i = 0, 2 do
        local a = (i + 0.25) * 2 * pi / 3
        skin:bar({ cos(a) * 0.04, sin(a) * 0.04, 0 }, { cos(a) * 0.04, sin(a) * 0.04, last }, 0.0065, nil, Fitted.Hull)
    end
    skin:turn({ { 0.03, last - 0.01 }, { 0.055, last }, { 0.055, last + 0.05 }, { 0.03, last + 0.075 },
        { 0, last + 0.075 } }, { plates(body, 30), { row(1, "windows", { across = 2 }) }, plates(body, 30),
        plates(body, 30, Fitted.Hull) }, solid({ 0, 0, 0 }, 24))
end

-- A foundry's hot end: a closed vessel in cooled staves, the ring main that feeds its blast round its shoulder, a
-- narrow throat aglow at its far end, and tapered radiators off its foot that carry its heat away.
function PLANTS.furnace(body, d)
    local skin, r = body.skin, d.wide
    trunk(body, 0.16, 0.085)
    sails(body, d.sails, 0.04, 0.4, 0.1, d.span, d.span * 0.45, 3)
    local staves = { row(1, "plate", { length = 26, across = 3 }), row(0.05, "line", { tone = Fitted.Accent }),
        row(1, "plate", { length = 26, across = 3 }) }
    skin:turn({ { 0.07, 0.1 }, { r * 0.62, 0.2 }, { r, 0.36 }, { r, 0.4 }, { r * 0.95, 0.41 }, { r * 0.95, 0.66 },
        { r, 0.67 }, { r, 0.7 }, { r * 0.62, 0.86 }, { r * 0.56, 0.95 }, { r * 0.48, 0.95 } },
        { plates(body, 60), plates(body, 70, Fitted.Hull), plates(body, 40), plates(body, 20, Fitted.Dark), staves,
            plates(body, 20, Fitted.Dark), plates(body, 40), plates(body, 60), plates(body, 40, Fitted.Hull),
            plates(body, 20, Fitted.Dark) }, SOLID)
    -- Down its throat, seen from the axis: ribbed walls to a grate the heat comes up through.
    skin:turn({ { r * 0.48, 0.95 }, { r * 0.42, 0.84 }, { r * 0.3, 0.82 }, { r * 0.27, 0.82 }, { r * 0.14, 0.815 },
        { r * 0.11, 0.815 }, { 0, 0.81 } }, { { row(1, "ribs", { pitch = 18, depth = 6 }) }, GRATE, HEAT, GRATE, HEAT,
        GRATE }, { open = true, from = { r * 0.9, 0.1 }, k = 48 })
    -- The ring main, its down pipes into the shoulder.
    local ring, z = r + 0.055, 0.3
    skin:turn({ { ring + 0.022, z }, { ring, z + 0.022 }, { ring - 0.022, z }, { ring, z - 0.022 } },
        { plates(body, 40, Fitted.Hull) }, { k = 64 })
    for i = 0, d.pipes - 1 do
        local a = (i + 0.5) * 2 * pi / d.pipes
        local c, s = cos(a), sin(a)
        skin:bar({ c * ring, s * ring, z }, { c * r * 0.93, s * r * 0.93, z + 0.075 }, 0.009, nil, Fitted.Dark)
        if i % 2 == 0 then
            skin:bar({ c * ring, s * ring, z }, { c * 0.08, s * 0.08, 0.13 }, 0.011, nil, Fitted.Hull)
        end
    end
end

-- An ore works' intake: a hopper with bars over its mouth that takes the rock in, and behind it the drum mill that
-- grinds it, turning round the trunk.
function PLANTS.intake(body, d)
    local skin, r, q = body.skin, d.wide, d.drum
    trunk(body, 0.56, 0.07)
    for _, z in ipairs({ 0.13, 0.5 }) do
        skin:turn({ { 0.06, z - 0.03 }, { q * 0.8, z - 0.025 }, { q * 0.86, z }, { q * 0.8, z + 0.025 },
            { 0.06, z + 0.03 } }, { plates(body, 40, Fitted.Hull), plates(body, 40), plates(body, 40),
            plates(body, 40, Fitted.Hull) }, solid({ 0, 0, 0 }, 48))
    end
    Movers.moving(body, { 0, 0, 0 }, Z, { kind = "mill", rate = 0.22 }, function()
        local lift = { row(1, "ribs", { pitch = 24, depth = 6, height = 4 }) }
        skin:turn({ { q * 0.84, 0.17 }, { q, 0.185 }, { q, 0.235 }, { q * 0.95, 0.24 }, { q * 0.95, 0.39 },
            { q, 0.395 }, { q, 0.445 }, { q * 0.84, 0.46 } }, { plates(body, 50), lift, plates(body, 20, Fitted.Dark),
            plates(body, 70), plates(body, 20, Fitted.Dark), lift, plates(body, 50), { row(1, "plain",
                { tone = Fitted.Dark }) } }, { k = 48 })
    end)
    -- The hopper, from the mill's throat out to its rim.
    skin:turn({ { 0.08, 0.54 }, { q * 0.66, 0.56 }, { q * 0.7, 0.62 }, { r * 0.93, 0.88 }, { r, 0.9 }, { r, 0.95 },
        { r * 0.93, 0.955 } }, { plates(body, 50), plates(body, 50, Fitted.Hull), { row(1, "step", { tone = body.main,
            length = 80, height = 7, run = 160 }) }, plates(body, 40), { row(1, "line", { tone = Fitted.Window }) },
        plates(body, 40, Fitted.Hull) }, solid({ 0, 0, 0 }, d.sides))
    -- Its inside, seen from the axis: worn liners down to the dark.
    local flat = cos(pi / d.sides)
    skin:turn({ { r * 0.93, 0.955 }, { r * 0.93 * flat, 0.95 }, { q * 0.6, 0.66 }, { q * 0.52, 0.6 }, { 0, 0.6 } },
        { plates(body, 30, Fitted.Dark), { row(1, "plate", { length = 46, across = 4, tone = Fitted.Dark }) }, GRATE,
            GRATE }, { open = true, from = { r * 0.9, 0.1 }, k = d.sides < 8 and d.sides or 40 })
    -- The bars, and one across them.
    local inner = r * 0.92 * cos(pi / max(d.sides, 6))
    for i = 1, d.bars do
        local x = inner * (2 * i / (d.bars + 1) - 1)
        local y = math.sqrt(max(0, inner * inner - x * x))
        skin:bar({ x, -y, 0.93 }, { x, y, 0.93 }, 0.006, 0.012, Fitted.Hull)
    end
    skin:bar({ -inner, 0, 0.915 }, { inner, 0, 0.915 }, 0.008, 0.01, Fitted.Hull)
    -- Struts that brace the hopper back past the mill.
    for i = 0, 3 do
        local a = (i + 0.5) * pi / 2
        local c, s = cos(a), sin(a)
        skin:bar({ c * 0.07, s * 0.07, 0.04 }, { c * (q + 0.035), s * (q + 0.035), 0.15 }, 0.009)
        skin:bar({ c * (q + 0.035), s * (q + 0.035), 0.14 }, { c * (q + 0.035), s * (q + 0.035), 0.55 }, 0.009)
        skin:bar({ c * (q + 0.035), s * (q + 0.035), 0.54 }, { c * r * 0.72, s * r * 0.72, 0.78 }, 0.009)
    end
end

-- A power plant: the reactor far out on a slim mast, behind it the shield whose shadow the station stands in, and in
-- that shadow the radiators, tapering out toward it.
function PLANTS.reactor(body, d)
    local skin, r = body.skin, d.ball
    trunk(body, 0.07, 0.07)
    skin:lattice({ 0, 0, 0 }, { 0, 0, 0.76 }, 0.026, 0.0042)
    for i = 0, 3 do
        local a = (i + 0.5) * pi / 2
        skin:bar({ cos(a) * 0.036, sin(a) * 0.036, 0.02 }, { cos(a) * 0.036, sin(a) * 0.036, 0.75 }, 0.006, nil,
            i % 2 == 0 and Fitted.Accent or Fitted.Hull)
    end
    sails(body, d.blades, 0.1, 0.68, 0.055, d.span, r * 0.7, d.panels)
    -- The shield, and the pumps under it.
    skin:turn({ { 0.03, 0.735 }, { r * 0.98, 0.75 }, { r * 1.06, 0.762 }, { r * 0.92, 0.815 }, { r * 0.5, 0.825 } },
        { plates(body, 40, Fitted.Hull), plates(body, 30, Fitted.Accent), plates(body, 40), plates(body, 30,
            Fitted.Dark) }, solid({ 0, 0, 0 }, 40))
    for i = 0, 3 do
        local a = i * pi / 2 + 0.4
        skin:bar({ cos(a) * r * 0.62, sin(a) * r * 0.62, 0.695 }, { cos(a) * r * 0.62, sin(a) * r * 0.62, 0.75 }, 0.015,
            nil, Fitted.Hull)
    end
    -- The vessel: a slim drum in bands, its control drums round it, a light at each slot.
    local g = r * 0.62
    skin:turn({ { g * 0.7, 0.815 }, { g, 0.835 }, { g, 0.865 }, { g * 0.93, 0.87 }, { g * 0.93, 0.945 }, { g, 0.95 },
        { g, 0.965 }, { g * 0.6, 0.995 }, { 0, 1.005 } }, { plates(body, 30), { row(1, "fins", { pitch = 10,
            height = 3 }) }, plates(body, 20, Fitted.Dark), { row(1, "slits", { pitch = 16, lit = 1,
            tone = Fitted.Accent }) }, plates(body, 20, Fitted.Dark), plates(body, 30), plates(body, 40),
        plates(body, 30, Fitted.Hull) }, solid({ 0, 0, 0 }, 36))
end

-- A shipyard's slip on a hull that is none itself: an empty cradle of ribs on a keel, open along one side.
function PLANTS.slip(body, d)
    local skin, r, n = body.skin, d.wide, d.ribs
    trunk(body, 0.1, 0.085)
    -- Its keel lies along the hull's x, the ribs open away from it.
    local long, mid = d.long / 2, 0.14 + r
    skin:beam(function(t) return { o = { -long + 2 * long * t, 0, 0.12 }, x = Y, y = Z,
        w = 0.045 * (1 - 0.35 * math.abs(2 * t - 1) ^ 3), h = 0.026 } end, 0, 1,
        SLAB, { plates(body, 90), { row(1, "plate", { length = 80, across = 1 }), row(0.7, "trench", { depth = 9 }),
            row(1, "plate", { length = 80, across = 1 }) }, plates(body, 90), { row(1, "windows", { across = 2 }) } },
        { k = 24, cap = true })
    for i = 0, n - 1 do
        local x, big = -long * 0.96 + 1.92 * long * i / (n - 1), i % 3 == 0
        for _, q in ipairs({ -1, 1 }) do
            skin:beam(function(t)
                local a = -pi / 2 + q * (0.1 + d.wrap * t)
                return { o = { x, r * cos(a), mid + r * sin(a) }, x = X, y = { 0, cos(a), sin(a) },
                    w = (big and 0.014 or 0.008) * (1 - 0.35 * t), h = (big and 0.022 or 0.013) * (1 - 0.6 * t) }
            end, 0, 1, SLAB, { plates(body, 90, Fitted.Hull), plates(body, 90), plates(body, 90, Fitted.Hull),
                plates(body, 90, Fitted.Hull), plates(body, 90, Fitted.Hull), { row(1, "line",
                    { tone = Fitted.Window }) }, plates(body, 90, Fitted.Hull), plates(body, 90, Fitted.Hull) },
                { k = 16, cap = true })
        end
    end
    for _, q in ipairs({ -1, 1 }) do
        local a = -pi / 2 + q * (0.1 + d.wrap * 0.62)
        skin:bar({ -long, r * cos(a), mid + r * sin(a) }, { long, r * cos(a), mid + r * sin(a) }, 0.009)
    end
    -- A crane over it on the rails.
    local a = -pi / 2 + 0.1 + d.wrap * 0.62
    local x, y, z = long * d.crane, r * cos(a), mid + r * sin(a)
    Movers.moving(body, { x, 0, z }, X, { kind = "crane", rate = body.move.craneRate, slide = long * 0.34 }, function()
        skin:beam(function(t) return { o = { x, y * (2 * t - 1), z + 0.05 }, x = X, y = Z, w = 0.018, h = 0.014 } end,
            0, 1, SLAB, { plates(body, 60), { row(1, "plate", { tone = body.main, length = 60, across = 1 }) } },
            { k = 8, cap = true })
        skin:beam(function(t) return { o = { x, y * 0.3, z + 0.04 - 0.1 * t }, x = X, y = Y, w = 0.03 - 0.01 * t,
            h = 0.026 - 0.008 * t } end, 0, 1, SLAB, { plates(body, 30, Fitted.Accent) }, { k = 2, cap = true })
    end)
end

---@param body StationBody
---@param build string A key of `PLANTS`
---@param d table<string, any> Its settings, drawn
return function(body, build, d) PLANTS[build](body, d) end

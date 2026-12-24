-- What stands on the terraces of an asteroid base (`CutWorks`): only what a works needs in the open, and that huge and
-- set into its roof. A plant's vessels in a row under one main, a store's tanks in their wells, a reactor's dome
-- between banks of radiators, the control's tower over the way in, guns at the ends. Built about the middle of the
-- roof (z = 0), x along it, y toward the way in, in kit units; what makes a roof its own is drawn from `body.d`.
-- Design: doc/script/asteroid-bases.md

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Fitted, Light = HullBuilder.Fitted, HullBuilder.Light

local X, Y, Z, row, plates = Parts.X, Parts.Y, Parts.Z, Parts.row, Parts.plates
local cos, sin, pi, max, min, floor = math.cos, math.sin, math.pi, math.max, math.min, math.floor

---The roof a crown is set on.
---@class CrownRoof
---@field long number Half its length
---@field wide number Half its depth
---@field high number How high it stands over the floor
---@field deep number How deep the cut is
---@field blades boolean|nil It is a bed with blades behind

local CROWNS = {}

---A guns' plinth at each of `at` ({x, y}).
local function guns(body, at, r)
    for _, p in ipairs(at) do Base.pad(body, p[1], p[2], -0.3, 0.3, r) end
end

-- The way round a vessel of each form: a drum's section.
local SECTIONS = { industrial = Parts.ROUND, crystalline = Parts.HEX, organic = Parts.ROUND,
    ancient = { { 1, 0.5 }, { 0.5, 1 }, { -0.5, 1 }, { -1, 0.5 }, { -1, -0.5 }, { -0.5, -1 }, { 0.5, -1 }, { 1,
        -0.5 } } }

---A vessel at (x, y) out of the roof, `r` broad and `h` high, banded; its shape its form's.
local function vessel(body, x, y, r, h, hot)
    local skin, form = body.skin, body.form
    local shape = form == "crystalline" and { { -0.5, r }, { h * 0.62, r }, { h, r * 0.12 } }
        or form == "organic" and { { -0.5, r * 0.8 }, { h * 0.25, r }, { h * 0.6, r * 0.92 }, { h * 0.85, r * 0.55 },
            { h, r * 0.12 } }
        or form == "ancient" and { { -0.5, r }, { h * 0.8, r * 0.86 }, { h * 0.82, r * 0.96 }, { h * 0.94, r * 0.96 },
            { h, r * 0.7 } }
        or { { -0.5, r }, { h * 0.68, r }, { h * 0.8, r * 0.86 }, { h * 0.88, r * 0.5 }, { h, r * 0.46 } }
    skin:drum(shape, SECTIONS[form] or SECTIONS.industrial, { { row(1, "plate", { tone = body.main, length = 34 }) },
        { row(0.7, "plate", { tone = body.main, length = 40 }), row(0.35, "ribs", { pitch = 13, depth = 3 }) } },
        { x = x, y = y, k = form == "organic" and 12 or 9, capTone = hot and Fitted.Accent or Fitted.Dark })
    -- The bands that hold it, and the well it stands in.
    for _, z in ipairs({ 0.16, h * 0.5 }) do
        skin:turn({ { r * 1.0, z - 0.09 }, { r * 1.13, z - 0.06 }, { r * 1.13, z + 0.06 }, { r * 1.0, z + 0.09 } },
            { plates(body, 40, Fitted.Hull), { row(1, "plate", { tone = hot and z > 0.2 and Fitted.Accent
                or Fitted.Hull,
                length = 40 }) }, plates(body, 40, Fitted.Hull) }, { open = true, solid = true, k = 20, c = { x, y,
                    0 } })
    end
end

---How many things `r` broad stand in a row along the roof, and where.
local function rowOf(long, r, gap, most)
    local n = max(1, min(most, floor((2 * long + gap) / (2 * r + gap))))
    local list, pitch = {}, n > 1 and min((2 * long - 2 * r) / (n - 1), 2 * r + gap * 2.5) or 0
    for i = 0, n - 1 do list[i + 1] = (i - (n - 1) / 2) * pitch end
    return list
end

local PLANTS = {}

-- Vessels in a row, a main along their heads that dives into the rock at both ends.
function PLANTS.vessels(body, roof)
    local skin, d = body.skin, body.d
    local r = min(roof.wide * 0.8, 0.85 + 0.6 * d.bulk)
    local h = r * (1.3 + 1.2 * d.tall)
    local at = rowOf(roof.long, r, 0.35, 3)
    for i, x in ipairs(at) do vessel(body, x, 0.1, r, h * (1 - 0.18 * ((i + d.odd) % 2)), true) end
    local a, b = at[1] - r * 1.4, at[#at] + r * 1.4
    local z, y = h * 0.44, r * 1.24
    skin:beam(function(t)
        local e = 1 - (1 - math.abs(2 * t - 1)) * 5
        return { o = { a + (b - a) * t, y - 0.1, z - max(0, e) * (z + 0.3) }, x = Y, y = Z, w = 0.15, h = 0.15 }
    end, 0, 1, Parts.ROUND, { { row(1, "plain", { tone = Fitted.Hull }) } }, { k = 20, straight = true })
    for _, x in ipairs(at) do skin:bar({ x, y - 0.1, z }, { x, r * 0.6, z }, 0.1, nil, body.main) end
end

-- One furnace let into the roof to its shoulders, its throat glowing between broad jaws, a flue leaning to the rock.
function PLANTS.furnace(body, roof)
    local skin, d = body.skin, body.d
    local r = min(roof.wide * 0.95, roof.long * 0.55, 1.9)
    local h = r * (0.55 + 0.35 * d.tall)
    local k = body.form == "crystalline" and 6 or body.form == "ancient" and 4 or 36
    skin:turn({ { r * 1.16, -0.2 }, { r * 1.1, h * 0.5 }, { r * 0.86, h }, { r * 0.62, h }, { r * 0.5, h * 0.55 } },
        { { row(1, "ribs", { pitch = 17, depth = 5 }) }, { row(1, "plate", { tone = body.main, length = 44 }) },
            { row(0.5, "plate", { tone = Fitted.Hull, length = 30 }), row(0.3, "line", { tone = Fitted.Accent }) },
            { row(1, "ribs", { pitch = 12, depth = 3, tone = Fitted.Dark }) } }, { open = true, solid = true, k = k })
    skin:turn({ { r * 0.52, h * 0.5 }, { 0.02, h * 0.46 } }, { { row(0.3, "line", { tone = Fitted.Window }), row(1,
        "trench", { depth = 6 }) } }, { open = true, solid = true, k = k })
    for i = 0, 3 do
        local a = pi / 4 + i * pi / 2
        local c, s = cos(a), sin(a)
        skin:beam(function(t)
            return { o = { c * r * (1.3 - 0.5 * t), s * r * (1.3 - 0.5 * t), -0.2 + (h * 1.25 + 0.2) * t }, x = { -s,
                c, 0 },
                y = { c, s, 0 }, w = r * 0.17, h = r * (0.24 - 0.1 * t) }
        end, 0, 1, Parts.BLOCK, { plates(body, 30), { row(1, "plate", { tone = body.main, length = 36 }) } },
            { k = 4, cap = true, capTone = Fitted.Hull })
    end
    for _, q in ipairs({ -1, 1 }) do
        local x = q * min(roof.long - 0.4, r * 1.75)
        if math.abs(x) > r * 1.45 then
            skin:beam(function(t) return { o = { x, -roof.wide * 0.35, -0.1 + (h * 2.1 + d.tall) * t }, x = X, y = Y,
                w = 0.36 - 0.08 * t, h = 0.42 - 0.1 * t } end, 0, 1, Parts.BLOCK, { { row(1, "fins", { pitch = 9 }) },
                plates(body, 34) }, { k = 6, cap = true, capTone = Fitted.Dark })
        end
    end
end

-- Ore comes in: hoppers sunk in the roof under one long hood, a duct from each down into the floor.
function PLANTS.hoppers(body, roof)
    local skin, d = body.skin, body.d
    local w = min(roof.wide * 0.8, 1.2)
    local at = rowOf(roof.long, w, 0.3, 4)
    for _, x in ipairs(at) do
        skin:beam(function(t) return { o = { x, 0, -0.1 + 0.6 * t }, x = X, y = Y, w = w * (0.8 + 0.2 * t),
            h = w * (0.8 + 0.2 * t) } end, 0, 1, Parts.BLOCK, { plates(body, 34), { row(1, "ribs", { pitch = 14,
            depth = 4 }) } }, { k = 2, cap = true, capTone = Fitted.Dark })
        skin:beam(function(t) return { o = { x, roof.wide * 0.6 + 0.75 * t, 0.3 - (roof.high * 0.6) * t * t },
            x = X, y = Y, w = 0.26, h = 0.3 } end, 0, 1, Parts.SLAB, { plates(body, 30), { row(1, "ribs", { pitch = 10,
            depth = 3 }) } }, { k = 7, cap = true })
    end
    local z = 0.95 + 0.5 * d.tall
    skin:beam(function(t) return { o = { (at[1] - w) + (at[#at] - at[1] + 2 * w) * t, -w * 0.1, z }, x = Y, y = Z,
        w = w * 0.62, h = 0.3 } end, 0, 1, Parts.SLAB, { { row(1, "windows", { across = 1, lit = 0.6 }) },
            plates(body, 40),
        { row(1, "plate", { tone = body.main, length = 40 }), row(0.4, "trench", { depth = 5 }), row(1, "plate",
        { tone = body.main, length = 40 }) }, plates(body, 40) }, { k = 5, cap = true, capTone = Fitted.Hull })
    for i = 1, #at do
        local x = at[i] + w * 0.98
        for _, q in ipairs({ -1, 1 }) do skin:bar({ x, q * w * 0.5, -0.1 }, { x, q * w * 0.4, z }, 0.12, nil,
            Fitted.Hull) end
    end
end

-- A plant: what of it stands in the open is its own (`body.d.plant`).
function CROWNS.plant(body, roof)
    ;(PLANTS[body.d.plant] or PLANTS.vessels)(body, roof)
    guns(body, { { (body.d.odd * 2 - 1) * roof.long * 0.92, roof.wide * 0.7 } }, 0.3)
end

-- Stores: tanks lying in cradles across the roof, or standing sunk to their shoulders in it.
function CROWNS.stores(body, roof)
    local skin, d = body.skin, body.d
    local r = min(roof.wide * 0.7, 0.65 + 0.4 * d.bulk)
    local at = rowOf(roof.long, r, 0.22, 7)
    if d.odd == 0 or body.form == "ancient" or body.form == "crystalline" then
        for _, x in ipairs(at) do vessel(body, x, 0, r, r * (1.2 + 0.9 * d.tall), false) end
    else
        local l = roof.wide * 0.92
        for _, x in ipairs(at) do
            local shell = {}
            for i = 0, 8 do
                local a = pi * i / 8
                shell[i + 1] = { -cos(a) * l, max(0.05, r * min(1, sin(a) * (l / r) * 0.8)) }
            end
            skin.builder:framed({ o = { x, 0, r * 0.62 }, x = X, y = { 0, 0, 1 }, z = { 0, -1, 0 } }, function()
                skin:drum(shell, Parts.ROUND, { { row(1, "plate", { tone = body.main, length = 34 }) }, { row(0.7,
                    "plate",
                    { tone = body.main, length = 34 }), row(0.3, "ribs", { pitch = 12, depth = 2 }) } },
                    { k = 14, capTone = Fitted.Hull })
            end)
            for _, q in ipairs({ -0.5, 0.5 }) do
                skin:bar({ x - r * 1.05, q * l, r * 0.2 }, { x + r * 1.05, q * l, r * 0.2 }, 0.12, r * 0.4, Fitted.Hull)
            end
        end
        skin:bar({ at[1] - r, l * 0.2, r * 1.75 }, { at[#at] + r, l * 0.2, r * 1.75 }, 0.09, nil, Fitted.Accent)
    end
end

-- Power: the reactor's dome in a well, banks of radiators standing edge on either side of it.
function CROWNS.power(body, roof)
    local skin, d = body.skin, body.d
    local r = min(roof.wide * 0.85, roof.long * 0.4, 1.7)
    local dome, n = {}, body.form == "crystalline" and 3 or 7
    for i = 0, n do
        local a = i / n * pi / 2
        dome[i + 1] = { r * cos(a), 0.25 + r * (0.7 + 0.4 * d.tall) * sin(a) }
    end
    table.insert(dome, 1, { r, -0.3 })
    skin:turn(dome, { plates(body, 34), { row(1, "plate", { tone = body.main, length = 40 }) },
        { row(1, "ribs", { pitch = 15, depth = 3 }) }, { row(1, "plate", { tone = body.main, length = 40 }) } },
        { open = true, solid = true, k = body.form == "crystalline" and 6 or body.form == "ancient" and 8 or 32 })
    skin:turn({ { r * 1.24, -0.1 }, { r * 1.2, 0.3 }, { r * 1.0, 0.34 } }, { { row(1, "ribs", { pitch = 13,
        depth = 3 }) }, { row(0.6, "plate", { length = 30 }), row(0.3, "line", { tone = Fitted.Accent }) } },
        { open = true, solid = true, k = 32 })
    local w, h = roof.wide * 0.85, 1.3 + 1.5 * d.tall
    local from = r * 1.24 + 0.35
    local m = floor((roof.long - from) / 0.55)
    for i = 0, m do
        for _, q in ipairs({ -1, 1 }) do
            local x = q * (from + i * 0.55)
            skin:beam(function(t)
                return { o = { x, 0, -0.2 + (h * (1 - 0.06 * i) + 0.2) * t }, x = X, y = Y, w = 0.055,
                    h = w * (1 - (body.form == "crystalline" and 0.75 or 0.15) * t) }
            end, 0, 1, Parts.BOX, { { row(1, "plain", { tone = Fitted.Panel }) }, { row(0.1, "plain"),
                row(1, "ribs", { pitch = 9, depth = 1, height = 0.6, tone = Fitted.Panel }), row(0.1, "plain") } },
                { k = 1, cap = true, straight = true, capTone = Fitted.Hull })
        end
    end
end

---A mast of needles at (x, y).
local function needles(body, x, y, h, n)
    for i = 0, n - 1 do
        local a = i * 2.4
        local s = 0.12 + 0.05 * i
        body.skin:needle({ x + cos(a) * s, y + sin(a) * s, -0.1 }, { x + cos(a) * s * 1.6, y + sin(a) * s * 1.6,
            h * (1 - 0.2 * i) }, 0.05)
    end
end

-- The control: a tower over the way in, a bridge of windows round its head leaning out toward it, dishes at its foot.
function CROWNS.control(body, roof)
    local skin, d = body.skin, body.d
    local w = min(roof.wide * 0.62, 0.75)
    local h = max(roof.deep * 0.45, 1.6) * (0.75 + 0.6 * d.tall)
    local x = roof.long * 0.35 * (d.odd == 0 and -1 or 1)
    Parts.tower(body, x, 0, -0.1, h, w * 1.25, w, 0.7, Parts.SLAB)
    skin:beam(function(t)
        local g = ({ 0.95, 1.5, 1.6, 1.25 })[floor(t * 3 + 1.001)] or 1.25
        return { o = { x, w * 0.2, h - 0.32 + 0.75 * t }, x = X, y = Y, w = w * g * 1.15, h = w * g }
    end, 0, 1, Parts.SLAB, { { row(1, "windows", { across = 1, lit = 0.9 }) } }, { k = 3, cap = true,
        capTone = Fitted.Hull })
    skin.builder:framed({ o = { x, 0, h + 0.42 }, x = X, y = Y, z = Z }, function() needles(body, 0, 0, 1.6, 3) end)
    Movers.dish(body, { -x * 0.9, 0.1, 0 }, Z, Y, d.odd == 0 and 1 or -1)
    guns(body, { { -x * 1.0 + (x > 0 and -1 or 1) * min(1, roof.long * 0.4), roof.wide * 0.5 } }, 0.3)
end

-- Quarters: two or three houses of decks set back on the roof, a mast on the last.
function CROWNS.quarters(body, roof)
    local d = body.d
    local n = max(1, min(3, floor(roof.long * 2 / 2.4)))
    for i = 0, n - 1 do
        local x = n > 1 and (i / (n - 1) * 2 - 1) * (roof.long - 0.95) or 0
        local w, h = min(roof.wide * 0.78, 0.8), 0.7 + 0.7 * d.tall * ((i + d.odd) % 2 == 0 and 1 or 0.55)
        Base.stack(body, { { w * 1.06, -0.1 }, { w, h * 0.8 }, { w * 0.92, h }, { 0, h } },
            { Base.decks(body, 2), plates(body, 30), Base.roof(body) }, { x = x, y = -roof.wide * 0.1, aspect = 1.2 })
        if i == d.odd % n then
            body.skin.builder:framed({ o = { x, 0, h }, x = X, y = Y, z = Z }, function() needles(body, 0, 0, 1.3,
                2) end)
        end
    end
end

-- Guns: a mount at each end, a sensor turning between them.
function CROWNS.guns(body, roof)
    guns(body, { { -roof.long * 0.62, roof.wide * 0.1 }, { roof.long * 0.62, roof.wide * 0.1 } }, 0.42)
    Movers.sensor(body, { 0, -roof.wide * 0.2, 0 }, Z, 0.9)
end

-- Behind a bed's front stand its blades or pods: room for a row of lights and a gun alone.
local function onBed(body, lot, roof)
    local y = roof.wide * 0.8
    if lot.zone == "guns" or lot.zone == "control" then
        guns(body, { { -roof.long * 0.7, y }, { roof.long * 0.7, y } }, 0.26)
    end
    for i = -1, 1 do Base.lamp(body, { i * roof.long * 0.45, y + 0.05, 0.08 }, Z, 0.06, Light.Steady) end
end

---Builds the crown of the lot `lot` on its roof.
---@param body BaseBody
---@param lot CutLot
---@param roof CrownRoof
local function build(body, lot, roof)
    if roof.blades then return onBed(body, lot, roof) end
    if roof.long < 0.6 or roof.wide < 0.4 then return end
    ;(CROWNS[lot.zone] or CROWNS.quarters)(body, roof)
end

return { build = build }

-- What the capital ship families (`Bastion`, `Rampart`, `Talon`, `Carapace`) build with: armour standing off a hull,
-- frames round a mouth or a stern, a spinal gun, tiers of decks with the guns on their steps.
-- Built as a ship is: nose at z = -1, tail at z = 1, y up, mirrored in x.
-- Design: doc/script/ship-bodies.md

local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")

local SLAB, X, Y, smooth, row, plates = BodyParts.SLAB, BodyParts.X, BodyParts.Y, BodyParts.smooth, BodyParts.row,
    BodyParts.plates
local max, min, sqrt = math.max, math.min, math.sqrt

---Where a gun may stand: its place, starboard, and the way its deck faces.
---@class ShipGunSite
---@field [1] number x
---@field [2] number y
---@field [3] number z
---@field n number[] The deck's normal

---@class CapitalParts
local CapitalParts = {}

-- How much larger a capital ship's armour plates are than the detail between them (`HullSkin:larger`).
local ARMOUR = 2.1

---The rows of armour: broad steps with a channel of machinery between them.
---@return HullSkinRow[]
function CapitalParts.armoured(body)
    local step = row(1, "step", { tone = body.main, length = 95, height = 5, run = 330, inset = 0.12 })
    return { step, row(0.16, "trench", { depth = 4, pitch = 60, each = 700 }), step }
end

---The rows of a flank between its armour: a line of hangar bays between decks.
---@param o table|nil {bays: false for decks alone}
---@return HullSkinRow[]
function CapitalParts.flank(_, o)
    local decks = row(0.8, "windows", { across = 2 })
    if o and o.bays == false then return { decks, row(0.7, "trench", { depth = 12, pitch = 90 }), decks } end
    return { row(0.6, "windows", { across = 2 }), row(1.5, "bays", { depth = 34, pitch = 105 }),
        row(0.6, "windows", { across = 2 }) }
end

---The rows of a bare structure: frames, pipes, a lit deck here and there.
---@return HullSkinRow[][]
function CapitalParts.structure()
    return { { row(1, "ribs", { pitch = 40, depth = 10, height = 3 }) },
        { row(1, "trench", { depth = 14, pitch = 80, each = 500 }) },
        { row(1, "ribs", { pitch = 40, depth = 10, height = 3 }) },
        { row(1, "trench", { depth = 12, pitch = 80 }), row(0.6, "windows", { across = 2 }),
            row(1, "trench", { depth = 12, pitch = 80 }) } }
end

---Armour standing off a hull from `z0` to `z1`: slabs along the open line `line(t)` (its outer side's points {x, y,
---and how far aft of the slab's place, 0 without it}), `thick` deep.
---@param line fun(t: number): number[][]
---@param thick number
---@param faces HullSkinRow[][] The outer face of each slab, in turn
---@param o table|nil {k, about: {x, y} its slabs look away from (the axis), larger}
function CapitalParts.armour(body, z0, z1, line, thick, faces, o)
    o = o or {}
    local about, made = o.about or { 0, 0 }, {}
    local function at(t)
        local slab = made[t]
        if slab then return slab end
        local points, normals = line(t), {}
        for i = 1, #points - 1 do
            local a, b = points[i], points[i + 1]
            local nx, ny = b[2] - a[2], a[1] - b[1]
            local l = max(sqrt(nx * nx + ny * ny), 1e-9)
            local away = nx * ((a[1] + b[1]) / 2 - about[1]) + ny * ((a[2] + b[2]) / 2 - about[2])
            local s = away < 0 and -1 or 1
            normals[i] = { s * nx / l, s * ny / l }
        end
        slab = { outer = {}, inner = {} }
        for i, p in ipairs(points) do
            local a, b = normals[max(i - 1, 1)], normals[min(i, #normals)]
            local nx, ny = a[1] + b[1], a[2] + b[2]
            -- Mitred where two slabs meet: as deep there as between.
            local by = thick * 2 / max(nx * nx + ny * ny, 1)
            local z = z0 + (z1 - z0) * t + (p[3] or 0)
            slab.outer[i], slab.inner[i] = { p[1], p[2], z }, { p[1] - nx * by, p[2] - ny * by, z }
        end
        made[t] = slab
        return slab
    end
    local edge, under = { row(1, "plain", { tone = Fitted.Hull }) }, { row(1, "plain", { tone = Fitted.Dark }) }
    body.skin:larger(o.larger or ARMOUR, function()
        for i = 1, #line(0) - 1 do
            body.skin:sweep(function(t)
                local s = at(t)
                return { s.outer[i], s.outer[i + 1], s.inner[i + 1], s.inner[i] }
            end, 0, 1, { faces[(i - 1) % #faces + 1], edge, under, edge }, { k = o.k or 10, cap = true,
                straight = true, capTone = Fitted.Hull })
        end
    end)
end

---A frame round the z axis at `x`, `y` (both sides where it is off the axis) from `z0` to `z1`: half sizes `w`, `h`,
---`wall` thick, open through its middle.
---@param o table|nil {section, faces: its outer side's, inner: its inner side's}
function CapitalParts.collar(body, x, y, z0, z1, w, h, wall, o)
    o = o or {}
    local skin = body.skin
    local section = skin:profile(skin.language.round and BodyParts.ROUND or o.section or SLAB)
    local faces = { o.faces or { row(1, "plate", { tone = body.main, length = 90, across = 2 }) },
        { row(1, "plain", { tone = Fitted.Hull }) }, o.inner or { row(1, "ribs", { pitch = 30, depth = 4 }) },
        { row(1, "plain", { tone = body.main }) } }
    for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
        for i = 1, #section do
            local a, b = section[i], section[i % #section + 1]
            skin:sweep(function(t)
                local u, v = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
                local ox, oy, ix, iy = s * x + u * w, y + v * h, s * x + u * (w - wall), y + v * (h - wall)
                return { { ox, oy, z0 }, { ox, oy, z1 }, { ix, iy, z1 }, { ix, iy, z0 } }
            end, 0, 1, faces, { k = 1, straight = true })
        end
    end
end

---A great gun along the ship's axis at height `y`, from its breech at `z1` to its muzzle at `z0`, `r` its radius.
---@param rings integer Coils along it
function CapitalParts.lance(body, y, z0, z1, r, rings)
    local skin, dark, hull = body.skin, { row(1, "plain", { tone = Fitted.Dark }) }, plates(body, 60, Fitted.Hull)
    local long, c, k = z1 - z0, { 0, y, z0 }, 20
    skin:turn({ { r * 1.35, long }, { r * 1.35, long * 0.55 }, { r, long * 0.5 }, { r, long * 0.16 },
        { r * 1.3, long * 0.13 }, { r * 1.3, 0 }, { r * 0.72, 0 }, { r * 0.62, long * 0.2 } },
        { { row(1, "trench", { depth = 6, pitch = 50 }) }, hull, { row(1, "fins", { pitch = 14 }) }, hull,
            plates(body, 60), { row(1, "plain", { tone = body.main }) }, dark },
        { open = true, solid = true, c = c, k = k })
    skin:turn({ { r * 0.62, long * 0.2 }, { 0, long * 0.21 } }, { { row(1, "plain", { tone = Fitted.Accent }) } },
        { open = true, solid = true, c = c, k = k })
    if skin.plainOnly then return end
    for i = 1, rings do
        local z = long * (0.18 + 0.32 * (i - 0.5) / rings)
        skin:turn({ { r * 1.24, z - 0.004 }, { r * 1.24, z + 0.004 }, { r, z + 0.006 }, { r, z - 0.006 } },
            { { row(1, "plain", { tone = i % 3 == 0 and Fitted.Accent or body.main }) } }, { c = c, k = k })
    end
end

---Tiers of decks on a roof at `y`, from `z0` to `z1`, `w` the first one's half width, each `high`: each narrower and
---shorter than the one below, so its guns stand on the steps, fore and aft.
---@param n integer
---@param o table {step: how much shorter each is at either end, down: hung under the hull, roof: the hull's height at a
---z, where it is not `y`}
---@return number y The last one's roof
---@return ShipGunSite[] steps The steps, the lowest first, fore before aft
function CapitalParts.tiers(body, y, z0, z1, w, high, n, o)
    local sites, s = {}, o.down and -1 or 1
    local below = o.roof or function() return y end
    for i = 1, n do
        local a, b, wide = z0 + o.step * i, z1 - o.step * 0.8 * i, w * 0.84 ^ (i - 1)
        if b - a < o.step * 1.2 then break end
        local foot = y
        -- The guns stand on the step before it and the one behind it.
        for _, z in ipairs({ a - o.step * 0.5, b + o.step * 0.42 }) do
            sites[#sites + 1] = { wide * 0.42, below(z), z, n = { 0, s, 0 } }
        end
        local function full(t) return min(smooth(t / 0.12), smooth((1 - t) / 0.1)) end
        below = function(z) return foot + s * high * (0.74 + 0.22 * full((z - a) / (b - a))) end
        body.skin:beam(function(t)
            local e = full(t)
            return { o = { 0, foot + s * high * (0.32 + 0.12 * e), a + (b - a) * t }, x = X, y = Y,
                w = wide * (0.82 + 0.18 * e), h = high * (0.42 + 0.1 * e) }
        end, 0, 1, SLAB, { plates(body, 70), { row(1, "plate", { tone = body.main, length = 110, across = 2 }),
            row(0.4, "trench", { depth = 6 }), row(1, "plate", { tone = body.main, length = 110, across = 2 }) },
            plates(body, 70), { row(0.5, "plate", { tone = body.main, length = 90, across = 1 }),
                row(1, "windows", { across = 3 }), row(0.4, "plate", { tone = body.main, length = 90, across = 1 }) } },
            { k = 14, cap = true, capTone = Fitted.Hull })
        y = foot + s * high * 0.96
    end
    return y, sites
end

---A command deck on a roof at `y`, `z`: a low broad block, its bridge glazed across its head, sensor blades swept back
---behind it. `high` over the roof (under it below 0), half sizes `w` and `l` at its foot.
function CapitalParts.command(body, y, z, high, w, l)
    local skin, main = body.skin, body.main
    skin:beam(function(t)
        return { o = { 0, y + high * (0.62 * t - 0.12), z + l * (0.5 + 0.35 * t) }, x = X, y = BodyParts.Z,
            w = w * (1.45 - 0.4 * t), h = l * (2 - 0.7 * t) }
    end, 0, 1, SLAB, { plates(body, 50), { row(1, "plate", { tone = main, length = 60, across = 1 }),
        row(0.8, "windows", { across = 2 }) } }, { k = 4, cap = true, capTone = Fitted.Hull })
    -- The bridge: a wedge across the block's head, thin toward its ends, glazed ahead.
    local wedge = { { -1, 0.1 }, { -0.35, 0.9 }, { 0.8, 1 }, { 1, 0.4 }, { 0.9, -1 }, { -0.4, -1 } }
    skin:beam(function(t)
        local u = 2 * t - 1
        local e = 1 - 0.55 * u * u
        return { o = { w * 0.86 * u, y + high * 0.62, z + l * (0.1 + 0.5 * u * u) }, x = BodyParts.Z, y = Y,
            w = l * 0.95 * e, h = high * 0.34 * e }
    end, 0, 1, wedge, { { row(1, "windows", { across = 2, lit = 0.9 }) }, plates(body, 40),
        { row(1, "plate", { tone = main, length = 45, across = 1 }) }, plates(body, 40), plates(body, 40),
        { row(1, "plate", { tone = main, length = 45, across = 1 }) } }, { k = 8, cap = true, capTone = Fitted.Hull })
    if skin.plainOnly then return end
    for _, s in ipairs({ -1, 1 }) do
        for i = 0, 1 do
            local x, foot = s * w * (0.62 + 0.3 * i), z + l * (1.5 + 0.5 * i)
            skin:beam(function(t)
                return { o = { x * (1 + 0.12 * t), y + high * (0.35 + (0.95 - 0.3 * i) * t), foot + l * 1.4 * t },
                    x = BodyParts.Z, y = X, w = l * (0.5 - 0.36 * t), h = w * (0.035 - 0.02 * t) }
            end, 0, 1, SLAB, { { row(1, "plain", { tone = main }) } }, { k = 1, cap = true, capTone = Fitted.Accent })
        end
    end
end

---Radiators in the open between two masses about `z`: a fan of blades each side, `w` out and `h` high.
function CapitalParts.radiators(body, z, long, w, h, y)
    for _, s in ipairs({ -1, 1 }) do
        for _, q in ipairs({ -0.45, 0.45 }) do
            body.skin:beam(function(t)
                return { o = { s * w * (0.3 + 0.7 * t), (y or 0) + q * h, z }, x = BodyParts.Z, y = Y, w = long / 2,
                    h = h * 0.07 }
            end, 0, 1, SLAB, { { row(1, "plain", { tone = Fitted.Panel }) }, { row(1, "fins", { pitch = 16 }) },
                { row(1, "plain", { tone = Fitted.Panel }) } }, { k = 2, cap = true, capTone = Fitted.Hull })
        end
    end
end

---A reactor along the ship's axis about `x`, `y`, `z` (both sides where it is off the axis): an armoured vessel, `r`
---its radius, domed at its ends, coils round it, open to its glow in a slit round its middle.
---@param long number Its whole length
function CapitalParts.reactor(body, x, y, z, r, long)
    local skin, l, k = body.skin, long / 2, 40
    local dome, wall = { row(1, "ribs", { pitch = 36, depth = 6 }) }, { row(1, "plain", { tone = Fitted.Dark }) }
    local shell = { row(1, "step", { tone = body.main, length = 90, height = 5, run = 240 }) }
    local glow = { row(1, "plain", { tone = Fitted.Accent }), row(0.7, "plain", { tone = Fitted.Window }),
        row(1, "plain", { tone = Fitted.Accent }) }
    for _, s in ipairs(x == 0 and { 1 } or { -1, 1 }) do
        local c = { s * x, y, z }
        skin:larger(ARMOUR, function()
            skin:turn({ { r * 0.3, -l }, { r * 0.74, -l * 0.84 }, { r * 0.95, -l * 0.5 }, { r, -l * 0.24 },
                { r * 0.88, -l * 0.18 }, { r * 0.88, l * 0.18 }, { r, l * 0.24 }, { r * 0.95, l * 0.5 },
                { r * 0.74, l * 0.84 }, { r * 0.3, l } },
                { dome, plates(body, 70), shell, wall, glow, wall, shell, plates(body, 70), dome },
                { open = true, solid = true, c = c, k = k })
        end)
        if not skin.plainOnly then
            for _, coil in ipairs({ { -0.66, 0.96 }, { -0.42, 1.05 }, { 0.42, 1.05 }, { 0.66, 0.96 } }) do
                local at, out, half = coil[1] * l, coil[2] * r, l * 0.045
                skin:turn({ { out, at - half }, { out, at + half }, { out - r * 0.16, at + half },
                    { out - r * 0.16, at - half } }, { { row(1, "plain", { tone = Fitted.Hull }) } }, { c = c, k = k })
            end
        end
    end
end

---A broad stern: `n` drives filling `w` by `h` (half sizes) about height `y`, as large as they fit, deep in a frame
---that
---reaches from `root` to `z`, a thrust block between them.
function CapitalParts.stern(body, n, y, root, z, w, h)
    local wall = min(w, h) * 0.14
    CapitalParts.collar(body, 0, y, root - 0.03, z, w, h, wall, { faces = { row(1, "step", { tone = body.main,
        length = 90, height = 5, run = 200 }) } })
    local wide, high, rows, r = (w - wall) * 0.96, (h - wall) * 0.96, 1, 0
    for k = 1, 3 do
        local most = math.ceil(n / k)
        local fits = min(wide / most, high / k)
        if fits > r then rows, r = k, fits end
    end
    body.skin:beam(function(t)
        return { o = { 0, y, root - 0.02 + (z - root - r * 0.1) * t }, x = X, y = Y, w = wide * (0.97 - 0.2 * t),
            h = high * (0.97 - 0.25 * t) }
    end, 0, 1, SLAB, { { row(1, "ribs", { tone = Fitted.Dark, pitch = 30, depth = 6 }) } },
        { k = 4, cap = true, capTone = Fitted.Dark })
    -- Its rows of drives, the fuller ones first; each row spread over the breadth.
    local left = n
    for j = 1, rows do
        local per = math.ceil(left / (rows - j + 1))
        left = left - per
        local yj = y + (2 * j - rows - 1) / rows * high
        for i = 1, per do
            local x = (2 * i - per - 1) / per * wide * (per < 2 and 0 or 1)
            if x > -1e-6 then ShipParts.engine(body, x < 1e-6 and 0 or x, yj, z + r * 0.12, r * 0.98, 0) end
        end
    end
end

return CapitalParts

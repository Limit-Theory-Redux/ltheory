-- A needle of a hull with long faceted blades of armour standing off it all round, light between them, a great gun
-- along its axis: a capital ship.
-- (A `ShipBodies` family; settings: `Config/Gen/Rulesets/Ships/ShipBodies`.)

local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local CapitalParts = require("Shared.Generation.Hulls.Ships.CapitalParts")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, smooth, row, plates = BodyParts.HEX, BodyParts.smooth, BodyParts.row, BodyParts.plates
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

-- A blade's section: a flat ridge outward, its edges thin, hollowed toward the hull.
local SHELL = { { 1, -0.35 }, { 0.42, 0.72 }, { 0.12, 1 }, { -0.12, 1 }, { -0.42, 0.72 }, { -1, -0.35 }, { -0.5, -0.5 },
    { 0.5, -0.5 } }

---A blade standing off the axis.
---@class TalonBlade
---@field a number Its angle up from level, radians
---@field z0 number
---@field z1 number
---@field r number How far out its middle is
---@field w number Half its breadth
---@field h number Half its depth
---@field peak number Where along it it is broadest, 0..1
---@field gape number How far off the axis its point is, against its middle

---How much of its breadth a blade has at `t` along it: a long point ahead, a shorter one behind.
local function spread(blade, t)
    if t < blade.peak then return 0.04 + 0.96 * smooth(t / blade.peak) ^ 0.8 end
    return 0.3 + 0.7 * (1 - ((t - blade.peak) / (1 - blade.peak)) ^ 2.2)
end

---Where a blade's middle is at `t` along it, starboard: closer to the axis at its points.
local function middle(blade, t)
    local fore, aft = smooth(t / blade.peak), smooth((t - blade.peak) / (1 - blade.peak))
    local r = blade.r * (blade.gape + (1 - blade.gape) * fore - 0.2 * aft)
    return cos(blade.a) * r, sin(blade.a) * r, blade.z0 + (blade.z1 - blade.z0) * t, r
end

---@return TalonBlade[]
local function bladesOf(body)
    local d, rng, blades = body.d, body.rng, {}
    for i, a in ipairs(d.angles) do
        local by = i == 1 and 1 or d.lesser * (0.85 + 0.3 * rng:getUniform())
        local shift = i == 1 and 0 or d.stagger * (rng:getUniform() * 2 - 1)
        local z0 = i == 1 and -1 or max(-1, d.from + shift + (1 - by) * 0.3)
        blades[i] = { a = a * pi / 180, z0 = z0, z1 = min(0.93, d.to + shift * 0.5), r = d.reach * (0.8 + 0.2 * by),
            w = d.width * by, h = d.thick * by, gape = d.gape,
            peak = d.peak + (i == 1 and 0 or 0.12 * (rng:getUniform() * 2 - 1)) }
    end
    return blades
end

---One pair of blades (or the one on the keel line), on struts from the core.
local function blade(body, b)
    local main = body.main
    local flat = math.abs(cos(b.a)) < 0.01
    local face = { row(1, "step", { tone = main, length = 120, height = 5, run = 620 }), row(0.12, "line",
        { tone = Fitted.Window }) }
    local back = { row(1, "step", { tone = main, length = 120, height = 5, run = 620 }) }
    for _, s in ipairs(flat and { 1 } or { -1, 1 }) do
        local c, u = s * cos(b.a), sin(b.a)
        body.skin:larger(2, function()
            body.skin:beam(function(t)
                local x, y, z = middle(b, t)
                local e = spread(b, t)
                return { o = { s * x, y, z }, x = { -u, c, 0 }, y = { c, u, 0 }, w = b.w * e,
                    h = b.h * (0.35 + 0.65 * e) }
            end, 0, 1, SHELL, { back, plates(body, 160), { row(1, "trench", { depth = 6, pitch = 70 }) },
                plates(body, 160), back, { row(1, "plate", { tone = Fitted.Hull, length = 130, across = 2 }) },
                { row(1, "ribs", { pitch = 60, depth = 8 }) }, face }, { k = 26, cap = true, capTone = Fitted.Accent })
        end)
        -- Its struts, and its drive in its stern.
        for _, t in ipairs({ b.peak * 0.7, b.peak + (1 - b.peak) * 0.35, b.peak + (1 - b.peak) * 0.7 }) do
            local x, y, z = middle(b, t)
            body.skin:beam(function(q)
                return { o = { s * x * (0.15 + 0.8 * q), y * (0.15 + 0.8 * q), z + 0.02 * q }, x = BodyParts.Z,
                    y = { -u, c, 0 }, w = 0.022, h = b.w * 0.16 }
            end, 0, 1, HEX, { { row(1, "plate", { tone = main, length = 40, across = 1 }) } }, { k = 2 })
        end
    end
end

---@param body ShipBody
---@return ShipShape
return function(body)
    local d, main = body.d, body.main
    local blades = bladesOf(body)
    local tail = 0.8
    -- The core, a bare spindle behind the gun.
    local z0 = -1 + d.muzzle + d.gun
    local function core(z)
        return d.core * (0.5 + 0.5 * smooth((z - z0) / 0.5)) * (1 - 0.18 * smooth((z - 0.5) / 0.3))
    end
    ShipParts.fuselage(body, z0, tail, core, function(z) return core(z) * d.squash end, nil, { k = 26, section = HEX,
        faces = { { row(1, "windows", { across = 2 }) }, CapitalParts.armoured(body), { row(1, "windows",
            { across = 2 }) },
            { row(1, "trench", { depth = 9, pitch = 80 }) }, { row(1, "ribs", { pitch = 50, depth = 9 }),
                row(0.5, "line"), row(1, "ribs", { pitch = 50, depth = 9 }) },
            { row(1, "trench", { depth = 9, pitch = 80 }) } } })
    CapitalParts.lance(body, 0, -1 + d.muzzle, z0 + 0.12, d.core * d.bore, d.rings)
    for _, b in ipairs(blades) do blade(body, b) end
    -- Its fins aft, swept back or forward.
    if d.fins > 0 then
        ShipParts.wings(body, { x = d.core * 0.6, y = 0, z = 0.46, span = d.fins, root = 0.42, tip = 0.06,
            sweep = d.fins * d.sweep, rise = d.fins * d.rise, thick = d.core * 0.32, curve = d.curve })
    end
    -- The command deck on its back, between the blades.
    local z = d.deckAt
    local y = core(z) * d.squash
    CapitalParts.command(body, y * 0.9, z, d.core * 0.75, d.core * 0.62, 0.032)
    -- Its reactors, round the core behind the deck or before it, inside the blades.
    if body.reactors then
        local from, to = z + 0.08, tail - 0.08
        if z - 0.05 - (z0 + 0.16) > to - from then from, to = z0 + 0.16, z - 0.05 end
        local each, least = (to - from) / body.reactors, d.core * 1.15 * max(1, d.squash)
        local r = max(least, min(d.core * 2, d.reach * 0.88 - d.thick * 0.6))
        for i = 1, body.reactors do
            CapitalParts.reactor(body, 0, 0, from + each * (i - 0.5), r, min(each * 0.88, r * 3))
        end
    end
    -- One great drive ringed by the rest.
    local r = core(tail) * 0.8
    body.skin:turn({ { r * 1.5, -0.16 }, { r * 1.62, -0.05 }, { r * 1.55, 0.03 }, { r * 1.3, 0.03 }, { r * 1.2,
        -0.14 } },
        { { row(1, "step", { tone = main, length = 80, height = 4, run = 200 }) }, plates(body, 60), plates(body, 60),
            { row(1, "ribs", { pitch = 20, depth = 3 }) }, plates(body, 60) }, { c = { 0, 0, tail + 0.05 }, k = 40 })
    ShipParts.engine(body, 0, 0, tail + 0.13, r, 0)
    for i = 1, body.engines - 1 do
        local a = pi / 2 + (i - 0.5) * 2 * pi / (body.engines - 1)
        local x = cos(a) * r * 1.42
        if x > 1e-4 then ShipParts.engine(body, x, sin(a) * r * 1.42, tail + 0.08, r * 0.34, 0.05) end
    end
    -- Guns on the ridges of the blades, and out of their outer edges: the heavy ones on the first blade that isn't on
    -- the keel line, the others on the rest, or between them where there is no other.
    local guns = { heavy = {}, line = {}, ["point-defense"] = {} }
    local function ridge(b, list, places)
        for _, t in ipairs(places) do
            t = t < 0 and b.peak * -t or b.peak + (1 - b.peak) * t
            local _, _, along, out = middle(b, t)
            local at = out + b.h * (0.35 + 0.65 * spread(b, t))
            list[#list + 1] = { cos(b.a) * at, sin(b.a) * at, along, n = { cos(b.a), sin(b.a), 0 } }
        end
    end
    -- (Below 0: that much of the way to where the blade is broadest; else of the way from there to its end.)
    local first
    for _, b in ipairs(blades) do
        local c, u = cos(b.a), sin(b.a)
        if math.abs(c) > 0.01 then
            ridge(b, first and guns.line or guns.heavy, first and { -0.85, 0.45, 0.75 } or { -0.55, -0.9, 0.4, 0.75 })
            first = first or b
        end
        local s = u < 0 and -1 or 1
        for _, t in ipairs({ -0.92, 0.3 }) do
            local at = t < 0 and b.peak * -t or b.peak + (1 - b.peak) * t
            local _, _, along, out = middle(b, at)
            local wide = b.w * spread(b, at) * 0.6
            local flank = guns["point-defense"]
            flank[#flank + 1] = { c * out + s * u * wide, u * out - s * c * wide, along,
                n = { c + s * u * 0.4, u - s * c * 0.4, 0 } }
        end
    end
    if #guns.line == 0 then ridge(first, guns.line, { -0.72, 0.18, 0.58 }) end
    for _, sites in pairs(guns) do table.sort(sites, function(a, b) return a[3] < b[3] end) end
    return { guns = guns, top = function(at, u)
        local w = core(max(at, z0))
        return w * u, w * d.squash, w
    end }
end

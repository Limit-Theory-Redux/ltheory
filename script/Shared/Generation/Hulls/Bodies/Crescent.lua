-- One great arc, thickest at its middle where its command tower stands, its horns round a sheltered harbour.
-- (A `StationBodies` family; settings: `Config/Gen/Rulesets/Stations/StationBodies`.)

local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Movers = require("Shared.Generation.Hulls.Bodies.Movers")
local Fitted = require("Shared.Generation.Hulls.HullBuilder").Fitted

local HEX, SLAB, Z, smooth, row, plates, dock, mounts, tower = Parts.HEX, Parts.SLAB, Parts.Z, Parts.smooth,
    Parts.row, Parts.plates, Parts.dock, Parts.mounts, Parts.tower
local cos, sin, pi = math.cos, math.sin, math.pi

---Talons in pairs along the arc, one over the plane it lies in and one under it, each bent in over what it holds
---to a point: longest at its middle. One that would lie over what stays open (`body.over`) is left out.
local function talons(body, d, at, girth)
    for i = 1, d.talons do
        local t = d.talons == 1 and 0.5 or 0.14 + 0.72 * (i - 1) / (d.talons - 1)
        local a, m = at(t)
        local w = girth(t)
        local c, s = cos(a), sin(a)
        local reach, high = d.talonIn * (0.7 + 0.3 * m), d.talonHigh * (0.75 + 0.25 * m)
        for _, q in ipairs({ -1, 1 }) do
            -- A quarter of an ellipse: out of the arc's flank along z, then in toward the middle.
            local function curve(u)
                local b = u * pi * 0.56
                local r, z = d.radius - reach * (1 - cos(b)), q * (w * d.flat * 0.5 + high * sin(b))
                local tr, tz = -reach * sin(b), q * high * cos(b)
                local l = math.sqrt(tr * tr + tz * tz)
                -- Its thickness is across the way it bends in: the normal of its curve in the plane of the arc's ray.
                local nr, nz = tz / l, -tr / l
                local k = (1 - u) ^ 0.7 * 0.92 + 0.08
                return { o = { r * c, r * s - d.shift, z }, x = { -s, c, 0 }, y = { nr * c, nr * s, nz },
                    w = w * 0.5 * k, h = w * 0.36 * k }
            end
            local free = true
            for k = 2, 5 do free = free and not (body.over and body.over(curve(k / 5).o)) end
            if free then
                body.skin:beam(curve, 0, 1, HEX, { plates(body, 100), {
                    row(1, "plate", { tone = body.main, length = 90 }), row(0.4, "line", { tone = Fitted.Window }) },
                    plates(body, 100) }, { k = 28, cap = true })
            end
        end
    end
end

return function(body)
    local skin, d, main = body.skin, body.d, body.main
    local half, R = d.arc / 2, d.radius
    -- The middle of the arc lies toward +y, its harbour open toward -y.
    local function at(t)
        local a = pi / 2 - half + 2 * half * t
        return a, 1 - math.abs(2 * t - 1)
    end
    local function girth(t)
        local _, m = at(t)
        return d.girth * (0.2 + 0.8 * smooth(m) ^ 0.8)
    end
    local bay, second = body.bays[1] or { kind = "trench", depth = 12 }, body.bays[2] or { kind = "glass" }
    local armour = row(1, "step", { tone = main, length = 120, height = 8, run = 360 })
    skin:beam(function(t)
        local a = at(t)
        local w = girth(t)
        return { o = { R * cos(a), R * sin(a) - d.shift, 0 }, x = { cos(a), sin(a), 0 }, y = Z, w = w, h = w * d.flat }
    end, 0, 1, SLAB, { plates(body, 140), { armour, row(0.22, "line", { tone = Fitted.Window }),
        row(0.7, bay.kind, bay),
        armour }, plates(body, 140), Parts.side(body, 4), plates(body, 140, Fitted.Hull),
        { row(1, "plate", { length = 120, across = 1 }), row(0.7, "trench", { depth = 12 }),
            row(1, "plate", { length = 120, across = 1 }) }, plates(body, 140, Fitted.Hull),
                { row(1, "windows", { across = 2 }),
            row(1, second.kind, second), row(1, "windows", { across = 2 }) } }, { k = 72, cap = true })
    -- A second arc inside it, thin, held by struts.
    if d.inner > 0 then
        local r = R * d.inner
        local h2 = half * 0.8
        skin:beam(function(t)
            local a = pi / 2 - h2 + 2 * h2 * t
            return { o = { r * cos(a), r * sin(a) - d.shift, 0 }, x = { cos(a), sin(a), 0 }, y = Z, w = 0.018,
                h = 0.012 }
        end, 0, 1, HEX, { plates(body, 100), { row(1, "plate", { length = 90 }), row(0.5, "line") },
            plates(body, 100) },
            { k = 48, cap = true })
        for i = 0, d.struts - 1 do
            local a = pi / 2 - h2 * 0.9 + 1.8 * h2 * i / (d.struts - 1)
            skin:bar({ r * cos(a), r * sin(a) - d.shift, 0 }, { R * cos(a), R * sin(a) - d.shift, 0 }, 0.007)
        end
    end
    local g = d.girth * d.flat
    local ty = R - d.shift
    -- Behind the ring round the tower, its trunk reaching in under it.
    body.plantAt = { o = { 0, ty + math.max(d.girth * 0.7, d.girth * 0.42 + 0.11), 0 }, d = { 0, 1, 0 } }
    local claw = (d.talons or 0) > 0
    if claw then
        talons(body, d, at, girth)
    else
        -- Its command tower, reaching both ways, and lesser ones down either side.
        tower(body, 0, ty, g * 0.6, g + d.tower, d.girth * 0.42, d.girth * 0.3, d.slim)
        skin:needle({ 0, ty, g + d.tower - 0.01 }, { 0, ty, g + d.tower + 0.22 }, 0.004)
        for i = 1, d.lesser do
            for _, q in ipairs({ -1, 1 }) do
                local t = 0.5 + q * 0.11 * i
                local a = at(t)
                local w = girth(t)
                tower(body, R * cos(a), R * sin(a) - d.shift, w * d.flat * 0.6, w * d.flat + d.tower * 0.5 ^ i,
                    w * 0.26, w * 0.2, 0.6)
            end
        end
        tower(body, 0, ty, -g * 0.6, -g - d.tower * d.keel, d.girth * 0.36, d.girth * 0.26, d.slim)
        -- Quarters turning round the tower, over the lesser ones, a sensor and dishes down its back.
        local rise, wide = g + d.tower * 0.62, d.girth * 0.42
        Movers.collar(body, { 0, ty, rise }, Z, wide + 0.075, 0.02, 0.016, 4, wide * 0.5)
    end
    for i = 1, body.move.dishes do
        local t = 0.5 + (i % 2 == 0 and 1 or -1) * (0.05 + 0.045 * i)
        local a = at(t)
        Movers.dish(body, { R * cos(a), R * sin(a) - d.shift, girth(t) * d.flat * 0.9 }, Z, { cos(a), sin(a), 0 },
            i % 2 * 2 - 1)
    end
    if not claw then Movers.sensor(body, { 0, ty, -g - d.tower * d.keel + 0.01 }, { 0, 0, -1 }, 0.03) end
    -- Berths on the horns' outer sides and in the harbour.
    for i = 1, d.berths do
        for _, q in ipairs({ -1, 1 }) do
            local t = 0.5 + q * (0.08 + 0.34 * i / d.berths)
            local a = at(t)
            local w = girth(t) + 0.008
            local c, s = cos(a), sin(a)
            dock(body, { (R + w) * c, (R + w) * s - d.shift, 0 }, { c, s, 0 }, 0.04, w * d.flat * 0.4)
            if d.inner == 0 then
                dock(body, { (R - w) * c, (R - w) * s - d.shift, 0 }, { -c, -s, 0 }, 0.04, w * d.flat * 0.4)
            end
        end
    end
    for _, on in ipairs({ { "line", 0.78, 1 }, { "pdUp", 0.7, 1 }, { "heavyTop", 0.56, 1 }, { "pdDown", 0.64, -1 },
        { "heavyBottom", 0.76, -1 } }) do
        local a = at(on[2])
        local w = girth(on[2]) * d.flat
        mounts(body, on[1], { math.abs(R * cos(a)), R * sin(a) - d.shift, on[3] * w * 0.7 }, { 0, 0, on[3] },
            w * 0.3 + 0.02)
    end
end

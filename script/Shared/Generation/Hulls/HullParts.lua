-- What makes a hull read as a ship: engine nozzles at the tail, a cockpit canopy or a bridge tower,
-- a dorsal fin, and greebles (plating, vents, boxes) along the hull for scale. Parts are placed on the
-- hull's own rings (its nose at -z, tail at +z) and mirrored left to right, so the hull stays mirrored
-- for its mount sockets. Each generator adds them from its params' `parts`; the style says which
-- (`HullStyleDefs`). Their randomness has its own stream, so adding parts doesn't change the hull.
-- Design: doc/script/ship-generators.md

---@class HullPartsSpec
---@field engines integer|nil Nozzles at the tail: 1 to 4
---@field cockpit boolean|nil A canopy on the fore hull
---@field bridge boolean|nil A bridge tower on the aft top
---@field fin boolean|nil A dorsal fin
---@field greebles integer|nil How many details (blocks, plates, vents, antennas, domes; each mirrored)
---@field plates integer|nil How many flush plates besides (the hull's seams)
---@field hood table|nil A thin arched shield plate above the hull on struts: {from, to, gap, span}
---@field halo table|nil A ring round the hull on spokes: {at, gap, thickness}
---@field spear table|nil A boom forward of the nose: {length}

---@class HullParts
---@overload fun(self: HullParts): HullParts class internal
---@overload fun(): HullParts class external
local HullParts = Class("HullParts", function() end)

---The hull's extent and its cross-section near a z: half-width, top and bottom.
local function measure(rings)
    local info = { zMin = math.huge, zMax = -math.huge, width = 0, height = 0 }
    for _, ring in ipairs(rings) do
        for _, p in ipairs(ring.points) do
            local z = p[3] or ring.z
            info.zMin, info.zMax = math.min(info.zMin, z), math.max(info.zMax, z)
            info.width, info.height = math.max(info.width, math.abs(p[1])), math.max(info.height, math.abs(p[2]))
        end
    end
    info.length = info.zMax - info.zMin
    return info
end

---The ring nearest `z`, its half-width (the body's, not a wing's: within `bodyShare` of its widest
---near the keel) and its top and bottom.
local function section(rings, z)
    local best, bestD = rings[1], math.huge
    for _, ring in ipairs(rings) do
        local d = math.abs(ring.z - z)
        if d < bestD then best, bestD = ring, d end
    end
    local width, top, bottom = 0, -math.huge, math.huge
    for _, p in ipairs(best.points) do
        width = math.max(width, math.abs(p[1]))
        top, bottom = math.max(top, p[2]), math.min(bottom, p[2])
    end
    -- The top near the keel: the highest point within a third of the width.
    local keelTop = -math.huge
    for _, p in ipairs(best.points) do
        if math.abs(p[1]) <= width / 3 then keelTop = math.max(keelTop, p[2]) end
    end
    if keelTop == -math.huge then keelTop = top end
    return { ring = best, width = width, top = keelTop, bottom = bottom }
end

---A nozzle: a short tube flaring into a bell, at (x, y) behind the tail `z`, `r` across.
local function nozzle(builder, x, y, z, r, length)
    local rings = {}
    for _, step in ipairs({ { -0.04, 0.85 }, { 0.02, 1.0 }, { 0.06, 1.3 }, { 0.075, 1.15 } }) do
        local points = {}
        for i = 0, 9 do
            local a = math.pi / 2 + i / 10 * math.pi * 2
            points[#points + 1] = { x + math.cos(a) * r * step[2], y + math.sin(a) * r * step[2] }
        end
        rings[#rings + 1] = { z = z + length * step[1], points = points }
    end
    builder:loft(rings)
    builder:exhaust(x, y, z + length * 0.075, r * 1.1)
end

---A box centred at x, y, z, of half-sizes hx, hy, hz.
local function box(builder, x, y, z, hx, hy, hz)
    builder:panel({ x - hx, y, z, 0, hy, hz }, { x + hx, y, z, 0, hy, hz })
end

---Adds the parts to the hull.
---@param builder HullBuilder
---@param rings HullRing[] The hull's rings
---@param seed integer
---@param parts HullPartsSpec|nil
function HullParts:add(builder, rings, seed, parts)
    if not parts then return end
    local rng = RNG.Create(seed + 7919)
    local hull = measure(rings)
    local L = hull.length

    if (parts.engines or 0) > 0 then
        local tail = section(rings, hull.zMax)
        local w, h = math.max(tail.width, L * 0.02), math.max(tail.top - tail.bottom, L * 0.02) / 2
        local cy = (tail.top + tail.bottom) / 2
        local n = math.min(parts.engines, 4)
        local r = math.min(w, h) * (n == 1 and 0.6 or 0.42)
        local places = ({
            { { 0, 0 } },
            { { -0.5, 0 }, { 0.5, 0 } },
            { { -0.6, 0 }, { 0, 0 }, { 0.6, 0 } },
            { { -0.5, -0.45 }, { 0.5, -0.45 }, { -0.5, 0.45 }, { 0.5, 0.45 } },
        })[n]
        builder:tagged(builder.Tag.Engine, function()
            for _, at in ipairs(places) do nozzle(builder, at[1] * w, cy + at[2] * h, hull.zMax, r, L) end
        end)
    end

    if parts.cockpit then
        -- A canopy along the fore third's keel, swelling and closing.
        local canopy = {}
        for k = 0, 6 do
            local f = k / 6
            local z = hull.zMin + L * (0.12 + 0.2 * f)
            local s = section(rings, z)
            local rx = math.max(s.width * 0.28, L * 0.008) * math.sin(math.pi * (0.08 + 0.84 * f))
            local ry = rx * 0.7
            local points = {}
            for i = 0, 11 do
                local a = math.pi / 2 + i / 12 * math.pi * 2
                -- Set into the hull: its lower part inside the hull, the dome above.
                points[#points + 1] = { math.cos(a) * rx, s.top - ry * 0.35 + math.sin(a) * ry }
            end
            canopy[#canopy + 1] = { z = z, points = points }
        end
        builder:tagged(builder.Tag.Canopy, function() builder:loft(canopy) end)
    end

    if parts.bridge then
        -- Two stacked blocks on the aft top, the upper one smaller and set back.
        local z = hull.zMin + L * 0.68
        local s = section(rings, z)
        local hx, hy, hz = math.max(s.width * 0.3, L * 0.02), L * 0.025, L * 0.06
        box(builder, 0, s.top + hy * 0.8, z, hx, hy, hz)
        box(builder, 0, s.top + hy * 2.3, z + hz * 0.3, hx * 0.65, hy * 0.7, hz * 0.6)
        -- The bridge's windows: one glazed band around the upper block, just proud of it.
        builder:tagged(builder.Tag.Bridge, function()
            box(builder, 0, s.top + hy * 2.45, z + hz * 0.3, hx * 0.67, hy * 0.12, hz * 0.62)
        end)
    end

    if parts.hood then
        -- A thin arched shield plate floating above the hull on struts: wider than the hull, closing in
        -- at its ends. `hood` = {from, to, gap, span (degrees either side of straight up)}.
        local hood = parts.hood
        local from, to = hood.from or 0.25, hood.to or 0.8
        local gap = (hood.gap or 0.25) * hull.height
        local spanA = math.rad(hood.span or 70)
        local thick = L * 0.006
        local band = {}
        local n = 12
        for k = 0, n do
            local f = k / n
            local z = hull.zMin + L * (from + (to - from) * f)
            local s = section(rings, z)
            local cy = (s.top + s.bottom) / 2
            local r = (s.top - cy) + gap
            local spread = spanA * (0.55 + 0.45 * math.sin(math.pi * f))
            local points = {}
            for i = 0, 10 do
                local a = math.pi / 2 - spread + 2 * spread * i / 10
                points[#points + 1] = { math.cos(a) * (r + thick), cy + math.sin(a) * (r + thick) }
            end
            for i = 10, 0, -1 do
                local a = math.pi / 2 - spread + 2 * spread * i / 10
                points[#points + 1] = { math.cos(a) * r, cy + math.sin(a) * r }
            end
            band[#band + 1] = { z = z, points = points }
        end
        builder:loft(band, true)
        -- Struts from the hull's top up to the hood, fore and aft.
        for _, f in ipairs({ 0.25, 0.75 }) do
            local z = hull.zMin + L * (from + (to - from) * f)
            local s = section(rings, z)
            local cy = (s.top + s.bottom) / 2
            local top, r = s.top, (s.top - cy) + gap
            box(builder, 0, (top + cy + r) / 2, z, L * 0.004, (cy + r - top) / 2 + thick, L * 0.012)
        end
    end

    if parts.halo then
        -- A ring round the hull on four spokes. `halo` = {at, gap, thickness}.
        local halo = parts.halo
        local z = hull.zMin + L * (halo.at or 0.6)
        local s = section(rings, z)
        local cy = (s.top + s.bottom) / 2
        local r = math.max(s.width, s.top - cy) + (halo.gap or 0.5) * hull.width
        local tr = L * (halo.thickness or 0.012)
        local torus = {}
        for k = 0, 32 do
            local phi = math.pi / 2 + k / 32 * math.pi * 2
            local px, py = math.cos(phi) * r, cy + math.sin(phi) * r
            local points = {}
            for i = 0, 7 do
                local a = i / 8 * math.pi * 2
                -- The tube's section: round the ring's radius and along z.
                points[#points + 1] = { px + math.cos(phi) * math.cos(a) * tr, py + math.sin(phi) * math.cos(a) * tr,
                    z + math.sin(a) * tr * 1.6 }
            end
            torus[#torus + 1] = { z = z, points = points }
        end
        builder:loft(torus, true)
        for _, spoke in ipairs({ { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }) do
            local inner = spoke[1] ~= 0 and s.width or (spoke[2] > 0 and s.top - cy or cy - s.bottom)
            local mid = (inner + r) / 2
            local half = (r - inner) / 2
            if spoke[1] ~= 0 then
                box(builder, spoke[1] * mid, cy, z, half, tr * 0.5, tr * 0.8)
            else
                box(builder, 0, cy + spoke[2] * mid, z, tr * 0.5, half, tr * 0.8)
            end
        end
    end

    if parts.spear then
        -- A long boom forward of the nose, tapering to a point: a sensor spar or a ram.
        local nose = section(rings, hull.zMin + L * 0.02)
        local cy = (nose.top + nose.bottom) / 2
        local len = L * (parts.spear.length or 0.3)
        local r0 = math.max(nose.width * 0.35, L * 0.006)
        local spear = {}
        for k, f in ipairs({ -0.05, 0.3, 0.7, 1 }) do
            local points = {}
            local r = r0 * (1 - f * 0.92)
            for i = 0, 7 do
                local a = math.pi / 2 + i / 8 * math.pi * 2
                points[#points + 1] = { math.cos(a) * r, cy + math.sin(a) * r }
            end
            spear[k] = { z = hull.zMin - len * f, points = points }
        end
        -- Nose to tail order for the loft.
        local ordered = {}
        for i = #spear, 1, -1 do ordered[#ordered + 1] = spear[i] end
        builder:loft(ordered, true)
    end

    if parts.fin then
        local z = hull.zMin + L * 0.8
        local s = section(rings, z)
        local hy = math.max(s.top - s.bottom, L * 0.03) * 0.3
        box(builder, 0, s.top + hy * 0.6, z, L * 0.003, hy, L * 0.045)
    end

    -- Details: plating, vents, antennas, sensor domes and blocks over the upper hull and its sides,
    -- each mirrored; `greebles` how many, `plates` how many of the flush plates (the seams of the hull).
    local kinds = { "block", "plate", "plate", "vent", "antenna", "dome" }
    -- The mounts' sockets (placed before the parts): no detail goes over one, or the mount would sit
    -- on the detail instead of the hull.
    local clear = L * 0.045
    local function nearSocket(x, z)
        for _, socket in ipairs(builder.sockets) do
            local q = socket.localPosition
            if q and math.abs(math.abs(x) - math.abs(q[1])) < clear and math.abs(z - q[3]) < clear then return true end
        end
        return false
    end
    local function place(kind, p, z, nx)
        local size = L * rng:getUniformRange(0.006, 0.02)
        local x, y, pz = p[1], p[2], p[3] or z
        if nearSocket(x, pz) then return end
        local mirror = math.abs(x) > size * 1.2
        local sides = mirror and { 1, -1 } or { 0 }
        for _, sign in ipairs(sides) do
            local bx = sign == 0 and 0 or x * sign
            if kind == "plate" then
                -- A wide, thin plate set into the surface: its edges read as seams.
                local hx, hz = size * rng:getUniformRange(1.2, 2.2), size * rng:getUniformRange(1.5, 3.5)
                if nx then
                    box(builder, bx, y, pz, size * 0.08, hx, hz)
                else
                    box(builder, bx, y + size * 0.02, pz, hx, size * 0.06, hz)
                end
            elseif kind == "vent" then
                -- A row of slats along the hull.
                for k = -2, 2 do
                    if nx then
                        box(builder, bx, y + k * size * 0.5, pz, size * 0.12, size * 0.12, size * 1.2)
                    else
                        box(builder, bx + k * size * 0.5, y + size * 0.1, pz, size * 0.12, size * 0.12, size * 1.2)
                    end
                end
            elseif kind == "antenna" and not nx then
                box(builder, bx, y + size * 2.5, pz, size * 0.08, size * 2.5, size * 0.08)
                box(builder, bx, y + size * 0.15, pz, size * 0.4, size * 0.15, size * 0.4)
            elseif kind == "dome" and not nx then
                local dome = {}
                for _, step in ipairs({ { -1, 0.3 }, { -0.6, 0.85 }, { 0, 1 }, { 0.6, 0.85 }, { 1, 0.3 } }) do
                    local points = {}
                    for i = 0, 9 do
                        local a = i / 10 * math.pi * 2
                        points[#points + 1] = { bx + math.cos(a) * size * step[2], y + math.sin(a) * size * step[2] * 0.7 }
                    end
                    dome[#dome + 1] = { z = pz + step[1] * size, points = points }
                end
                builder:loft(dome)
            else
                local hx, hy, hz = size * rng:getUniformRange(0.6, 1.4), size * rng:getUniformRange(0.3, 0.8),
                    size * rng:getUniformRange(0.8, 2.5)
                if nx then box(builder, bx, y, pz, hy, hx, hz) else box(builder, bx, y + hy * 0.4, pz, hx, hy, hz) end
            end
        end
    end
    -- Machinery comes in groups, as fitted equipment does: most details bring one to three more of
    -- their kind in a row along the hull beside them (they count toward `greebles`).
    local total = (parts.greebles or 0) + (parts.plates or 0)
    local i = 0
    while i < total do
        i = i + 1
        local z = hull.zMin + L * rng:getUniformRange(0.12, 0.92)
        local s = section(rings, z)
        local kind = i <= (parts.plates or 0) and "plate" or kinds[math.floor(rng:getUniform() * #kinds) + 1]
        -- Upper hull most of the time, the sides now and then.
        local onSide = rng:getUniform() < 0.3
        local candidates = {}
        for _, p in ipairs(s.ring.points) do
            local h = s.top - s.bottom
            if onSide then
                if p[1] > s.width * 0.85 and math.abs(p[2] - (s.top + s.bottom) / 2) < h * 0.3 then
                    candidates[#candidates + 1] = p
                end
            elseif p[1] >= 0 and p[2] > s.bottom + h * 0.55 and p[1] < s.width * 0.8 then
                candidates[#candidates + 1] = p
            end
        end
        if #candidates > 0 then
            local p = candidates[math.floor(rng:getUniform() * #candidates) + 1]
            place(kind, p, z, onSide)
            if kind ~= "plate" and rng:getUniform() < 0.6 then
                local extra = math.min(rng:getInt(1, 3), total - i)
                local step = L * rng:getUniformRange(0.025, 0.04) * (rng:getUniform() < 0.5 and -1 or 1)
                for k = 1, extra do
                    local zk = z + step * k
                    if zk > hull.zMin + L * 0.08 and zk < hull.zMax - L * 0.05 then
                        local sk = section(rings, zk)
                        -- The ring point nearest the first one's place, on this ring.
                        local best, bestD
                        for _, q in ipairs(sk.ring.points) do
                            local d = (q[1] - p[1]) ^ 2 + (q[2] - p[2]) ^ 2
                            if q[1] >= 0 and (not bestD or d < bestD) then best, bestD = q, d end
                        end
                        if best then place(kind, best, zk, onSide) end
                    end
                    i = i + 1
                end
            end
        end
    end
end

return HullParts()

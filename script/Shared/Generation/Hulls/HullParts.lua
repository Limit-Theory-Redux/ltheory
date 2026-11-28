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
---@field greebles integer|nil How many (each mirrored)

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
        for _, at in ipairs(places) do nozzle(builder, at[1] * w, cy + at[2] * h, hull.zMax, r, L) end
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
        builder:loft(canopy)
    end

    if parts.bridge then
        -- Two stacked blocks on the aft top, the upper one smaller and set back.
        local z = hull.zMin + L * 0.68
        local s = section(rings, z)
        local hx, hy, hz = math.max(s.width * 0.3, L * 0.02), L * 0.025, L * 0.06
        box(builder, 0, s.top + hy * 0.8, z, hx, hy, hz)
        box(builder, 0, s.top + hy * 2.3, z + hz * 0.3, hx * 0.65, hy * 0.7, hz * 0.6)
    end

    if parts.fin then
        local z = hull.zMin + L * 0.8
        local s = section(rings, z)
        local hy = math.max(s.top - s.bottom, L * 0.03) * 0.3
        box(builder, 0, s.top + hy * 0.6, z, L * 0.003, hy, L * 0.045)
    end

    for _ = 1, parts.greebles or 0 do
        -- A small block on the upper hull, and its mirror.
        local z = hull.zMin + L * rng:getUniformRange(0.15, 0.92)
        local s = section(rings, z)
        local upper = {}
        for _, p in ipairs(s.ring.points) do
            if p[1] >= 0 and p[2] > s.bottom + (s.top - s.bottom) * 0.4 then upper[#upper + 1] = p end
        end
        if #upper > 0 then
            local p = upper[math.floor(rng:getUniform() * #upper) + 1]
            local size = L * rng:getUniformRange(0.006, 0.018)
            local hx, hy, hz = size * rng:getUniformRange(0.6, 1.4), size * rng:getUniformRange(0.3, 0.8),
                size * rng:getUniformRange(0.8, 2.5)
            -- On the point itself (a swept wing's points lie off their ring's z).
            local x, y, pz = p[1] * 0.92, p[2] + hy * 0.4, p[3] or z
            if x < hx * 1.2 then
                box(builder, 0, y, pz, hx, hy, hz)
            else
                box(builder, x, y, pz, hx, hy, hz)
                box(builder, -x, y, pz, hx, hy, hz)
            end
        end
    end
end

return HullParts()

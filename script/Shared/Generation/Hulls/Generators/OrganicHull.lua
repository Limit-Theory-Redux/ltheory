-- An organic, alien hull: no hard-surface engineering but grown forms. A body swept along a curved
-- spine (a hump or a sag), its section lobed (3 to 6 ridges running its length), swelling in several
-- bulges and drawn to points at both ends; crescent blades curving back from it as wings; tendrils
-- trailing from the tail, curling out; ridged carapace plates along the back. All mirrored, shaded very
-- smooth. The seed varies every proportion within the style's ranges; `variants` give a species several
-- body plans. Hardpoints sit on decks along the back, or on the blades (or the fore back without
-- blades).
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class OrganicHull
---@overload fun(self: OrganicHull): OrganicHull class internal
---@overload fun(): OrganicHull class external
local OrganicHull = Class("OrganicHull", function(self)
    self.id = "organic"
end)

-- Where along a blade (share of its span) mounts sit: a fighter's guns, a frigate's decks. Each is
-- in the middle of a blade quad (its rings are a tenth of the span apart), never on a ring's edge.
local BLADE_GUNS = { 0.55, 0.45 }
local BLADE_DECKS = { 0.15, 0.55, 0.85 }

local function pick(rng, range)
    if type(range) == "number" then return range end
    return rng:getUniformRange(range[1], range[2])
end

---@param seed integer
---@param params table {length, girth, height, bend, lobes, lobeDepth, bulges, blades, tendrils, plates,
---hardpoints, albedo} (number ranges as {lo, hi})
---@return table {mesh, sockets, generator}
function OrganicHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local L = pick(rng, params.length or { 9, 12 })
    local R = pick(rng, params.girth or { 0.9, 1.2 })
    local H = pick(rng, params.height or { 0.6, 0.9 })
    local bend = pick(rng, params.bend or { -0.6, 0.8 })
    local lobes = math.floor(pick(rng, params.lobes or { 3, 6.99 }))
    local lobeDepth = pick(rng, params.lobeDepth or { 0.08, 0.22 })
    -- Bulges: swellings along the body, each a bell at a place.
    local bulges = {}
    for i = 1, math.floor(pick(rng, params.bulges or { 2, 4.99 })) do
        bulges[i] = { at = rng:getUniformRange(0.2, 0.85), width = rng:getUniformRange(0.06, 0.16),
            amount = rng:getUniformRange(0.15, 0.45) }
    end

    ---The body's scale at u (0 nose, 1 tail): pointed at both ends, swelling at the bulges.
    local function scaleAt(u)
        local s = math.sin(math.pi * u) ^ 0.6
        for _, b in ipairs(bulges) do
            local d = (u - b.at) / b.width
            s = s * (1 + b.amount * math.exp(-d * d))
        end
        return math.max(s, 0.02)
    end
    ---The spine's height at u.
    local function spineAt(u)
        return bend * H * math.sin(math.pi * u)
    end

    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.mountForm or "organic"
    local rings = {}
    local stations, sides = 48, 36
    for k = 0, stations do
        local u = k / stations
        local s = scaleAt(u)
        local y0 = spineAt(u)
        local points = {}
        for i = 0, sides - 1 do
            -- Measured from straight up, so the lobes are mirrored left to right.
            local a = math.pi / 2 + i / sides * math.pi * 2
            local lobe = 1 + lobeDepth * math.cos(lobes * (a - math.pi / 2))
            points[#points + 1] = { math.cos(a) * R * s * lobe, y0 + math.sin(a) * H * s * lobe }
        end
        rings[#rings + 1] = { z = (u - 0.5) * L, points = points }
    end
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)
    HullParts:add(builder, rings, seed, params.parts)

    -- Carapace plates: overlapping ridged scales along the back, each a flattened lobe.
    for k = 1, math.floor(pick(rng, params.plates or { 3, 7.99 })) do
        local u = 0.25 + 0.6 * (k - 0.5) / 8 + rng:getUniformRange(-0.02, 0.02)
        local s = scaleAt(u)
        local top = spineAt(u) + H * s * (1 + lobeDepth)
        local plate = {}
        for _, step in ipairs({ { -1, 0.2 }, { -0.4, 1 }, { 0.5, 0.9 }, { 1, 0.15 } }) do
            local points = {}
            for i = 0, 11 do
                local a = i / 12 * math.pi * 2
                points[#points + 1] = { math.cos(a) * R * s * 0.55 * step[2], top + math.sin(a) * H * s * 0.12 * step[2] }
            end
            plate[#plate + 1] = { z = (u - 0.5) * L + step[1] * L * 0.05, points = points }
        end
        builder:loft(plate)
    end

    -- Blades: crescents curving out and back from the body, thin, pointed.
    ---A point on the starboard blade's top surface, `t` of the way out (nil without blades).
    ---@type (fun(t: number): number, number, number)|nil
    local bladePoint = nil
    local blades = params.blades
    if blades then
        local atU = pick(rng, blades.at or { 0.45, 0.6 })
        local span = pick(rng, blades.span or { 2.2, 3.4 }) * R
        local chord = pick(rng, blades.chord or { 0.18, 0.28 }) * L
        local curve = pick(rng, blades.curve or { 0.4, 1.1 })
        local droop = pick(rng, blades.droop or { -0.4, 0.3 }) * H
        local thick = pick(rng, blades.thickness or { 0.06, 0.12 }) * H
        local rootX = R * scaleAt(atU) * 0.8
        local rootZ = (atU - 0.5) * L
        for _, sign in ipairs({ -1, 1 }) do
            local blade = {}
            local n = 10
            for k = 0, n do
                local t = k / n
                local x = sign * (rootX + span * t)
                local z = rootZ + curve * span * t * t
                local y = spineAt(atU) + droop * t * t
                local c = chord * (1 - t) ^ 0.7 * 0.5 + chord * 0.02
                local th = thick * (1 - t * 0.85)
                local points = {}
                for i = 0, 9 do
                    local a = i / 10 * math.pi * 2
                    points[#points + 1] = { x, y + math.sin(a) * th, z + math.cos(a) * c }
                end
                blade[#blade + 1] = { z = z, points = points }
            end
            builder:tagged(builder.Tag.Wing, function() builder:loft(blade, true) end)
            if sign == 1 then
                bladePoint = function(t)
                    return rootX + span * t, spineAt(atU) + droop * t * t + thick * (1 - t * 0.85), rootZ + curve * span * t * t
                end
            end
        end
    end

    -- Tendrils: thin tubes trailing from the tail, curling outward.
    local tendrils = params.tendrils
    if tendrils then
        for _ = 1, math.floor(pick(rng, tendrils.pairs or { 1, 2.99 })) do
            local len = pick(rng, tendrils.length or { 0.3, 0.55 }) * L
            local curl = pick(rng, tendrils.curl or { 0.4, 1.2 })
            local startU = rng:getUniformRange(0.78, 0.9)
            local s = scaleAt(startU)
            local angle = rng:getUniformRange(0.2, 1.2)
            for _, sign in ipairs({ -1, 1 }) do
                local tube = {}
                for k = 0, 8 do
                    local t = k / 8
                    local ox = sign * (R * s * math.cos(angle) + curl * len * t * t * 0.6)
                    local oy = spineAt(startU) + H * s * math.sin(angle) * (1 - t) - curl * len * t * t * 0.2
                    local oz = (startU - 0.5) * L + len * t
                    local r = R * 0.12 * (1 - t) + 0.01
                    local points = {}
                    for i = 0, 7 do
                        local a = i / 8 * math.pi * 2
                        points[#points + 1] = { ox + math.cos(a) * r, oy + math.sin(a) * r, oz }
                    end
                    tube[#tube + 1] = { z = oz, points = points }
                end
                builder:loft(tube, true)
            end
        end
    end

    -- Hardpoints: a frigate's decks (`at`) along its blades, or along its back without them; else
    -- on the blades, else on the fore back.
    for i, descriptor in ipairs(params.hardpoints or {}) do
        if descriptor.at and bladePoint then
            -- Along the blades, spread out from root to tip (the back tapers and carries carapace
            -- plates; a blade's top is broad and level).
            local x, y, z = bladePoint(BLADE_DECKS[i] or 0.25)
            HullCommon:socketPair(builder, descriptor, x, y, z, nil, 0.3, builder.Tag.Wing)
        elseif descriptor.at then
            local u = descriptor.at
            HullCommon:socketPair(builder, descriptor, R * scaleAt(u) * (descriptor.xFactor or 0.5) * 0.5,
                spineAt(u) + H * scaleAt(u), (u - 0.5) * L, nil, R * scaleAt(u) * 0.15, builder.Tag.Body)
        elseif bladePoint then
            local x, y, z = bladePoint(BLADE_GUNS[i] or 0.35)
            HullCommon:socketPair(builder, descriptor, x, y, z, nil, 0.4, builder.Tag.Wing)
        else
            local u = 0.3
            HullCommon:socketPair(builder, descriptor, R * scaleAt(u) * 0.4, spineAt(u) + H * scaleAt(u), (u - 0.5) * L, nil, 0.3,
                builder.Tag.Body)
        end
    end
    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 65)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(),
        generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.22 }, sockets) }
end

return OrganicHull()

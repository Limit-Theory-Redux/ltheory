-- A warship hull (the fractal-flame prototype, its maths and defaults): the mirrored outline bent by
-- flame variations (linear 1, swirl 0.3 by default), about 7 wide and 10 tall, extruded `length` (22)
-- along z in `steps` rings through the modifier stack: armour ribs (8 divisions) and a dorsal ridge
-- over a flat belly by default; a wedge taper and the thickening when asked. Its mount decks are pairs
-- of sockets on its top at places along the length (`sockets`: descriptors with `at`, 0 the nose to 1
-- the tail, and `xFactor`, the share of the half-width out from the keel).
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local FractalOutline = require("Shared.Generation.Hulls.FractalOutline")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class FractalExtrudeHull
---@overload fun(self: FractalExtrudeHull): FractalExtrudeHull class internal
---@overload fun(): FractalExtrudeHull class external
local FractalExtrudeHull = Class("FractalExtrudeHull", function(self)
    self.id = "fractal-extrude"
end)

-- Flame weights from the seed when the params give none: the prototype's linear and swirl, the swirl
-- varied, with now and then another variation.
local function drawWeights(rng)
    return {
        linear = 1,
        swirl = rng:getUniformRange(0.15, 0.6),
        sine = rng:getUniform() < 0.35 and rng:getUniformRange(0.1, 0.8) or 0,
        horseshoe = rng:getUniform() < 0.25 and rng:getUniformRange(0.05, 0.4) or 0,
        polar = rng:getUniform() < 0.2 and rng:getUniformRange(0.05, 0.4) or 0,
    }
end

---@param seed integer
---@param params table {weights, count, steps, length, scale {x, y, z}, modifiers, sockets, flat}
---@return table {mesh, sockets, generator}
function FractalExtrudeHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local outline = FractalOutline:points(params.weights or drawWeights(rng), params.count or 48)
    local steps = params.steps or 40
    local length = params.length or 22
    local scale = params.scale or { 1, 0.6, 1.2 }
    local modifiers = params.modifiers or { ribs = 8, dorsal = 1.35 }
    local builder = HullBuilder()
    local rings = {}
    for k = 0, steps do
        local t = k / steps * 2 - 1
        local z = t * length / 2
        local points = {}
        for i, q in ipairs(outline) do points[i] = { q[1], q[2] } end
        HullShapes:modify(points, t, z, modifiers)
        for _, p in ipairs(points) do p[1], p[2] = p[1] * scale[1], p[2] * scale[2] end
        rings[#rings + 1] = { z = z * scale[3], points = points }
    end
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)
    for _, descriptor in ipairs(params.sockets or {}) do
        local ring = rings[math.floor(steps * (descriptor.at or 0.3) + 0.5) + 1]
        local width = 0
        for _, p in ipairs(ring.points) do width = math.max(width, p[1]) end
        local x = width * (descriptor.xFactor or 0.5)
        local top, best = 0, math.huge
        for _, p in ipairs(ring.points) do
            if p[2] > 0 and math.abs(p[1] - x) < best then best, top = math.abs(p[1] - x), p[2] end
        end
        HullCommon:socketPair(builder, descriptor, x, top, ring.z, nil, width * 0.08)
    end
    -- Parts last: they keep clear of the mounts' sockets.
    HullParts:add(builder, rings, seed, params.parts)
    local mesh, sockets = builder:finish(params.radius, params.flat)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), generator = HullCommon:record(self.id, seed, {}, sockets) }
end

return FractalExtrudeHull()

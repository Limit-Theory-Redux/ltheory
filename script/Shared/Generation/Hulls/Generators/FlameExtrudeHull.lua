-- A slab (the hull constructor's right view, its maths and defaults): every flame point a ring of its
-- own (length 20), each a slab `depth` high whose width is the flame's (u * 8 either side), its edges
-- drawn in by the bevel. Broad and flat: freighters and haulers.
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local FlameProfile = require("Shared.Generation.Hulls.FlameProfile")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class FlameExtrudeHull
---@overload fun(self: FlameExtrudeHull): FlameExtrudeHull class internal
---@overload fun(): FlameExtrudeHull class external
local FlameExtrudeHull = Class("FlameExtrudeHull", function(self)
    self.id = "flame-extrude"
end)

---@param seed integer
---@param params table {preset, noise, pinch, count, length, slices, depth, bevel, modifiers, hardpoints, flat}
---@return table {mesh, sockets, generator}
function FlameExtrudeHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local preset = HullCommon:preset(rng, params)
    local length, depth, bevel = params.length or 40, params.depth or 4, params.bevel or 0.4
    local slices = params.slices or 16
    local stations = FlameProfile:stations(FlameProfile:sample(rng, {
        preset = preset, noise = params.noise, pinch = params.pinch, count = params.count or 150,
    }), length)
    local builder = HullBuilder()
    local rings = {}
    for _, st in ipairs(stations) do
        local r = math.max(st.r, 0.05)
        -- Up the right side, down the left: the slab's edge drawn in toward its top and bottom.
        local right = {}
        for s = 0, slices - 1 do
            local t = s / (slices - 1) - 0.5
            local mod = 1
            if bevel > 0 then mod = 1 - (math.abs(t) * 2) ^ (2 / math.max(0.05, bevel)) * 0.2 end
            right[#right + 1] = { r * mod, t * depth }
        end
        local points = {}
        for i = 1, #right do points[#points + 1] = right[i] end
        for i = #right, 1, -1 do points[#points + 1] = { -right[i][1], right[i][2] } end
        rings[#rings + 1] = { z = st.z, points = HullShapes:modify(points, st.z / length * 2, st.z, params.modifiers or {}) }
    end
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)
    for _, descriptor in ipairs(params.hardpoints or {}) do
        local st = stations[math.max(1, math.floor(#stations * (descriptor.at or 0.3)))]
        HullCommon:socketPair(builder, descriptor, st.r * (descriptor.xFactor or 0.5), depth / 2, st.z, nil, 0.5)
    end
    -- Parts last: they keep clear of the mounts' sockets.
    HullParts:add(builder, rings, seed, params.parts)
    local mesh, sockets = builder:finish(params.radius, params.flat)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), generator = HullCommon:record(self.id, seed, { preset = preset }, sockets) }
end

return FlameExtrudeHull()

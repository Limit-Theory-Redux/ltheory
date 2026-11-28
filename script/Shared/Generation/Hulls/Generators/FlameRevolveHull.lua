-- A spindle (the hull constructor's left view, its maths and defaults): every flame point a ring of
-- its own (length 40 by default, the prototype's longest; radius u * 8), revolved round the length; `prismSides` facets it. A station's,
-- a tanker's or a capital's body.
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local FlameProfile = require("Shared.Generation.Hulls.FlameProfile")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class FlameRevolveHull
---@overload fun(self: FlameRevolveHull): FlameRevolveHull class internal
---@overload fun(): FlameRevolveHull class external
local FlameRevolveHull = Class("FlameRevolveHull", function(self)
    self.id = "flame-revolve"
end)

---@param seed integer
---@param params table {preset, noise, pinch, count, length, slices, prismSides, modifiers, flat}
---@return table {mesh, sockets, generator}
function FlameRevolveHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local preset = HullCommon:preset(rng, params)
    local length = params.length or 40
    local stations = FlameProfile:stations(FlameProfile:sample(rng, {
        preset = preset, noise = params.noise, pinch = params.pinch, count = params.count or 150,
    }), length)
    local sides = params.prismSides or params.slices or 16
    local builder = HullBuilder()
    local rings = {}
    for _, st in ipairs(stations) do
        local points = HullShapes:circle(sides, math.max(st.r, 0.05), 1, 0)
        rings[#rings + 1] = { z = st.z, points = HullShapes:modify(points, st.z / length * 2, st.z, params.modifiers or {}) }
    end
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)
    -- Parts last: they keep clear of the mounts' sockets.
    HullParts:add(builder, rings, seed, params.parts)
    local mesh, sockets = builder:finish(params.radius, params.flat)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), generator = HullCommon:record(self.id, seed, { preset = preset }, sockets) }
end

return FlameRevolveHull()

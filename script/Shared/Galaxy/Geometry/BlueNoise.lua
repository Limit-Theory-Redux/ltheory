-- Blue-noise placement of exactly `count` points against a galaxy field, in 2D or 3D, by the engine
-- (`BluePoints`, engine/lib/phx/src/procgen/blue_noise.rs): candidates drawn against the density,
-- then dart throwing with a spacing that shrinks where the density is high, at the widest spacing
-- that keeps `count`.

local BlueNoise = {}

---@class BlueNoiseOptions
---@field count integer Points wanted
---@field field GalaxyField The density (its dimensions are the points')
---@field radius number Points lie within this distance of the axis (galaxy units: 1)
---@field height number|nil Half-thickness in 3D
---@field rng RNG
---@field oversample number|nil Candidates per point wanted (default 6)
---@field maxSpread number|nil The widest spacing over the narrowest (default 3)

---@param o BlueNoiseOptions
---@return number[] xs
---@return number[] ys
---@return number[] zs
---@return number[] ds The density at each point, over the field's peak
function BlueNoise.sample(o)
    local points = BluePoints.Sample(o.field.native, o.count, o.radius or 1, o.height or 0, o.oversample or 0,
        o.maxSpread or 0, o.rng:get31())
    local xs, ys, zs, ds = {}, {}, {}, {}
    for i = 1, points:count() do
        xs[i], ys[i], zs[i], ds[i] = points:x(i - 1), points:y(i - 1), points:z(i - 1), points:density(i - 1)
    end
    return xs, ys, zs, ds
end

return BlueNoise

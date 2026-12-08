-- Blue-noise placement of exactly `count` points against a galaxy field, in 2D or 3D, by the engine
-- (`BluePoints`, engine/lib/phx/src/procgen/blue_noise.rs): uniform Poisson-disc candidates, then
-- void-and-cluster thinning down to `count`, keeping more where the density is high.

local BlueNoise = {}

---@class BlueNoiseOptions
---@field count integer Points wanted
---@field field GalaxyField The density (its dimensions are the points')
---@field radius number Points lie within this distance of the axis (galaxy units: 1)
---@field height number|nil Half-thickness in 3D
---@field rng RNG
---@field candidates number|nil Candidates per point wanted (default 5)
---@field sigma number|nil The thinning's Gaussian width in candidate spacings (default 1.9)
---@field densityWeight number|nil 0 spreads the points evenly, 1 follows the density (default 1)
---@field cutoff number|nil Candidates below this share of the mean density are dropped (default 0.05)

---@param o BlueNoiseOptions
---@return number[] xs
---@return number[] ys
---@return number[] zs
---@return number[] ds The density at each point, over the candidates' peak
---@return integer candidates
function BlueNoise.sample(o)
    local points = BluePoints.Sample(o.field.native, o.count, o.radius or 1, o.height or 0, o.candidates or 0,
        o.sigma or 0, o.densityWeight or 1, o.cutoff or 0.05, o.rng:get31())
    local xs, ys, zs, ds = {}, {}, {}, {}
    for i = 1, points:count() do
        xs[i], ys[i], zs[i], ds[i] = points:x(i - 1), points:y(i - 1), points:z(i - 1), points:density(i - 1)
    end
    return xs, ys, zs, ds, points:candidateCount()
end

return BlueNoise

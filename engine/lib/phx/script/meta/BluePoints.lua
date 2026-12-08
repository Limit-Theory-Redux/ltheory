-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class BluePoints
BluePoints = {}

-- Exactly `count` points (fewer only when the candidates are fewer) within `radius` of the axis
-- and, in 3D, `height` of the plane, by void-and-cluster thinning of Poisson-disc candidates
-- against `field`. `candidates_per_point` (default 5 when 0), `sigma_factor` (the energy's
-- Gaussian width in candidate spacings, default 1.9 when 0) and `density_weight` (0 even, 1
-- following the density) tune it; candidates below `cutoff` times the mean density are dropped
-- first. Deterministic from `seed`.
---@param field DensityField
---@param count integer
---@param radius number
---@param height number
---@param candidatesPerPoint number
---@param sigmaFactor number
---@param densityWeight number
---@param cutoff number
---@param seed integer
---@return BluePoints
function BluePoints.Sample(field, count, radius, height, candidatesPerPoint, sigmaFactor, densityWeight, cutoff, seed) end

-- Points placed.
---@return integer
function BluePoints:count() end

-- Candidates the points were thinned from.
---@return integer
function BluePoints:candidateCount() end

-- The `i`th point's x (from 0).
---@param i integer
---@return number
function BluePoints:x(i) end

---@param i integer
---@return number
function BluePoints:y(i) end

---@param i integer
---@return number
function BluePoints:z(i) end

-- The density at the `i`th point, over the candidates' peak (0..1).
---@param i integer
---@return number
function BluePoints:density(i) end

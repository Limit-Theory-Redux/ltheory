-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class BluePoints
BluePoints = {}

-- Exactly `count` points (fewer only if the density is 0 almost everywhere) within `radius` of
-- the axis and, in 3D, `height` of the plane, by blue noise against `field`. `oversample`
-- candidates are drawn per point wanted (default 6 when 0), and sparse places get spacings at
-- most `max_spread` times the densest's (default 3 when 0). Deterministic from `seed`.
---@param field DensityField
---@param count integer
---@param radius number
---@param height number
---@param oversample number
---@param maxSpread number
---@param seed integer
---@return BluePoints
function BluePoints.Sample(field, count, radius, height, oversample, maxSpread, seed) end

-- Points placed.
---@return integer
function BluePoints:count() end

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

-- The density at the `i`th point, over the field's peak (about 0..1).
---@param i integer
---@return number
function BluePoints:density(i) end

-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class DensityField
DensityField = {}

-- An empty field over a galaxy of `dims` dimensions (2 or 3).
---@param dims integer
---@return DensityField
function DensityField.Create(dims) end

-- Adds a shape term. Its parameters, by kind:
-- - Disc: `a` scale length, `b` half-thickness (3D)
-- - Core: `a` Gaussian sigma, `b` its sigma in height (3D; 0: round)
-- - Arms: `a` count, `b` twist (radians over the radius), `c` width (share of the gap between
-- arms), `d` scale length, `e` half-thickness, `f` offset angle
-- - Bar: `a` half-length, `b` half-width, `c` angle, `d` half-thickness
-- - Ring: `a` radius, `b` width, `c` half-thickness
-- - Clusters: `a` sigma; its Gaussians come from `add_centre`
-- - Radial: `a` value at the centre, `b` at the rim
-- - Density: `a` power of the galaxy's density
-- - Constant: none
---@param kind DensityTermKind
---@param weight number
---@param a number
---@param b number
---@param c number
---@param d number
---@param e number
---@param f number
function DensityField:addTerm(kind, weight, a, b, c, d, e, f) end

-- Adds a Gaussian at `x, y, z` of relative weight `w` to the last term (a Clusters term).
---@param x number
---@param y number
---@param z number
---@param w number
function DensityField:addCentre(x, y, z, w) end

-- Adds a noise term: fractal simplex noise of `octaves` at `frequency`, shifted by the offset,
-- from `seed`. `multiply`: it scales the field by `1 + weight * noise`; else it adds
-- `weight * noise`.
---@param weight number
---@param frequency number
---@param octaves integer
---@param multiply boolean
---@param seed integer
---@param ox number
---@param oy number
---@param oz number
function DensityField:addNoise(weight, frequency, octaves, multiply, seed, ox, oy, oz) end

-- The field's value at a point, at least 0; `density` is the galaxy's density there (0..1),
-- for Density terms.
---@param x number
---@param y number
---@param z number
---@param density number
---@return number
function DensityField:sample(x, y, z, density) end

-- The index (from 0) of the shape term that adds most at the point, or -1 where none adds
-- anything; for naming the galaxy's region a point lies in.
---@param x number
---@param y number
---@param z number
---@return integer
function DensityField:region(x, y, z) end

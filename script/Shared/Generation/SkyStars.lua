--- The stars of a sky as points (vertex/sky_star, fragment/sky_star): many faint and few bright, crowded in
--- the band of far stars and in a few clusters. A star is a quad whose corners all share its direction; the
--- shaders make it as large on the screen as it is bright.
local SkyStars = {}

-- The faintest star's light, and how much brighter than it the brightest can be.
local FAINTEST, BRIGHTEST = 1.0, 3000
-- Stars spread evenly have this exponent: 10^0.6 times as many a magnitude fainter.
local EXPONENT = -1 / 1.5
-- The shares of the stars in the band and in clusters; the others lie all over the sky.
local IN_BAND, IN_CLUSTERS = 0.5, 0.06
-- How wide the band is (the sine of the angle off it, a normal distribution).
local BAND_WIDTH = 0.16
local CLUSTERS, CLUSTER_WIDTH = 5, 0.03

---A star's colour, linear, its brightest channel 1. Hot stars are few and bright, so among those seen by eye
---blue-white and orange ones are about as common.
---@param rng RNG
---@param light number
---@return number r, number g, number b
local function starColor(rng, light)
    local u = rng:getUniform()
    local hot = u < 0.35 + 0.1 * math.min(math.log10(light), 3)
    local kelvin = hot and rng:getUniformRange(7500, 16000) or rng:getUniformRange(3400, 7000)
    local c = Color.FromTemperature(kelvin, 2.2)
    local most = math.max(c.r, c.g, c.b)
    return c.r / most, c.g / most, c.b / most
end

---@param rng RNG
---@param count number
---@param axis number[] of the band of far stars (`SkyShape`)
---@return Mesh
function SkyStars.Create(rng, count, axis)
    local mesh = Mesh.Create()
    local n = Vec3f(axis[1], axis[2], axis[3]):normalize()
    local t, b = Math.OrthoBasis(n)
    local clusters = {}
    for i = 1, CLUSTERS do
        clusters[i] = { at = rng:getDir3(), width = CLUSTER_WIDTH * (0.4 + rng:getExp()) }
    end
    for _ = 1, count do
        local where, dir = rng:getUniform(), nil
        if where < IN_BAND then
            local a, off = rng:getUniformRange(0, 2 * math.pi), BAND_WIDTH * rng:getGaussian()
            dir = (t:scale(math.cos(a)) + b:scale(math.sin(a)) + n:scale(off)):normalize()
        elseif where < IN_BAND + IN_CLUSTERS then
            local cluster = rng:choose(clusters)
            dir = (cluster.at + rng:getDir3():scale(cluster.width * rng:getExp())):normalize()
        else
            dir = rng:getDir3()
        end
        local light = math.min(FAINTEST * math.max(rng:getUniform(), 1e-6) ^ EXPONENT, BRIGHTEST)
        local red, green, blue = starColor(rng, light)
        red, green, blue = red * light, green * light, blue * light
        local i = mesh:getVertexCount()
        mesh:addVertex(dir.x, dir.y, dir.z, red, green, blue, -1, -1)
        mesh:addVertex(dir.x, dir.y, dir.z, red, green, blue, 1, -1)
        mesh:addVertex(dir.x, dir.y, dir.z, red, green, blue, 1, 1)
        mesh:addVertex(dir.x, dir.y, dir.z, red, green, blue, -1, 1)
        mesh:addQuad(i, i + 1, i + 2, i + 3)
    end
    return mesh
end

return SkyStars

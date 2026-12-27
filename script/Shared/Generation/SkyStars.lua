--- The stars of a sky as points (vertex/sky_star, fragment/sky_star): many faint and few bright, crowded in the
--- band of far stars and in a few clusters, most behind the sky's gas and some before it. The young stars that
--- light the gas are among them, each in a small cluster of its own. A star is a quad whose corners all share
--- its direction; the shaders make it as large on the screen as it is bright.
local FrameScheduler = require("Shared.Tools.FrameScheduler")

local SkyStars = {}

-- In a task, how many stars are made between two looks at the frame's time.
local AT_ONCE = 500

-- The faintest star's light, and how much brighter than it the brightest can be.
local FAINTEST, BRIGHTEST = 1.0, 3000
-- Stars spread evenly have this exponent: 10^0.6 times as many a magnitude fainter.
local EXPONENT = -1 / 1.5
-- The shares of the stars in the band and in clusters; the others lie all over the sky.
local IN_BAND, IN_CLUSTERS = 0.5, 0.06
-- How wide the band is (the sine of the angle off it, a normal distribution).
local BAND_WIDTH = 0.16
local CLUSTERS, CLUSTER_WIDTH = 5, 0.03
-- The share of the stars that stand before the gas, so that no part of the sky is without any.
local BEFORE_GAS = 0.45
-- The light of a young star that lights the gas, and how many smaller ones stand round it within which angle.
local YOUNG_LIGHT, YOUNG_COUNT, YOUNG_WIDTH = 1600, 60, 0.045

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

---@param mesh Mesh
---@param dir Vec3f
---@param before boolean it stands before the sky's gas
---@param r number
---@param g number
---@param b number
local function addStar(mesh, dir, before, r, g, b)
    local at = before and dir:scale(2) or dir
    local i = mesh:getVertexCount()
    mesh:addVertex(at.x, at.y, at.z, r, g, b, -1, -1)
    mesh:addVertex(at.x, at.y, at.z, r, g, b, 1, -1)
    mesh:addVertex(at.x, at.y, at.z, r, g, b, 1, 1)
    mesh:addVertex(at.x, at.y, at.z, r, g, b, -1, 1)
    mesh:addQuad(i, i + 1, i + 2, i + 3)
end

---@param rng RNG
---@return number
local function starLight(rng)
    return math.min(FAINTEST * math.max(rng:getUniform(), 1e-6) ^ EXPONENT, BRIGHTEST)
end

---The stars that light the gas, in the hollows they have cleared: seen from here, and hot.
---@param mesh Mesh
---@param rng RNG
---@param young SkyStar[]
local function addYoung(mesh, rng, young)
    local brightest = math.max(young[1].light[1], young[1].light[2], young[1].light[3])
    for _, star in ipairs(young) do
        local middle = Vec3f(star.at[1], star.at[2], star.at[3]):normalize()
        local share = math.max(star.light[1], star.light[2], star.light[3]) / brightest
        local light = YOUNG_LIGHT * share * share
        addStar(mesh, middle, true, 0.75 * light, 0.86 * light, light)
        for _ = 1, YOUNG_COUNT do
            local dir = (middle + rng:getDir3():scale(YOUNG_WIDTH * rng:getExp())):normalize()
            local l = 2 * starLight(rng)
            addStar(mesh, dir, rng:getUniform() < 0.5, 0.75 * l, 0.86 * l, l)
        end
    end
end

---@param rng RNG
---@param count number
---@param shape SkyShape
---@return Mesh
function SkyStars.Create(rng, count, shape)
    local mesh = Mesh.Create()
    local axis = shape.axis
    local n = Vec3f(axis[1], axis[2], axis[3]):normalize()
    local t, b = Math.OrthoBasis(n)
    local clusters = {}
    for i = 1, CLUSTERS do
        clusters[i] = { at = rng:getDir3(), width = CLUSTER_WIDTH * (0.4 + rng:getExp()) }
    end
    for i = 1, count do
        if i % AT_ONCE == 0 then FrameScheduler:checkpoint() end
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
        local light = starLight(rng)
        local red, green, blue = starColor(rng, light)
        addStar(mesh, dir, rng:getUniform() < BEFORE_GAS, red * light, green * light, blue * light)
    end
    addYoung(mesh, rng, shape.stars)
    return mesh
end

return SkyStars

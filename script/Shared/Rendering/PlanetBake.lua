--- Bakes a planet's maps from its recipe (PlanetRecipes.lua) with
--- `gen/planetbake.glsl`: one pass per cube map. Behind a loading screen the
--- cube generation hands frames back between slices (`TexGen.pause`), so a
--- bake never stalls the screen.
---
---   surface  RGBA8, the resolution asked: albedo (square root) and the sea
---   detail   RGBA8, the same: the object-space normal and what glows (omitted for non-glowing giants)
---   clouds   R8, half of it: the cloud cover (only if the recipe has clouds)
---
--- At 1024 that is 8 bytes a texel with mips (about 64 MB), as the one
--- RGBA16F cube of the older look was.
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local PlanetRecipes = require("Shared.Rendering.PlanetRecipes")

local PlanetBake = {}

PlanetBake.Pass = { Surface = 0, Detail = 1, Clouds = 2 }

---@class (exact) PlanetMaps
---@field surface TexCube
---@field detail TexCube|nil
---@field clouds TexCube|nil

--- The `Params` of one pass: the recipe's, where in the noise, which pass.
---@param recipe PlanetRecipe
---@param offset Vec3f
---@param pass number
---@return table<string, number|Vec3f>
local function passArgs(recipe, offset, pass)
    local b = recipe.bake
    return {
        seedOffset = offset, pass = pass,
        archetype = b.archetype, seaLevel = b.seaLevel, landScale = b.landScale,
        mountains = b.mountains, moisture = b.moisture, iceCap = b.iceCap,
        cities = b.cities, cloudCover = b.cloudCover, relief = b.relief,
        frozen = b.frozen, craters = b.craters, melt = b.melt,
        storm1 = b.storm1, storm2 = b.storm2, storm3 = b.storm3,
        bands = b.bands, turbulence = b.turbulence, stain = b.stain,
        cloudSoft = b.cloudSoft,
        colDeep = b.colDeep, colShallow = b.colShallow, colSand = b.colSand,
        colGrass = b.colGrass, colForest = b.colForest, colRock = b.colRock,
        colTundra = b.colTundra, colSnow = b.colSnow,
    }
end

--- Bake the maps of a planet.
---@param recipe PlanetRecipe
---@param rng RNG the planet's (it picks where in the noise the planet is)
---@param res integer the face size of the surface and detail maps
---@return PlanetMaps
function PlanetBake.bake(recipe, rng, res)
    -- Within a few hundred of the origin: the noise keeps its precision there
    local offset = Vec3f(rng:getUniformRange(0, 200), rng:getUniformRange(0, 200), rng:getUniformRange(0, 200))
    local b = recipe.bake
    local maps = {
        surface = GenUtil.ShaderToTexCube(res, TexFormat.RGBA8, 'gen/planetbake',
            passArgs(recipe, offset, PlanetBake.Pass.Surface)),
        detail = nil,
        clouds = nil,
    }
    if not (b.archetype == PlanetRecipes.Archetype.Giant and b.melt <= 0) then
        maps.detail = GenUtil.ShaderToTexCube(res, TexFormat.RGBA8, 'gen/planetbake',
            passArgs(recipe, offset, PlanetBake.Pass.Detail))
    end
    if recipe.clouds then
        maps.clouds = GenUtil.ShaderToTexCube(math.max(64, math.floor(res / 2)), TexFormat.R8, 'gen/planetbake',
            passArgs(recipe, offset, PlanetBake.Pass.Clouds))
    end
    return maps
end

return PlanetBake

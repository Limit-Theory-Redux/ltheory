-- The game's skybox: a nebula and a starfield generated from a seed, drawn
-- behind everything (Backdrop). It also sets the direction of the main light
-- (`CameraManager:setStarDir`) and the environment and irradiance maps the
-- materials reflect (`Renderer:setEnvironment`).

local Backdrop = require("Render.Backdrop")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local SkyboxEntity = require("Modules.CelestialObjects.Entities.SkyboxEntity")
local Generator = require("Shared.Generation.Generator")
local Starfield = require("Shared.Generation.Starfield")

local Skybox = {}

---Generates the nebula, the stars and the light direction of a seed, and
---makes them the scene's light and environment.
---@param seed GameSeed
---@return BackdropState
local function generate(seed)
    require("Shared.Generation.Nebula1")
    local nebulaRNG = RNG.Create(seed + 0xC0104FULL)
    local starAngle = nebulaRNG:getDir2()
    local starDir = Vec3f(starAngle.x, 0, starAngle.y)
    local genNebula = Generator.Get('Nebula', nebulaRNG) --[[@as fun(rng: RNG, res: integer, starDir: Vec3f): TexCube]]
    local envMap = genNebula(nebulaRNG, Config.gen.nebulaRes, starDir)
    ---@type BackdropState
    local state = {
        starDir = starDir,
        envMap = envMap,
        irMap = envMap:genIRMap(256),
        stars = Starfield(nebulaRNG, Config.gen.nStars(nebulaRNG)),
    }
    CameraManager:setStarDir(state.starDir)
    CameraManager:setStarColor(Vec3f(1, 1, 1))
    Renderer:setEnvironment(state.envMap, state.irMap)
    return state
end

---Creates the skybox entity for a seed and generates it right away: the
---generation renders to textures, and no render pass may be open while it
---does, so it can't wait for the first frame.
---@param seed GameSeed
---@return Entity
function Skybox.Create(seed)
    local state = generate(seed)
    ---@param blendMode BlendMode|nil
    local function render(_, blendMode)
        Backdrop.draw(state, blendMode)
    end
    return SkyboxEntity(seed, render)
end

return Skybox

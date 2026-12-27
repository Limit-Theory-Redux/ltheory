-- The game's skybox: a nebula and a starfield generated from a seed, drawn
-- behind everything (Backdrop). It also sets the direction of the main light
-- (`CameraManager:setStarDir`) and the environment and irradiance maps the
-- materials reflect (`Renderer:setEnvironment`).

local Backdrop = require("Render.Backdrop")
local CoreComponents = require("Modules.Core.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local SkyboxEntity = require("Modules.CelestialObjects.Entities.SkyboxEntity")
local Generator = require("Shared.Generation.Generator")
local Registry = require("Core.ECS.Registry")
local SkyNebula = require("Shared.Generation.SkyNebula")
local SkyShape = require("Shared.Generation.SkyShape")
local SkyStars = require("Shared.Generation.SkyStars")
local Starfield = require("Shared.Generation.Starfield")
local UserSettings = require("Shared.UserSettings")

local Skybox = {}

---The nebula and the stars of the "Classic" sky (`UserSettings.skies`), drawn from the sky's own stream.
---@param maps EmptyComponent
---@param rng RNG
---@param sun Vec3f|nil
---@param res integer texels per side of a face
local function generateClassic(maps, rng, sun, res)
    require("Shared.Generation.Nebula1")
    maps.envMap = Generator.Get('Nebula', rng)(rng, res, sun or Vec3f(0, 0, 0))
    maps.stars  = Starfield(rng, Config.gen.nStars(rng))
end

---What the "Detailed" sky of a seed is made of: its colours, banks of gas, dust and stars, without making it.
---@param seed integer
---@return SkyShape
---@return RNG rng its stream, for what is drawn after the shape
function Skybox.shapeOf(seed)
    local rng = RNG.Create(seed + 0x5C1E5ULL)
    return SkyShape.Create(rng, Config.gen.skyKind, Config.gen.skyColours), rng
end

---The lit gas and dust of the "Detailed" sky and the stars behind it, drawn from its shape (`SkyShape`).
---@param maps EmptyComponent
---@param seed integer
---@param sun Vec3f|nil
---@param res integer texels per side of a face
local function generateDetailed(maps, seed, sun, res)
    local shape, rng = Skybox.shapeOf(seed)
    Log.Info("Sky: %s, %s", shape.kind, shape.colours)
    maps.envMap, maps.through = SkyNebula.Create(shape, res, Config.gen.skyBrightness, sun)
    maps.stars = SkyStars.Create(rng, Config.gen.nSkyStars, shape)
    maps.shape = shape
end

---Generates a seed's nebula, stars and light direction. In a task (`FrameScheduler`) the nebula is
---generated over frames (`GenUtil.GenerateCube`). Without a sun baked in (`noBakedStar`) it has no glow
---round the light direction: a system with a star entity draws its star where it is, and the space fog
---glows round it from wherever it is seen.
---@param seed integer
---@param noBakedStar boolean|nil
---@param res integer|nil texels per side of its map's faces, if not the sky's usual ones
---@return EmptyComponent maps with `envMap`, `stars`, `starDir`, and with a detailed sky `through` and `shape`
local function generate(seed, noBakedStar, res)
    local maps      = CoreComponents.Empty()
    local rng       = RNG.Create(seed + 0xC0104FULL)
    local starAngle = rng:getDir2()
    maps.starDir    = Vec3f(starAngle.x, 0, starAngle.y)
    local sun       = not noBakedStar and maps.starDir or nil
    if UserSettings.skies[GameState.render.sky or 0] == UserSettings.skies.classic then
        generateClassic(maps, rng, sun, res or Config.gen.nebulaRes)
    else
        generateDetailed(maps, seed, sun, res or Config.gen.skyRes)
    end
    return maps
end

---The light a sky throws on the materials.
---@param maps EmptyComponent
local function addIrradiance(maps)
    -- One sample: the engine doesn't convolve the map (`CONVOLVE_IRMAP` in texcube.rs), so every sample of a texel
    -- reads the same place. A convolution needs the count raised again.
    maps.irMap = maps.envMap:genIRMap(1)
end

---@param entity Entity
---@param blendMode BlendMode|nil
local function render(entity, blendMode)
    Backdrop.draw(entity:get(CoreComponents.Empty), blendMode)
end

---Creates the skybox entity for a seed, generated right away, and makes it the scene's environment.
---Run in a task, the frames go on meanwhile, with the environment there was.
---@param seed integer
---@param noBakedStar boolean|nil true: no sun baked into the nebula (the system draws its own star)
---@return Entity
function Skybox.Create(seed, noBakedStar)
    -- Generated before the entity is there to be drawn: generating renders to textures, which no open
    -- render pass allows.
    local maps = generate(seed, noBakedStar)
    addIrradiance(maps)
    local entity = SkyboxEntity(seed, render)
    entity:add(maps)
    CameraManager:setStarDir(maps.starDir)
    Renderer:setEnvironment(maps.envMap, maps.irMap)
    -- The system's own colour grade, from its seed on a stream of its own
    RenderCoreSystem:setSystemGrade(RNG.Create(seed + 0x6EADE5ULL))
    return entity
end

---The sky of another system, as it shows small and far off: its maps alone, in a sixteenth of a sky's memory, with
---its star's glow in it. The scene's own sky stays as it is. Run in a task, the frames go on meanwhile.
---@param seed integer
---@return EmptyComponent maps with `envMap`, `stars`, `starDir`, and with a detailed sky `through` and `shape`
function Skybox.CreateDistant(seed)
    return generate(seed, false, Config.gen.distantSkyRes)
end

---Destroys a skybox and frees its maps at once: they are large, and a collection may take its time to find them. The
---scene's environment stays lit by them until another one is set (`Renderer:setEnvironment`).
---@param entity Entity
function Skybox.Destroy(entity)
    local maps = entity:get(CoreComponents.Empty)
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    if not maps then return end
    for _, name in ipairs({ "envMap", "irMap", "through" }) do
        local map = maps[name]
        maps[name] = nil
        if map then map:free() end
    end
end

return Skybox

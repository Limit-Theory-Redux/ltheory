-- The game's skybox: a nebula and a starfield generated from a seed, drawn
-- behind everything (Backdrop). It also sets the direction of the main light
-- (`CameraManager:setStarDir`) and the environment and irradiance maps the
-- materials reflect (`Renderer:setEnvironment`).

local Backdrop = require("Render.Backdrop")
local CoreComponents = require("Modules.Core.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local Pipelines = require("Render.Pipelines")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local SkyboxEntity = require("Modules.CelestialObjects.Entities.SkyboxEntity")
local Generator = require("Shared.Generation.Generator")
local SkyNebula = require("Shared.Generation.SkyNebula")
local SkyShape = require("Shared.Generation.SkyShape")
local SkyStars = require("Shared.Generation.SkyStars")
local Starfield = require("Shared.Generation.Starfield")
local UserSettings = require("Shared.UserSettings")

local Skybox = {}

-- Texels per side of a face of a small sky (`Skybox.CreateSmall`).
local SMALL_RES = 1024
-- Its stars add their light onto it.
---@type PipelineState
local AddStars = { blend = BlendMode.Additive, depthWrite = false }

---The nebula and the stars of the "Classic" sky (`UserSettings.skies`), drawn from the sky's own stream.
---@param maps EmptyComponent
---@param rng RNG
---@param sun Vec3f|nil
---@param res integer|nil texels per side of a face
local function generateClassic(maps, rng, sun, res)
    require("Shared.Generation.Nebula1")
    maps.envMap = Generator.Get('Nebula', rng)(rng, res or Config.gen.nebulaRes, sun or Vec3f(0, 0, 0))
    maps.stars  = not res and Starfield(rng, Config.gen.nStars(rng)) or nil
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
local function generateDetailed(maps, seed, sun)
    local shape, rng = Skybox.shapeOf(seed)
    Log.Info("Sky: %s, %s", shape.kind, shape.colours)
    maps.envMap, maps.through = SkyNebula.Create(shape, Config.gen.skyRes, Config.gen.skyBrightness, sun)
    maps.stars = SkyStars.Create(rng, Config.gen.nSkyStars, shape)
    maps.shape = shape
end

---@return boolean # whether the player chose the "Classic" sky
local function isClassic()
    return UserSettings.skies[GameState.render.sky or 0] == UserSettings.skies.classic
end

---Generates a seed's nebula, stars and light direction. In a task (`FrameScheduler`) the nebula is
---generated over frames (`GenUtil.GenerateCube`). Without a sun baked in (`noBakedStar`) it has no glow
---round the light direction: a system with a star entity draws its star where it is, and the space fog
---glows round it from wherever it is seen.
---@param seed integer
---@param noBakedStar boolean|nil
---@return EmptyComponent maps with `envMap`, `irMap`, `stars`, `starDir`, and with a detailed sky `through` and `shape`
local function generate(seed, noBakedStar)
    local maps      = CoreComponents.Empty()
    local rng       = RNG.Create(seed + 0xC0104FULL)
    local starAngle = rng:getDir2()
    maps.starDir    = Vec3f(starAngle.x, 0, starAngle.y)
    local sun       = not noBakedStar and maps.starDir or nil
    if isClassic() then
        generateClassic(maps, rng, sun)
    else
        generateDetailed(maps, seed, sun)
    end
    maps.irMap = maps.envMap:genIRMap(256)
    return maps
end

---Draws a sky's stars into its cube map.
---@param sky TexCube linear light
---@param stars Mesh `SkyStars`
---@param through TexCube
local function drawStarsInto(sky, stars, through)
    local shader = Cache.Shader("gen/sky_star", "gen/sky_star")
    local block = shader:blockType("Params")
    for i, face in ipairs(require("Modules.CelestialObjects.PlanetHeight").FACES) do
        local desc = RenderPassDesc.Create("Sky.stars")
        desc:color(0, sky:faceMipView(i - 1, 0), LoadOp.Load, 0, 0, 0, 0)
        local pass = Renderer:beginPass(desc)
        pass:setPipeline(Pipelines.get(shader, AddStars))
        pass:setInputs(through:view(), Samplers.LinearClamp)
        local p, look, up = pass:alloc(block), face.look, face.up
        p.faceLook.x, p.faceLook.y, p.faceLook.z = look.x, look.y, look.z
        p.faceUp.x, p.faceUp.y, p.faceUp.z = up.x, up.y, up.z
        p.faceSize, p.brightness = SMALL_RES, Config.gen.skyStarBrightness
        pass:drawMesh(stars)
        pass:finish()
    end
end

---A seed's sky and its stars in one small cube map, for where it shows in a small part of the view: the same gas and
---the same stars as `Create`'s, coarser. The "Classic" sky comes without its stars. Run in a task, it goes over frames.
---@param seed integer
---@return TexCube # linear light, HDR
function Skybox.CreateSmall(seed)
    local maps = {}
    if isClassic() then
        local rng = RNG.Create(seed + 0xC0104FULL)
        rng:getDir2()
        generateClassic(maps, rng, nil, SMALL_RES)
    else
        local shape, rng = Skybox.shapeOf(seed)
        maps.envMap, maps.through = SkyNebula.Create(shape, SMALL_RES, Config.gen.skyBrightness, nil, true)
        maps.stars = SkyStars.Create(rng, Config.gen.nSkyStars, shape)
    end
    local sky = GenUtil.GenerateCube {
        label = "Sky.linear", shader = Cache.Shader("fullscreen_ndc", "gen/sky_linear"), size = SMALL_RES,
        format = TexFormat.RG11B10F, inputs = { { maps.envMap:view(), Samplers.LinearClamp } }, mips = true,
    }
    if maps.stars then
        drawStarsInto(sky, maps.stars, maps.through)
        sky:genMipmap()
    end
    return sky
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
    local entity = SkyboxEntity(seed, render)
    entity:add(maps)
    CameraManager:setStarDir(maps.starDir)
    Renderer:setEnvironment(maps.envMap, maps.irMap)
    -- The system's own colour grade, from its seed on a stream of its own
    RenderCoreSystem:setSystemGrade(RNG.Create(seed + 0x6EADE5ULL))
    return entity
end

return Skybox

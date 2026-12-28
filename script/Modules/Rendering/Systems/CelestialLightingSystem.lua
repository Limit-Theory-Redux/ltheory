local PhysicsComponents = require("Modules.Physics.Components")
local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local RenderCoreSystem  = require("Modules.Rendering.Systems.RenderCoreSystem")
local Registry          = require("Core.ECS.Registry")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local NebulaCloudSystem   = require("Modules.CelestialObjects.Systems.NebulaCloudSystem")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidPockets     = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local StarHeat            = require("Modules.CelestialObjects.StarHeat")

--- The bodies whose shadows the star's light carries, and that light what is
--- near them with its reflection: planets and moons.
local OCCLUDER_KINDS = { CelestialComponents.Planet, CelestialComponents.Moon }
local MAX_OCCLUDERS = 8
-- The colour of a body without generation options (none to say what it is)
local DEFAULT_ALBEDO = Vec3f(0.35, 0.35, 0.35)

---A body the star's light passes (RenderCoreSystem's directional light):
---camera-relative centre, radius and the colour it reflects.
---@class LightOccluder
---@field x number
---@field y number
---@field z number
---@field radius number
---@field albedo Vec3f
---@field dist number distance from the eye to its surface (for keeping the nearest)

---@param entity Entity a planet or a moon
---@return Vec3f
local function albedoOf(entity)
    local gen = entity:get(CelestialComponents.Gen.Planet) or entity:get(CelestialComponents.Gen.Moon)
    return gen and gen:getAlbedo() or DEFAULT_ALBEDO
end

--- CelestialLightingSystem — finds the star entity and configures
--- directional lighting for the render pipeline.
---@class CelestialLightingSystem
local CelestialLightingSystem = {}

-- The rubble pockets' dust near the eye, handed to the fog each frame (reused).
local pocketBlobs = {}

-- The light of a star without a look (none to say what it is): the Sun's.
local defaultStarColor = Vec3f(1.0, 0.88, 0.82)

---How bright a star's light looks where its flux is `flux` (solar constants: an Earth's 1), 1 at full
---(`Config.render.spaceLight.starDimming`).
---@param flux number
---@return number
function CelestialLightingSystem.dimming(flux)
    local cfg = Config.render.spaceLight.starDimming
    return (Math.Clamp(math.max(flux, 1e-12) ^ cfg.power, cfg.least, 1))
end

--- Update directional lighting from a star entity
---@param starEntity Entity
function CelestialLightingSystem:update(starEntity)
    if not starEntity then return end

    local starTransform = starEntity:get(PhysicsComponents.Transform)
    if not starTransform then return end
    local starPos = starTransform:getPos()

    -- Its light's colour: its black body's, as its disc's (`StarLook`).
    local gen = starEntity:get(CelestialComponents.Gen.Star)
    local color = gen and gen:getColor() or defaultStarColor

    -- Directional light from star position
    local eye = CameraManager:getEye()
    local toStar = starPos:relativeTo(eye)
    local dist = toStar:length()
    if dist < 1 then return end

    -- lightDir = FROM star toward scene (negate the to-star vector)
    local dir = Vec3f(-toStar.x / dist, -toStar.y / dist, -toStar.z / dist)

    -- The materials that light themselves (planets, rings, the fog's glow) read
    -- the camera's star direction: the same star as the deferred light.
    CameraManager:setStarDir(Vec3f(toStar.x / dist, toStar.y / dist, toStar.z / dist))

    -- Its colour for the shaders that light themselves with it (the haze's glow
    -- on rings and atmospheres): the same light as the deferred one.
    -- As an eye adapts to its light: a red dwarf's system orange, not dark (its brightness made
    -- up halfway).
    local luminance = math.max(0.05, 0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z)
    local luminosity = starEntity:get(CelestialComponents.Luminosity)
    local dimming = luminosity and self.dimming(StarHeat.flux(luminosity:getLuminosity(), dist)) or 1
    local light = color * (1.5 * dimming / math.sqrt(luminance))
    Renderer:setStarLight(light)

    -- The local dust clouds round the eye, for the space fog
    local spaceLight = Config.render.spaceLight
    RenderCoreSystem:setDustClouds(NebulaCloudSystem:cloudsNear(eye, starPos, spaceLight.dustClouds.maxReaches))
    -- The asteroid fields' rubble pockets, in a haze of their own dust
    for i = #pocketBlobs, 1, -1 do pocketBlobs[i] = nil end
    AsteroidPockets.hazeBlobs(eye, pocketBlobs, spaceLight.nebulaClouds.maxBlobs, spaceLight.nebulaClouds.maxDistance)
    RenderCoreSystem:setNebulaBlobs(pocketBlobs)
    -- The planets' rings round the eye: the dust the rocks' shafts show in
    local shadows = Config.render.spaceLight.shadows
    RenderCoreSystem:setDustFields(AsteroidFieldSystem:dustFieldsNear(eye, 2, shadows.cascades[#shadows.cascades],
        true))
    -- The dust between the rocks of dense fields
    RenderCoreSystem:setGravelDust(AsteroidFieldSystem:gravelDust(eye, 2, spaceLight.gravelDust.reach))
    -- Every ring's band, for its dust from afar
    RenderCoreSystem:setDustBands(AsteroidFieldSystem:dustBands(eye, Config.render.spaceLight.dustBands.maxBands))

    RenderCoreSystem:setDirectionalLights({
        { dir = dir, color = light, occluders = self:occluders(eye),
          distance = dist, radius = starTransform:getScale() }
    })
end

local function nearestFirst(a, b) return a.dist < b.dist end

--- The planets and moons nearest the camera (at most MAX_OCCLUDERS are used).
---@param eye Position
---@return LightOccluder[]
function CelestialLightingSystem:occluders(eye)
    local list = self.occluderList or {}
    self.occluderList = list
    local n = 0
    for _, kind in ipairs(OCCLUDER_KINDS) do
        for entity in Registry:view(kind) do
            local transform = entity:get(PhysicsComponents.Transform)
            if transform then
                local rel = transform:getPos():relativeTo(eye)
                n = n + 1
                local o = list[n] or {}
                list[n] = o
                o.x, o.y, o.z, o.radius = rel.x, rel.y, rel.z, transform:getScale()
                o.dist = rel:length() - o.radius
                o.albedo = albedoOf(entity)
            end
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    if n > MAX_OCCLUDERS then
        table.sort(list, nearestFirst)
    end
    return list
end

return CelestialLightingSystem

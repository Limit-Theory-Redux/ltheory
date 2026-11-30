local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents    = require("Modules.Core.Components")
local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local RenderCoreSystem  = require("Modules.Rendering.Systems.RenderCoreSystem")
local Registry          = require("Core.ECS.Registry")
local CelestialComponents = require("Modules.CelestialObjects.Components")

--- The bodies whose shadows the star's light carries: planets and moons.
local OCCLUDER_KINDS = { CelestialComponents.Planet, CelestialComponents.Moon }
local MAX_OCCLUDERS = 8

--- CelestialLightingSystem — finds the star entity and configures
--- directional lighting for the render pipeline.
---@class CelestialLightingSystem
local CelestialLightingSystem = {}

--- Star type to light color mapping
local starTypeColors = {
    RedGiant   = Vec3f(1.0, 0.4, 0.15),
    WhiteDwarf = Vec3f(0.8, 0.85, 1.0),
}
local defaultStarColor = Vec3f(1.0, 0.95, 0.8)

--- Update directional lighting from a star entity
---@param starEntity Entity
function CelestialLightingSystem:update(starEntity)
    if not starEntity then return end

    local starTransform = starEntity:get(PhysicsComponents.Transform)
    if not starTransform then return end
    local starPos = starTransform:getPos()

    -- Star light color based on type
    local typeCmp = starEntity:get(CoreComponents.Type)
    local starType = typeCmp and typeCmp:getSubtype() or "MainSequence"
    local color = starTypeColors[starType] or defaultStarColor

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

    RenderCoreSystem:setDirectionalLights({
        { dir = dir, color = color * 1.5, occluders = self:occluders(eye),
          distance = dist, radius = starTransform:getScale() }
    })
end

--- How a body reflects the star's light, roughly (its planetshine colour): for
--- a planet its land colours as the surface shader maps them, half covered by
--- ocean and a third by clouds; for a moon its highland and maria colours.
--- Cached per entity (the gen options don't change).
local shineCache = setmetatable({}, { __mode = "k" })
local DEFAULT_SHINE = { 0.35, 0.35, 0.35 }
local OCEAN = { 0.01, 0.13, 0.20 }

local function shineColor(entity)
    local c = shineCache[entity]
    if c then return c end
    c = DEFAULT_SHINE
    local planet = entity:get(CelestialComponents.Gen.Planet)
    local moon = entity:get(CelestialComponents.Gen.Moon)
    if planet and planet.color1 and planet.color2 then
        c = {}
        for k, axis in ipairs({ 'x', 'y', 'z' }) do
            local land = 2.0 * (planet.color1[axis] + planet.color2[axis]) -- 4 * the mean
            land = 1 - math.exp(-land * land)
            c[k] = 0.65 * (0.5 * land + 0.5 * OCEAN[k]) + 0.35 * 0.8
        end
    elseif moon and moon.highlandColor and moon.mariaColor then
        c = {}
        for k, axis in ipairs({ 'x', 'y', 'z' }) do
            c[k] = 0.5 * (moon.highlandColor[axis] + moon.mariaColor[axis])
        end
    end
    shineCache[entity] = c
    return c
end

--- The planets and moons nearest the camera, as camera-relative spheres, with
--- the colour of the light they reflect.
---@param eye Position
---@return table[] { x, y, z, radius, color = { r, g, b } }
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
                o.color = shineColor(entity)
            end
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    if n > MAX_OCCLUDERS then
        table.sort(list, function(a, b) return a.dist < b.dist end)
    end
    return list
end

return CelestialLightingSystem

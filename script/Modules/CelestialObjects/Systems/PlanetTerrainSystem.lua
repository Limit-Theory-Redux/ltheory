local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local RenderComp          = require("Modules.Rendering.Components").Render
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local PlanetTerrain       = require("Modules.CelestialObjects.PlanetTerrain")
local PlanetWeather       = require("Modules.CelestialObjects.PlanetWeather")
local PlanetClouds        = require("Modules.CelestialObjects.PlanetClouds")
local PlanetLook          = require("Modules.CelestialObjects.PlanetLook")
local RenderCoreSystem    = require("Modules.Rendering.Systems.RenderCoreSystem")
local ExposureManager     = require("Modules.Rendering.Managers.ExposureManager")
local PlanetMaterials     = require("Shared.Rendering.PlanetMaterials")
local MarketplaceSystem   = require("Modules.Economy.Systems.MarketplaceSystem")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local Backdrop            = require("Render.Backdrop")

---The terrain of the planets and moons whose ground is terrain (`PlanetTerrain`): each is drawn as its far
---body (the sphere and its baked map) while it is small on screen, and as terrain geometry once its
---radius covers `ACTIVE_PX` pixels (back below `INACTIVE_PX`) and every face has its first tile. The
---two are one surface (include/planet_height), so the switch shows nothing but the relief the sphere had
---only shaded, at a size where it spans a pixel or two.
---
---Before each frame's passes (PreRender) the active terrains choose their patches and make the tiles
---they lack; in the opaque pass each draws its patches (a render function of an entity of its own), and
---into the star's shadow map its ground's shadow (the entity's shadow function).
---
---A world's weather runs on the economy's clock (`MarketplaceSystem:now`): simulated seconds, kept in a save, so
---it stands still in a paused game and a place's weather goes on from where it was left.
---
---`LTHEORY_TERRAIN=0` keeps every body its far sphere.
---Design: doc/script/planets.md
---@class PlanetTerrainSystem
---@overload fun(self: PlanetTerrainSystem): PlanetTerrainSystem class internal
---@overload fun(): PlanetTerrainSystem class external
local PlanetTerrainSystem = Class("PlanetTerrainSystem", function(self)
    self.subscribed = false
    ---@type { planet: Entity, terrain: PlanetTerrain, drawer: Entity, meshes: table, sansSurface: table,
    ---  weather: PlanetWeather, weatherAt: number|nil, cloudsNear: boolean, active: boolean, showing: boolean }[]
    self.bodies = {}
    -- Those without ground whose clouds drift (a giant's, a cloud deck's).
    ---@type { planet: Entity, material: Material, weatherAt: number|nil }[]
    self.skies = {}
end)

-- The planet's radius on screen (pixels) the terrain takes over at, and gives back below. The far body and the
-- terrain shade their relief alike at any height (include/planet_height's planetReliefShare).
local ACTIVE_PX = 220
local INACTIVE_PX = 180
-- How long the ground's height under the eye takes to follow (seconds).
local GROUND_EASE = 0.2
local ENABLED = os.getenv("LTHEORY_TERRAIN") ~= "0"

-- From how large a share of the screen's height a body's radius is on, its ground counts for the exposure (about half a
-- percent of the view under it).
local EXPOSURE_SHARE = 0.05

---Whether a body `dist` away over (dx, dy, dz), its radius seen under `half` (radians), reaches into the view.
local function inView(dx, dy, dz, dist, half)
    local f = CameraManager:getViewRot():getForward()
    local off = math.acos(Math.Clamp((dx * f.x + dy * f.y + dz * f.z) / math.max(dist, 1e-9), -1, 1))
    -- To the view's corner, and a little over for the camera's turn since
    local tanY = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local corner = math.atan(tanY * math.sqrt(1 + (Window:width() / Window:height()) ^ 2))
    return off < corner + half + 0.1
end

---Moves the clouds of `planet`, a body whose ground is no terrain, by the same winds and clock as the others'.
---@param planet Entity
---@param look PlanetLookValues
---@param material Material its surface material
function PlanetTerrainSystem:drift(planet, look, material)
    if (look.air or 0) <= 0 or (look.clouds or 0) <= 0 then return end
    self:subscribe()
    self.skies[#self.skies + 1] = { planet = planet, material = material }
end

-- What is made ahead already.
local warmed = {}

---Has the pipelines a terrain is drawn with made ahead of the eye coming near it: its ground's, its rocks', and its
---grass's and trees' where it has plants.
---@param terrain PlanetTerrain
local function warm(terrain)
    if not warmed.ground then
        warmed.ground = true
        RenderCoreSystem:warm("opaque", { 'fullscreen_ray', 'material/planet_terrain_shown' }, PlanetTerrain.groundState())
        RenderCoreSystem:setBeforeScene(PlanetTerrain.warmGround)
    end
    local shaders = { terrain.rocks.kind.shaders }
    if (terrain.look.plants or 0) > 0 then
        shaders[2], shaders[3] = { 'terrain_grass', 'material/planet_grass' }, terrain.trees.kind.shaders
    end
    for _, names in ipairs(shaders) do
        if not warmed[names[2]] then
            warmed[names[2]] = true
            RenderCoreSystem:warm("opaque", names, PlanetTerrain.pipelineState(), true)
        end
    end
end

-- The terrains shown this frame, as `PlanetTerrain.see` takes them.
local shown = {}
local function seeShown(core) PlanetTerrain.see(core, shown) end

---Follows the frames, from the first body on.
---@private
function PlanetTerrainSystem:subscribe()
    if self.subscribed then return end
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    self.subscribed = true
end

---Gives `planet` (a body whose ground is terrain) its terrain, drawn with its surface material.
---@param planet Entity
---@param look PlanetLookValues
---@param material Material its surface material
---@param meshes table its render meshes, the surface's first
function PlanetTerrainSystem:attach(planet, look, material, meshes)
    if not ENABLED then return end
    if PlanetClouds.has(look) then PlanetClouds.warm(RenderCoreSystem) end
    self:subscribe()
    local body = {
        planet = planet,
        terrain = PlanetTerrain(look, material),
        weather = PlanetWeather(look),
        meshes = meshes,
        sansSurface = { table.unpack(meshes, 2) },
        weatherAt = nil,
        cloudsNear = false,
        active = false,
        showing = false,
    }
    body.drawClouds = function() PlanetClouds.draw(RenderCoreSystem, body.terrain) end
    local drawer = Registry:createEntity()
    drawer:add(RenderComp(function(_, blendMode)
        if not body.showing then return end
        if blendMode == BlendMode.Alpha then
            local clouds = planet:isValid() and planet:get(CelestialComponents.Simulation.CloudMotion)
            body.weather:draw(body.terrain, clouds and clouds:getTime() or 0)
            return
        end
        if blendMode ~= BlendMode.Disabled then return end
        body.terrain:draw()
        if body.cloudsNear and body.terrain.drawFrame then
            RenderCoreSystem:addOverLit(body.drawClouds)
        end
    end))
    -- Its ground casts the star's shadow (the patches drawn this frame, into each cascade).
    drawer:get(RenderComp):setShadowFn(function(_, pass, cascade, light)
        if body.showing then body.terrain:drawShadow(pass, cascade, light) end
    end)
    body.drawer = drawer
    warm(body.terrain)
    self.bodies[#self.bodies + 1] = body
end

---Gives back a body's terrain and the entity that draws it.
---@param body table
local function letGo(body)
    body.terrain:release()
    if body.drawer:isValid() then Registry:destroyEntity(body.drawer) end
end

---Lets go of every body (the scene they are in ends).
function PlanetTerrainSystem:clear()
    for _, body in ipairs(self.bodies) do letGo(body) end
    self.bodies, self.skies = {}, {}
end

---The terrain of `planet`, if it has one (tests, tools).
---@param planet Entity
---@return PlanetTerrain|nil
function PlanetTerrainSystem:terrainOf(planet)
    for _, body in ipairs(self.bodies) do
        if body.planet == planet then return body.terrain end
    end
end

---The render meshes `planet` was given, its surface's first, whether it draws them now or, close up, all
---but its surface (its render component's meshes then lack the surface).
---@param planet Entity
---@return table|nil
function PlanetTerrainSystem:meshesOf(planet)
    for _, body in ipairs(self.bodies) do
        if body.planet == planet then return body.meshes end
    end
end

---Whether `planet` is drawn as terrain this frame.
---@param planet Entity
---@return boolean
function PlanetTerrainSystem:isShowing(planet)
    for _, body in ipairs(self.bodies) do
        if body.planet == planet then return body.showing end
    end
    return false
end

---@param body table
---@param showing boolean
local function show(body, showing)
    if body.showing == showing then return end
    body.showing = showing
    local rend = body.planet:get(RenderComp)
    if rend then rend:setMeshes(showing and body.sansSurface or body.meshes) end
end

---The ground's altitude under the eye (planet radii), followed smoothly from one patch's heights to the next's.
---@param body table
---@param dt number seconds since the last frame
---@return number
local function eyeGround(body, dt)
    local ground = PlanetWeather.groundUnderEye(body.terrain)
    if ground then
        local last = body.eyeGround or ground
        body.eyeGround = last + (ground - last) * (1 - math.exp(-dt / GROUND_EASE))
    end
    return body.eyeGround or 0
end

-- The sine of the sun's height over the eye's horizon from which a dark view's brightening is held back, and
-- under which it is held back in full (3 degrees under to 10 under: dusk keeps the air's colours).
local DUSK_FROM, DUSK_TO = -0.05, -0.17
-- From SUNSET_FROM over the horizon down to SUNSET_TO the sky's light on what is near fades under the air, and
-- the brightening is already held by SUNSET_SHARE of a night's hold.
local SUNSET_FROM, SUNSET_TO, SUNSET_SHARE = 0.1, -0.02, 0.5

---0 while the sun's height is over `from`, 1 once it is under `to`, smooth between.
---@param from number
---@param to number
---@param sun number
---@return number
local function setting(from, to, sun)
    local t = math.min(math.max((from - sun) / (from - to), 0), 1)
    return t * t * (3 - 2 * t)
end

---The sky of an eye under air. The stars keep their light through the air's veil over the nebula. From sunset
---the nebula's light on what is near is veiled as the nebula is: against the darkening sky it would else read
---as sunlight. The meter is held back, in part from sunset and in full by night: it would lift the dim ground,
---and the sky with it, to a day's level (a night keeps the lift space has, `spaceEvMax`).
---@param look PlanetLookValues
---@param height number the eye's over the sea level, in the body's radii
---@param sun number the sine of the sun's height over the eye's horizon
local function underAir(look, height, sun)
    local veil = PlanetLook.backdropVeil(look, height)
    Backdrop.starGain = 1 / (1 - math.min(veil, 0.9))
    local sunset, night = setting(SUNSET_FROM, SUNSET_TO, sun), setting(DUSK_FROM, DUSK_TO, sun)
    RenderCoreSystem:setAirShare(1 - veil * sunset)
    local held = veil * (SUNSET_SHARE * sunset * (1 - night) + night)
    if held <= 0 then return end
    local cfg = Config.render.postFx.autoExposure
    ExposureManager:holdBrightening((1 - cfg.spaceEvMax / cfg.evMax) * held)
end

---@param data EventData
function PlanetTerrainSystem:onPreRender(data)
    PlanetClouds.screen = nil
    Backdrop.starGain = 1
    RenderCoreSystem:setAirShare(1)
    local bodies = self.bodies
    for i = #shown, 1, -1 do shown[i] = nil end
    local now = MarketplaceSystem:now()
    for i = #self.skies, 1, -1 do
        local body = self.skies[i]
        if not body.planet:isValid() then
            table.remove(self.skies, i)
        elseif body.weatherAt ~= now then
            body.weatherAt = now
            PlanetMaterials.weatherTime(body.material, now)
        end
    end
    local eye = CameraManager:getEye()
    if not eye then return end
    local resY = Window:height()
    local fov = CameraManager:getFov() * math.pi / 180
    local pxPerRadian = resY * 0.5 / math.tan(fov * 0.5)
    for i = #bodies, 1, -1 do
        local body = bodies[i]
        if not body.planet:isValid() then
            letGo(body)
            table.remove(bodies, i)
        else
            if body.weatherAt ~= now and body.weather:any() then
                body.weatherAt = now
                PlanetMaterials.weatherTime(body.terrain.material, now)
            end
            local rbc = body.planet:get(PhysicsComponents.RigidBody)
            local rb = rbc and rbc:getRigidBody()
            if rb then
                local pos = rb:getPos()
                local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
                local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                local r = rb:getScale()
                local half = dist > r and math.asin(r / dist) or math.pi
                local px = dist > r and half * pxPerRadian or math.huge
                local look = body.terrain.look
                if dist < r * (look.atmoScale or 1.1) then
                    local sun = CameraManager:getStarDir()
                    underAir(look, dist / r - 1, -(dx * sun.x + dy * sun.y + dz * sun.z) / dist)
                end
                if px > EXPOSURE_SHARE * resY and inView(dx, dy, dz, dist, half) then
                    ExposureManager:groundInView(px / resY)
                end
                body.active = px > (body.active and INACTIVE_PX or ACTIVE_PX)
                if body.active then
                    local ready = body.terrain:update(rb, resY)
                    local started = TimeStamp.Now()
                    body.terrain:generate()
                    body.terrain.cpu.generate = body.terrain.cpu.generate
                        + started:getDifference(TimeStamp.Now()) * 1000
                    body.terrain:makeGrass()
                    body.terrain:makeRocks()
                    body.terrain:prepareDraw()
                    local radiusM = r / ScaleConfig:toGameUnits(1, "planet")
                    PlanetMaterials.weather(body.terrain.material, radiusM, body.terrain.relief * radiusM,
                        eyeGround(body, data:deltaTime()) * radiusM)
                    body.weather:update(body.terrain, data:deltaTime())
                    body.cloudsNear = PlanetClouds.near(body.terrain, radiusM)
                    show(body, ready)
                else
                    body.eyeGround = nil
                    body.cloudsNear = false
                    show(body, false)
                end
                if not (body.cloudsNear and body.showing) then PlanetMaterials.clouds(body.terrain.material, nil) end
                if body.showing then
                    local motion = body.planet:get(CelestialComponents.Simulation.CloudMotion)
                    shown[#shown + 1] = { terrain = body.terrain, rb = rb, cloudTime = motion and motion:getTime() or 0 }
                end
            end
        end
    end
    if #shown > 0 then RenderCoreSystem:setBeforeScene(seeShown) end
end

return PlanetTerrainSystem()

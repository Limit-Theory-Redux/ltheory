-- Planet gallery: every planet type (`Enums.Gen.PlanetTypes`), its body and look drawn by the shared
-- planet rules (`Config/Gen/Rulesets/Shared/PlanetBodies`) and materialized as the game does
-- (`SolarSystemVisualizer`), lit by one star from the left so its terminator shows. Views:
--   grid   every type side by side (as `Config/UI/PlanetTypes` orders them), at one seed
--   seeds  one type at six seeds (LTHEORY_PLANET_TYPE)
--   close  one type close up, its limb and terminator (LTHEORY_PLANET_TYPE)
--   moons  every moon type (`Enums.Gen.MoonTypes`, `Shared/MoonBodies`) at two seeds
--   stars  every star type (`Enums.Gen.StarTypes`, `Shared/StarBodies`), as `Config/UI/StarTypes`
--          orders them
--   approach  one star type at the game's scale, its radius and luminosity by its body's rules, from
--          `APPROACH`'s distances (LTHEORY_PLANET_TYPE, LTHEORY_STAR_DISTANCE=far|system|close|veryclose),
--          with its lens flare (`LensFlareSystem:drawStar`)
--   occlusion  a G star among the inner planets with a planet's limb crossing it, its flare hidden by
--          the share of its disc the planet covers (LTHEORY_STAR_COVER=<0..4> the step)
-- LTHEORY_PLANET_TOUR=<dir> saves the grid at three seeds, each type's seeds and close-up, the moons
-- at two seeds and each moon type's close-up, the stars and each star type's close-up into <dir>
-- (grid_<seed>.png, <type>_seeds.png, <type>_close.png, moons_<seed>.png, moon_<type>_close.png,
-- stars.png, star_<type>_close.png) and quits. LTHEORY_PLANET_TOUR_TYPES=<type>,<type>... narrows the tour to
-- those planet or moon types, each from several sides: a planet type's seeds, then each type close up
-- from the day side, across the terminator, from the night side and from low over its surface
-- (<type>_seeds.png, <type>_day.png, <type>_terminator.png, <type>_night.png, <type>_low.png).
-- LTHEORY_PLANET_TOUR_VIEWS=stars saves only the star views: each star type (those of
-- LTHEORY_PLANET_TOUR_TYPES, if given) close up at each seed of LTHEORY_STAR_SEEDS=<n>,<n>...
-- (star_<type>_close_<seed>.png) and without what the lens lays over it (.._bare.png: no flare, bloom,
-- vignette or aberration), from every distance (approach_<type>_<distance>.png) and the occlusion's steps
-- (occlusion_<step>.png); LTHEORY_STAR_CLOSE=1 the close-ups alone, LTHEORY_STAR_MOTION=<n> n more pictures
-- of each as it moves, one every `MOTION_FRAMES` frames (star_<type>_close_<seed>_m<n>.png).
-- LTHEORY_PLANET_LABELS=0: no text.
-- LTHEORY_PLANET_TOUR_VIEWS=rings saves a gas giant at its true size with a ring (materialized as the
-- game does: its band, its rocks and their far dust) of each class in LTHEORY_RING_CLASSES (`RingOptics`;
-- default dense,faint) from `RING_VIEWS`' sides (ring_<class>_<side>.png), each also without the ring
-- (ring_<class>_<side>_bare.png), so the ring's light can be told from the planet's.
--
-- Launch: ./bin/ltr Testbeds/PlanetGallery
-- Camera: right mouse turns, the wheel zooms. Keys: numpad 6 4 next / previous type (close-up),
-- numpad 5 the grid, numpad 0 the type's seeds, numpad 8 the moons, numpad 2 the stars.
-- Environment: LTHEORY_PLANET_SEED=<n> (1), LTHEORY_PLANET_VIEW=grid|seeds|close,
-- LTHEORY_PLANET_TYPE=<type> (Rocky), LTHEORY_PLANET_TEMPERATURE=<K> the temperature its rules see,
-- LTHEORY_PLANET_YAW=<radians> the close-up's camera round the planet, LTHEORY_PLANET_SKY=<seed> the sky
-- (its nebula tints the starlight), LTHEORY_PLANET_CLIMATE=0 its planets without climate maps (as
-- before `PlanetClimate`). A planet's climate stands in for its generation's (`climateOf`): its
-- starlight warms a world like Earth to the temperature its rules see, else to about Earth's.

local Application             = require("States.Application")
local Registry                = require("Core.ECS.Registry")
local DrawEx                  = require("UI.DrawEx")
local PhysicsComponents       = require("Modules.Physics.Components")
local CoreComponents          = require("Modules.Core.Components")
local CelestialEntities       = require("Modules.CelestialObjects.Entities")
local CelestialComponents     = require("Modules.CelestialObjects.Components")
local SpatialComponents       = require("Modules.Spatial.Components")
local SolarSystemVisualizer   = require("Modules.CelestialObjects.Managers.SolarSystemVisualizer")
local ExposureManager         = require("Modules.Rendering.Managers.ExposureManager")
local RuleEvaluator           = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext       = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local AsteroidFieldGenerator  = require("Modules.CelestialObjects.Managers.UniverseManager.AsteroidFieldGenerator")
local PlanetLook              = require("Modules.CelestialObjects.PlanetLook")
local Climate                 = require("Modules.CelestialObjects.Climate")
local PlanetClimate           = require("Modules.CelestialObjects.PlanetClimate")
local PlanetTerrainSystem     = require("Modules.CelestialObjects.Systems.PlanetTerrainSystem")
local StarLook                = require("Modules.CelestialObjects.StarLook")
local CelestialLightingSystem = require("Modules.Rendering.Systems.CelestialLightingSystem")
local RenderCoreSystem        = require("Modules.Rendering.Systems.RenderCoreSystem")
local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
local _                       = require("Modules.Cameras.Systems.CameraSystem")
local Skybox                  = require("Shared.Generation.Skybox")
local ScaleConfig             = require("Config.Gen.UniverseScaleConfig")
local PlanetTypes             = require("Config.UI.PlanetTypes")
local StarTypes               = require("Config.UI.StarTypes")
local LensFlareSystem         = require("Modules.Rendering.Systems.LensFlareSystem")
local StarGasVolumes          = require("Modules.Rendering.Systems.StarGasVolumes")

---@class PlanetGalleryTestbed: Application
local PlanetGalleryTestbed = Subclass("PlanetGalleryTestbed", Application)

local SKY_SEED = 20261128 -- a neutral nebula, so the starlight stays white
local CAMERA_NAME = "PlanetGalleryTestbed"
local STAR_RADIUS_M, STAR_DISTANCE_M = 7e8, 1.5e11
-- Every planet's radius (game units): Earth's, for its air, clouds and ground take their sizes in metres from it.
local RADIUS = ScaleConfig:earthRadiiToGameUnits(1)
local SPACING = 2.7 * RADIUS -- between planet centres
local FARTHEST = 200 * RADIUS -- the camera from a planet
local STAR_SIZE, STAR_SPACING = 1.0, 2.7 -- the same for the stars side by side
local GRID_COLUMNS = 5
local GRID_RES, CLOSE_RES = 512, 1024 -- surface map face sizes
local TOUR_FRAMES = 20  -- frames a tour view is shown before it is saved
local GROUND_FRAMES = 8 -- frames its ground lies still before that (a pixel of it is shaded every fourth)
local MOTION_FRAMES = 6 -- frames between two pictures of a star as it moves
local TOUR_CLIMATE_FRAMES = 1200 -- frames it waits at most for its worlds' climate maps
local TOUR_SEEDS = { 1, 2, 3 }
-- The approach's distances to a star: in AU (`au`) or in its radii from its centre (`radii`); a far one
-- with the star off the middle of the frame (`aside`, a share of the distance), so its flare's ghosts
-- show.
local APPROACH = {
    { name = "far", au = 5, aside = 0.2 },           -- across the system
    { name = "system", au = 0.5, aside = 0.2 },      -- among the inner planets
    { name = "close", radii = 12, aside = 0.1 },     -- at the heat's warning
    { name = "veryclose", radii = 1.6, aside = 0 },  -- over its surface
}
-- The occlusion: the planet's angular radius as a multiple of the star's, and the steps' separations of
-- their centres, in the star's angular radii past the planet's (from clear of it to behind it).
local COVER_SIZE, COVER_STEPS = 2.5, { 1.3, 0.5, 0, -0.5, -1.3 }
local HIDDEN = Position(0, -1e9, 0) -- beyond the far plane
-- The ringed giant: its radius (Jupiter radii), and the sides its ring is seen from (yaw and pitch round
-- it, the star's at yaw -0.99 and 17.5 degrees above the ring's plane; distance in its radii): the lit
-- face, the lit face nearly edge-on, the unlit face, the unlit face with the star behind the planet, and
-- from inside the ring (in its plane, in its outer part).
local RING_PLANET_RADIUS = 0.85
local RING_VIEWS = {
    { name = "lit", yaw = -0.4, pitch = 0.4, distance = 15 },
    { name = "edge", yaw = -0.4, pitch = 0.04, distance = 15 },
    { name = "unlit", yaw = -0.4, pitch = -0.4, distance = 15 },
    { name = "backlit", yaw = 2.15, pitch = -0.305, distance = 15 },
    { name = "inside", yaw = -0.4, pitch = 0, distance = 4.2 },
}

local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 12
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 22

---Gives a look its body's size and how high its air so reaches, as its generation would (`UniverseManager`).
---@param radii number the body's radius (Earth radii)
---@param density number kg/m^3
---@param temperature number K
local function sized(look, radii, density, temperature)
    PlanetLook.setAir(look, radii, math.max(0.05, math.min(5, radii * density / 5514)), temperature)
    look.earthRadii = radii
end

---A planet's climate (`CelestialComponents.Climate`) as its generation would give it, from its body's `size` (Earth
---radii) and `density`, and its rules (albedo, day, and its climate rules: tilt, pressure, greenhouse), under the
---starlight
---that warms a world like Earth to `temperature` (K): its climate map shades it (`PlanetClimate`).
---The temperature is the one its rules see (`LTHEORY_PLANET_TEMPERATURE`), else Earth's give or take
---a few kelvin by its seed: the habitable zone its seas and plants need.
local function climateOf(draw, look, size, density, air, temperature)
    local inputs = {
        flux = 1361 * (temperature / 287) ^ 4, albedo = draw("albedo", 0.3), day = draw("day", 24),
        tilt = draw("tilt", 0), pressure = air and draw("pressure", 1) or 0,
        greenhouse = air and draw("greenhouse", 0.84) or 0, ocean = PlanetLook.water(look), year = 8766,
        eccentricity = 0, radius = size * 6.371e6, gravity = 9.81 * size * density / 5514, locked = false,
    }
    return CelestialComponents.Climate(inputs, Climate.solve(inputs))
end

---A planet of `planetType` at `seed` (a moon of that type with `moon`): its look drawn by its type's
---rules (its air by its body's atmosphere chance and size), and a planet's climate, materialized at `pos`. A moon with
---`asLarge` is as large as its rules make it; every other body is drawn as large as the Earth, its ground too.
---@return number radius (game units)
function PlanetGalleryTestbed:place(planetType, seed, pos, res, moon, asLarge)
    local rng = RNG.Create(seed * 7919 + #planetType)
    local body = moon and PlanetLook.moonBody(nil, planetType) or PlanetLook.body(nil, planetType)
    local context = GenerationContext()
    context:set(moon and "moonType" or "planetType", planetType)
    local temperature = self.temperature or (240 + 20 * (seed % 5))
    context:set("temperature", temperature)
    -- A moon's size rule asks for its planet's: a giant's.
    context:set("planetSize", 8)
    local look = PlanetLook.draw(rng, body.look or {}, context, planetType)
    local air = body.atmosphere and RuleEvaluator.evaluate(rng, body.atmosphere, context, planetType .. ".atmosphere")
    -- Its size and climate by its rules, with an RNG of their own: its look stays the same.
    local bodyRng = RNG.Create(seed * 7919 + #planetType + 3)
    local function draw(key, default)
        local v = body[key] and RuleEvaluator.evaluate(bodyRng, body[key], context, planetType .. "." .. key)
        if v == nil then return default end
        return v
    end
    local size, density = draw("size", moon and 0.27 or 1), draw("density", 5500)
    sized(look, size, density, temperature)
    if not air then PlanetLook.withoutAir(look) end
    local radius = RADIUS
    if not moon then
        look.earthRadii = 1
    elseif asLarge then
        radius = RADIUS * look.earthRadii
    end

    local entity = moon and CelestialEntities.Moon(seed) or CelestialEntities.Planet(seed)
    entity:add(CoreComponents.Type(planetType))
    entity:add(moon and CelestialComponents.Gen.Moon(look) or CelestialComponents.Gen.Planet(look))
    if not moon and look.style ~= PlanetLook.Styles.Bands and os.getenv("LTHEORY_PLANET_CLIMATE") ~= "0" then
        local warmth = self.temperature or (280 + 4 * (seed % 5))
        entity:add(climateOf(draw, look, size, density, air, warmth))
    end
    local t = entity:get(PhysicsComponents.Transform)
    t:setPos(pos)
    t:setScale(radius)
    local saved = Config.game.planetTexRes
    Config.game.planetTexRes = res
    SolarSystemVisualizer:materializeEntity(entity, self.world)
    Config.game.planetTexRes = saved
    self.shown[#self.shown + 1] = entity
    return radius
end

---A star of `starType` at `seed`: its temperature and look drawn by its type's rules, materialized at
---`pos`, its radius the gallery's.
function PlanetGalleryTestbed:placeStar(starType, seed, pos, physical)
    local rng = RNG.Create(seed * 7919 + #starType)
    local body = StarLook.body(nil, starType)
    local context = GenerationContext()
    context:set("starType", starType)
    local kelvin = RuleEvaluator.evaluate(rng, body.temperature, context, starType .. ".temperature") or 5772
    local look = StarLook.draw(rng, body.look or {}, context, kelvin, starType)

    local entity = CelestialEntities.Star(seed)
    entity:add(CoreComponents.Type(starType))
    entity:add(CelestialComponents.Temperature(kelvin))
    entity:add(CelestialComponents.Gen.Star(look))
    -- A star with a halo larger than a corona's (a pulsar's beams, a black hole's disc) shown smaller,
    -- its halo as large as a corona round the others.
    local scale = STAR_SIZE * math.min(1, 4 / look.halo)
    if physical then
        -- Its radius and luminosity by its body's rules (an RNG of their own: its look stays the same).
        local bodyRng = RNG.Create(seed * 104729 + #starType)
        local radius = RuleEvaluator.evaluate(bodyRng, body.radius, context, starType .. ".radius") or 1
        local luminosity = body.luminosity
            and RuleEvaluator.evaluate(bodyRng, body.luminosity, context, starType .. ".luminosity")
            or StarLook.luminosity(radius, kelvin)
        entity:add(CelestialComponents.Luminosity(luminosity))
        scale = ScaleConfig:solarRadiiToGameUnits(radius)
    end
    local t = entity:get(PhysicsComponents.Transform)
    t:setPos(pos)
    t:setScale(scale)
    SolarSystemVisualizer:materializeEntity(entity, self.world)
    self.shown[#self.shown + 1] = entity
    return kelvin, scale, look.halo
end

function PlanetGalleryTestbed:showStars(seed)
    self:clearScene()
    self.view, self.seed = "stars", seed
    local order = StarTypes.order
    local columns = 6
    self.starLabels = {}
    for i, shown in ipairs(order) do
        local c, r = (i - 1) % columns, math.floor((i - 1) / columns)
        local rows = math.ceil(#order / columns)
        local pos = Position((c - (columns - 1) / 2) * STAR_SPACING, ((rows - 1) / 2 - r) * STAR_SPACING, 0)
        local kelvin = self:placeStar(shown.type, seed, pos)
        self.starLabels[#self.starLabels + 1] = string.format("%s %d K", StarTypes.label(shown.type, kelvin), kelvin)
    end
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = STAR_SPACING * columns * 0.95, minDistance = STAR_SIZE * 1.05,
        maxDistance = 200, zoomRatio = 0.15 })
end

---A star close up; `inside`: from within its halo (a Wolf-Rayet star's nebula round the eye).
function PlanetGalleryTestbed:showStar(starType, inside, seed)
    self:clearScene()
    seed = seed or self.firstSeed
    self.view, self.planetType, self.moon, self.starView = "close", starType, false, true
    local kelvin, scale, halo = self:placeStar(starType, seed, Position(0, 0, 0))
    self.flareStars = { self.shown[#self.shown] }
    self.starLabels = { string.format("%s %d K", StarTypes.label(starType, kelvin), kelvin) }
    self.camera:setAngles(0.3, 0.15)
    -- Close to its surface, or, for a star with a halo (its beams, wind, disc), far enough to see it.
    local distance = halo > 4 and scale * halo * (inside and 0.3 or 1.5) or STAR_SIZE * 2.6
    self.camera:setDistances({ distance = distance, minDistance = STAR_SIZE * 0.05, maxDistance = 200,
        zoomRatio = 0.15 })
end

---A star at the game's scale from `APPROACH[index]`'s distance, with its flare.
---@param starType string
---@param index integer
function PlanetGalleryTestbed:showApproach(starType, index)
    self:clearScene()
    local step = APPROACH[index]
    self.view, self.planetType, self.moon, self.starView = "approach", starType, false, true
    local kelvin, scale = self:placeStar(starType, self.firstSeed, Position(0, 0, 0), true)
    local star = self.shown[#self.shown]
    self.flareStars, self.lightStar = { star }, star
    local distance = step.au and ScaleConfig:auToGameUnits(step.au) or scale * step.radii
    self.starLabels = { string.format("%s %d K, %s (%s)", StarTypes.label(starType, kelvin), kelvin, step.name,
        ScaleConfig:formatDistance(distance)) }
    self:aimAt(distance, step.aside)
end

---The orbit camera `distance` from the origin (the star), looking at a point `aside` x `distance` to its
---side; the gallery's own light hidden.
function PlanetGalleryTestbed:aimAt(distance, aside)
    self.star:get(PhysicsComponents.Transform):setPos(HIDDEN)
    self.focus:get(PhysicsComponents.Transform):setPos(Position(distance * aside, 0, 0))
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = distance, minDistance = distance * 0.5, maxDistance = distance * 2,
        zoomRatio = 0.15 })
end

---A G star among the inner planets, a planet's limb crossing it at `COVER_STEPS[step]`.
---@param step integer
function PlanetGalleryTestbed:showOcclusion(step)
    self:clearScene()
    self.view, self.starView = "occlusion", true
    local starType = Enums.Gen.StarTypes.G
    local kelvin, scale = self:placeStar(starType, self.firstSeed, Position(0, 0, 0), true)
    local star = self.shown[#self.shown]
    self.flareStars, self.lightStar = { star }, star
    local distance = ScaleConfig:auToGameUnits(APPROACH[2].au)
    self:place(Enums.Gen.PlanetTypes.Barren, self.firstSeed, Position(0, 0, 0), GRID_RES)
    self.cover = { planet = self.shown[#self.shown], star = star, starAngle = math.asin(scale / distance),
        offset = COVER_STEPS[step] }
    self.occluders = { { entity = self.cover.planet } }
    self.starLabels = { string.format("%s %d K behind a planet's limb, step %d", StarTypes.label(starType, kelvin),
        kelvin, step) }
    self:aimAt(distance, 0)
end

---Puts the occlusion's planet between the camera and the star, its limb where the step has it.
function PlanetGalleryTestbed:placeCover()
    local cover = self.cover
    local camEntity = CameraManager:getActiveCameraEntity()
    local cam = camEntity and camEntity:get(PhysicsComponents.Transform):getPos()
    if not cam then return end
    local s = cover.star:get(PhysicsComponents.Transform):getPos()
    local dx, dy, dz = s.x - cam.x, s.y - cam.y, s.z - cam.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    -- The planet a tenth of the way to the star, its angular radius COVER_SIZE x the star's, its centre
    -- `offset` star radii past its own radius off the line, upward.
    local p = d * 0.1
    local b = cover.starAngle * COVER_SIZE
    local t = b + cover.offset * cover.starAngle
    local lift = math.tan(t) * p
    local at, radius = Position(cam.x + dx / d * p, cam.y + dy / d * p + lift, cam.z + dz / d * p), math.tan(b) * p
    -- Its body too: what is drawn follows it.
    local transform = cover.planet:get(PhysicsComponents.Transform)
    transform:setScale(radius)
    transform:setPos(at)
    local rbCmp = cover.planet:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then
        rb:setScale(radius)
        rb:setPos(at)
    end
    cover.share = 1 - LensFlareSystem.covered(math.max(cover.starAngle, 0.0015), b, math.abs(t))
end

function PlanetGalleryTestbed:clearScene()
    self.starView = false
    self.flareStars, self.lightStar, self.cover, self.occluders = nil, nil, nil, nil
    if self.starHome then self.star:get(PhysicsComponents.Transform):setPos(self.starHome) end
    if self.focus then self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0)) end
    for _, e in ipairs(self.shown or {}) do
        if e:isValid() then
            local rbCmp = e:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then self.world:removeRigidBody(rbCmp:getRigidBody()) end
            Registry:destroyEntity(e, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    self.shown = {}
end

function PlanetGalleryTestbed:showGrid(seed)
    self:clearScene()
    self.view, self.seed = "grid", seed
    local order = PlanetTypes.order
    local rows = math.ceil(#order / GRID_COLUMNS)
    for i, shown in ipairs(order) do
        local c, r = (i - 1) % GRID_COLUMNS, math.floor((i - 1) / GRID_COLUMNS)
        local pos = Position((c - (GRID_COLUMNS - 1) / 2) * SPACING, ((rows - 1) / 2 - r) * SPACING, 0)
        self:place(shown.type, seed, pos, GRID_RES)
    end
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = SPACING * GRID_COLUMNS * 0.95, minDistance = RADIUS * 1.05,
        maxDistance = FARTHEST, zoomRatio = 0.15 })
end

function PlanetGalleryTestbed:showMoons(seed)
    self:clearScene()
    self.view, self.seed = "moons", seed
    local moons = PlanetTypes.moons
    for i, shown in ipairs(moons) do
        for r = 0, 1 do
            local pos = Position((i - 1 - (#moons - 1) / 2) * SPACING, (0.5 - r) * SPACING, 0)
            self:place(shown.type, seed + r, pos, GRID_RES, true)
        end
    end
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = SPACING * #moons * 0.95, minDistance = RADIUS * 1.05, maxDistance = FARTHEST,
        zoomRatio = 0.15 })
end

function PlanetGalleryTestbed:showSeeds(planetType)
    self:clearScene()
    self.view, self.planetType = "seeds", planetType
    for i = 1, 6 do
        local c, r = (i - 1) % 3, math.floor((i - 1) / 3)
        self:place(planetType, self.firstSeed + i - 1, Position((c - 1) * SPACING, (0.5 - r) * SPACING, 0), GRID_RES)
    end
    self.camera:setAngles(0, 0)
    self.camera:setDistances({ distance = SPACING * 2.9, minDistance = RADIUS * 1.05, maxDistance = FARTHEST,
        zoomRatio = 0.15 })
end

---One type close up; `yaw`, `pitch` and `distance` (planet radii) place the camera round it (default: a
---little to the night side and above, the terminator and the limb across the frame).
function PlanetGalleryTestbed:showClose(planetType, moon, yaw, pitch, distance)
    self:clearScene()
    self.view, self.planetType, self.moon = "close", planetType, moon
    local radius = self:place(planetType, self.firstSeed, Position(0, 0, 0), CLOSE_RES, moon, true)
    self.camera:setAngles(yaw or tonumber(os.getenv("LTHEORY_PLANET_YAW")) or 0.45, pitch or 0.2)
    self.camera:setDistances({ distance = radius * (distance or 2.1), minDistance = radius * 1.02,
        maxDistance = FARTHEST, zoomRatio = 0.15 })
end

---A gas giant at its true size (`RING_PLANET_RADIUS`) with a ring, materialized as the game does (its
---band, its rocks and their dust: `SolarSystemVisualizer`) of `class` (`RingOptics`), seen from `side` (a
---`RING_VIEWS` entry); `bare` hides the ring.
function PlanetGalleryTestbed:showRinged(class, side, bare)
    self:clearScene()
    self.view, self.planetType, self.moon = "ring", Enums.Gen.PlanetTypes.GasGiant, false
    self.ringClass = class
    local planetType, seed = Enums.Gen.PlanetTypes.GasGiant, self.firstSeed
    local rng = RNG.Create(seed * 7919 + #planetType)
    local body = PlanetLook.body(nil, planetType)
    local context = GenerationContext()
    context:set("planetType", planetType)
    context:set("temperature", 120)
    local look = PlanetLook.draw(rng, body.look or {}, context, planetType)
    local radius = ScaleConfig:jupiterRadiiToGameUnits(RING_PLANET_RADIUS)
    -- A Jupiter is 11.2 Earths across.
    sized(look, 11.2 * RING_PLANET_RADIUS, 1000, 120)
    local planet = CelestialEntities.Planet(seed)
    planet:add(CoreComponents.Type(planetType))
    planet:add(CelestialComponents.Gen.Planet(look))
    local t = planet:get(PhysicsComponents.Transform)
    t:setPos(Position(0, 0, 0))
    t:setScale(radius)

    -- Without the ring when `bare` (and so without its rocks, their dust and its shadow on the planet)
    if not bare then
        local ring = CelestialEntities.AsteroidRing(seed + 1)
        ring:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
        ring:add(CoreComponents.Type(Enums.Gen.AsteroidRingTypes.Icy))
        ring:add(CelestialComponents.Density(0.1))
        ring:add(SpatialComponents.Inclination(0))
        local _, depth, albedo, thickness = AsteroidFieldGenerator.ringOptics(RNG.Create(seed + 1), nil, context,
            Enums.Gen.AsteroidRingTypes.Icy, class)
        ring:add(CelestialComponents.RingOptics(class, depth, albedo))
        ring:add(CelestialComponents.Thickness(thickness))
        Registry:attachEntity(planet, ring)
    end

    local saved = Config.game.planetTexRes
    Config.game.planetTexRes = CLOSE_RES
    SolarSystemVisualizer:materializeEntity(planet, self.world)
    Config.game.planetTexRes = saved
    self.shown[#self.shown + 1] = planet
    self.camera:setAngles(side.yaw, side.pitch)
    self.camera:setDistances({ distance = radius * side.distance, minDistance = radius * 1.02,
        maxDistance = radius * 100, zoomRatio = 0.15 })
end

-- The sides a narrowed tour shows each type from: yaw and pitch round it, distance in radii.
local TOUR_SIDES = {
    { name = "day", yaw = -0.5, pitch = 0.2, distance = 2.1 },
    { name = "terminator", yaw = 0.45, pitch = 0.2, distance = 2.1 },
    { name = "night", yaw = 2.2, pitch = 0.2, distance = 2.1 },
    { name = "low", yaw = 0.2, pitch = 0.05, distance = 1.12 },
}

---Whether `name` is a moon type (`Enums.Gen.MoonTypes`) and no planet type.
local function isMoonType(name)
    return Enums.Gen.MoonTypes[name] ~= nil and Enums.Gen.PlanetTypes[name] == nil
end

function PlanetGalleryTestbed:onInit()
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    GameState.gen.nebulaBrightnessScale = 1.0
    self.skybox = Skybox.Create(tonumber(os.getenv("LTHEORY_PLANET_SKY")) or SKY_SEED)

    -- The star: to the left of the camera (which looks along -z), a little above and in front.
    local star = CelestialEntities.Star(SKY_SEED)
    local transform = star:get(PhysicsComponents.Transform)
    transform:setScale(ScaleConfig:toGameUnits(STAR_RADIUS_M, "star"))
    local d = ScaleConfig:toGameUnits(STAR_DISTANCE_M, "starSystem")
    transform:setPos(Position(-d * 0.8, d * 0.3, d * 0.52))
    SolarSystemVisualizer:materializeEntity(star, self.world)
    self.star, self.starHome = star, transform:getPos()

    self.firstSeed = tonumber(os.getenv("LTHEORY_PLANET_SEED")) or 1
    self.temperature = tonumber(os.getenv("LTHEORY_PLANET_TEMPERATURE"))

    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera, {
        initialPitch = 0, initialYaw = 0, distance = 10, minDistance = 0.05, maxDistance = 200, zoomRatio = 0.15,
        mouseSensitivity = 0.01,
    })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    self.camera:enable()
    self.focus = Registry:createEntity()
    Registry:add(self.focus, PhysicsComponents.Transform())
    self.focus:get(PhysicsComponents.Transform):setPos(Position(0, 0, 0))
    self.camera:setTarget(self.focus)

    self.tourDir = os.getenv("LTHEORY_PLANET_TOUR")
    if self.tourDir then
        Directory.Create(self.tourDir)
        self.tour = {}
        local only = os.getenv("LTHEORY_PLANET_TOUR_TYPES")
        RenderCoreSystem.spaceHazeOverride = tonumber(os.getenv("LTHEORY_PLANET_HAZE") or "")
        if os.getenv("LTHEORY_PLANET_TOUR_VIEWS") == "rings" then
            for class in (os.getenv("LTHEORY_RING_CLASSES") or "dense,faint"):gmatch("[^,]+") do
                for _, side in ipairs(RING_VIEWS) do
                    self.tour[#self.tour + 1] = { view = "ring", class = class, side = side }
                    self.tour[#self.tour + 1] = { view = "ring", class = class, side = side, bare = true }
                end
            end
            self.tourStep = 0
            self:nextTourStep()
            return
        elseif os.getenv("LTHEORY_PLANET_TOUR_VIEWS") == "stars" then
            local types = {}
            for name in (only or ""):gmatch("[^,%s]+") do types[#types + 1] = name end
            if #types == 0 then
                for _, shown in ipairs(StarTypes.order) do types[#types + 1] = shown.type end
            end
            local seeds = {}
            for seed in (os.getenv("LTHEORY_STAR_SEEDS") or tostring(self.firstSeed)):gmatch("%d+") do
                seeds[#seeds + 1] = tonumber(seed)
            end
            local closeOnly = os.getenv("LTHEORY_STAR_CLOSE") == "1"
            for _, starType in ipairs(types) do
                for _, seed in ipairs(seeds) do
                    self.tour[#self.tour + 1] = { view = "star", type = starType, seed = seed }
                    self.tour[#self.tour + 1] = { view = "star", type = starType, seed = seed, bare = true }
                end
                for i = 1, closeOnly and 0 or #APPROACH do self.tour[#self.tour + 1] = { view = "approach", type = starType, at = i } end
            end
            for i = 1, closeOnly and 0 or #COVER_STEPS do self.tour[#self.tour + 1] = { view = "occlusion", at = i } end
            self.tourStep = 0
            self:nextTourStep()
            return
        elseif only then
            for name in only:gmatch("[^,%s]+") do
                local moon = isMoonType(name)
                if not moon then self.tour[#self.tour + 1] = { view = "seeds", type = name } end
                for _, side in ipairs(TOUR_SIDES) do
                    self.tour[#self.tour + 1] = { view = "close", type = name, moon = moon, side = side }
                end
            end
            self.tourStep = 0
            self:nextTourStep()
            return
        end
        for _, seed in ipairs(TOUR_SEEDS) do self.tour[#self.tour + 1] = { view = "grid", seed = seed } end
        for _, shown in ipairs(PlanetTypes.order) do
            self.tour[#self.tour + 1] = { view = "seeds", type = shown.type }
            self.tour[#self.tour + 1] = { view = "close", type = shown.type }
        end
        for _, seed in ipairs({ 1, 3 }) do self.tour[#self.tour + 1] = { view = "moons", seed = seed } end
        for _, shown in ipairs(PlanetTypes.moons) do
            self.tour[#self.tour + 1] = { view = "close", type = shown.type, moon = true }
        end
        self.tour[#self.tour + 1] = { view = "stars", seed = 1 }
        for _, shown in ipairs(StarTypes.order) do
            self.tour[#self.tour + 1] = { view = "star", type = shown.type }
        end
        self.tour[#self.tour + 1] = { view = "star", type = Enums.Gen.StarTypes.WolfRayet, inside = true }
        self.tourStep = 0
        self:nextTourStep()
        return
    end

    local view = os.getenv("LTHEORY_PLANET_VIEW") or "grid"
    local planetType = os.getenv("LTHEORY_PLANET_TYPE") or Enums.Gen.PlanetTypes.Rocky
    if view == "seeds" then self:showSeeds(planetType)
    elseif view == "close" then self:showClose(planetType)
    elseif view == "moons" then self:showMoons(self.firstSeed)
    elseif view == "stars" then self:showStars(self.firstSeed)
    elseif view == "approach" then
        local at = 1
        for i, step in ipairs(APPROACH) do if step.name == os.getenv("LTHEORY_STAR_DISTANCE") then at = i end end
        self:showApproach(os.getenv("LTHEORY_PLANET_TYPE") or Enums.Gen.StarTypes.G, at)
    elseif view == "occlusion" then self:showOcclusion((tonumber(os.getenv("LTHEORY_STAR_COVER")) or 2) + 1)
    else self:showGrid(self.firstSeed) end
end

function PlanetGalleryTestbed:nextTourStep()
    self.tourStep = self.tourStep + 1
    local step = self.tour[self.tourStep]
    if not step then
        Log.Info("PlanetGallery: tour saved %d views to %s", #self.tour, self.tourDir)
        self:quit()
        return
    end
    self.tourFrame = 0
    self:setBare(step.bare and step.view == "star")
    if step.view == "grid" then self:showGrid(step.seed)
    elseif step.view == "moons" then self:showMoons(step.seed)
    elseif step.view == "stars" then self:showStars(step.seed)
    elseif step.view == "star" then self:showStar(step.type, step.inside, step.seed)
    elseif step.view == "approach" then self:showApproach(step.type, step.at)
    elseif step.view == "occlusion" then self:showOcclusion(step.at)
    elseif step.view == "seeds" then self:showSeeds(step.type)
    elseif step.view == "ring" then self:showRinged(step.class, step.side, step.bare)
    elseif step.side then
        self:showClose(step.type, step.moon, step.side.yaw, step.side.pitch, step.side.distance)
    else self:showClose(step.type, step.moon) end
end

---Takes what the lens and the grade lay over the picture off it (`bare`: the flare, bloom, vignette, aberration)
---or puts it back; the tone curve stays.
---@param bare boolean|nil
function PlanetGalleryTestbed:setBare(bare)
    self.bare = bare
    local post = RenderCoreSystem.postSettings
    self.postAsSet = self.postAsSet or {}
    for _, name in ipairs({ "bloom", "streak", "vignette", "aberration" }) do
        local settings = post[name]
        if settings then
            if self.postAsSet[name] == nil then self.postAsSet[name] = settings.enable end
            settings.enable = not bare and self.postAsSet[name]
        end
    end
end

---The type `offset` places on from the one shown, in the gallery's order.
local function nextType(planetType, offset)
    local order = PlanetTypes.order
    for i, shown in ipairs(order) do
        if shown.type == planetType then return order[(i - 1 + offset) % #order + 1].type end
    end
    return order[1].type
end

---@param data EventData
function PlanetGalleryTestbed:onInput(data)
    self:handleAppInput()
    if self.tour then return end
    local current = self.planetType or Enums.Gen.PlanetTypes.Rocky
    if Input:isPressed(Button.KeyboardNumpad6) then
        self:showClose(nextType(current, 1))
    elseif Input:isPressed(Button.KeyboardNumpad4) then
        self:showClose(nextType(current, -1))
    elseif Input:isPressed(Button.KeyboardNumpad5) then
        self:showGrid(self.firstSeed)
    elseif Input:isPressed(Button.KeyboardNumpad0) then
        self:showSeeds(current)
    elseif Input:isPressed(Button.KeyboardNumpad8) then
        self:showMoons(self.firstSeed)
    elseif Input:isPressed(Button.KeyboardNumpad2) then
        self:showStars(self.firstSeed)
    end
end

---@param data EventData
function PlanetGalleryTestbed:onRender(data)
    if self.cover then self:placeCover() end
    CelestialLightingSystem:update(self.lightStar or self.star)
    RenderCoreSystem:render(data)
    local lines
    if self.view == "grid" then
        local names = {}
        for i, shown in ipairs(PlanetTypes.order) do
            local row = math.floor((i - 1) / GRID_COLUMNS) + 1
            names[row] = (names[row] and names[row] .. ", " or "") .. shown.name
        end
        lines = { string.format("Planet gallery, seed %d", self.seed) }
        for _, n in ipairs(names) do lines[#lines + 1] = n end
    elseif self.view == "moons" then
        local names = {}
        for _, shown in ipairs(PlanetTypes.moons) do names[#names + 1] = shown.name end
        lines = { string.format("Moons, seeds %d and %d", self.seed, self.seed + 1), table.concat(names, ", ") }
    elseif self.view == "stars" then
        lines = { "Stars" }
        for i = 1, #self.starLabels, 6 do
            lines[#lines + 1] = table.concat(self.starLabels, ", ", i, math.min(i + 5, #self.starLabels))
        end
    elseif self.starView then
        lines = { "Planet gallery: " .. self.starLabels[1] }
        if self.cover and self.cover.share then
            lines[#lines + 1] = string.format("%.0f%% of its disc visible", 100 * self.cover.share)
        end
        lines[#lines + 1] = string.format("exposure x%.2f", RenderCoreSystem.starExposure or 1)
    elseif self.view == "ring" then
        lines = { string.format("Planet gallery: a gas giant with a %s ring, seed %d", self.ringClass, self.firstSeed) }
    elseif self.moon then
        local name = PlanetTypes.moonOf(self.planetType).name
        lines = { string.format("Planet gallery: %s, seed %d", name, self.firstSeed) }
    else
        lines = { string.format("Planet gallery: %s, %s", PlanetTypes.of(self.planetType).name,
            self.view == "seeds" and string.format("seeds %d-%d", self.firstSeed, self.firstSeed + 5)
            or string.format("seed %d", self.firstSeed)) }
    end
    self:immediateUI(function()
        if os.getenv("LTHEORY_PLANET_FLARE") ~= "0" then
            for _, star in ipairs(self.flareStars or {}) do
                LensFlareSystem:drawStar(star, self.occluders, self.bare)
            end
        end
        for i, line in ipairs(os.getenv("LTHEORY_PLANET_LABELS") ~= "0" and lines or {}) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, 40, 20,
                0.9, 0.9, 0.9, 0.9, 0.0, 0.5)
        end
    end)
end

---Whether a planet drawn as terrain still waits for tiles of its ground.
---@return boolean
local function groundComing()
    for _, body in ipairs(PlanetTerrainSystem.bodies or {}) do
        local stats = body.showing and body.terrain.stats
        if stats and ((stats.wanted or 0) > 0 or (stats.made or 0) > 0) then return true end
    end
    return false
end

---@param data EventData
function PlanetGalleryTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not self.tour then return end
    self.tourFrame = self.tourFrame + 1
    if self.motion then
        if self.tourFrame % MOTION_FRAMES > 0 then return end
        self.motion.at = self.motion.at + 1
        self:captureSave(string.format("%s/%s_m%03d.png", self.tourDir, self.motion.name, self.motion.at))
        if self.motion.at >= self.motion.count then
            self.motion = nil
            self:nextTourStep()
        end
        return
    end
    -- Saved once its worlds' climate maps (`PlanetClimate`) and the ground they are seen close enough for have come, or
    -- after a while without them.
    if self.tourFrame == 1 or groundComing() then self.groundFrame = self.tourFrame end
    local waiting = (PlanetClimate.busy() or StarGasVolumes:busy()
            or self.tourFrame - self.groundFrame < GROUND_FRAMES)
        and self.tourFrame < TOUR_CLIMATE_FRAMES
    -- Each view is a still, not a flight: its exposure is the one the eye settles on for it
    if self.tourFrame < TOUR_FRAMES or waiting then ExposureManager:reset() end
    if self.tourFrame >= TOUR_FRAMES and not waiting then
        local step = self.tour[self.tourStep]
        local name = step.view == "grid" and string.format("grid_%d", step.seed)
            or step.view == "moons" and string.format("moons_%d", step.seed)
            or step.view == "stars" and "stars"
            or step.view == "star" and string.format("star_%s_%s%s%s", step.type, step.inside and "inside" or "close",
                step.seed and "_" .. step.seed or "", step.bare and "_bare" or "")
            or step.view == "ring"
                and string.format("ring_%s_%s%s", step.class, step.side.name, step.bare and "_bare" or "")
            or step.side and string.format("%s_%s", step.type, step.side.name)
            or step.view == "approach" and string.format("approach_%s_%s", step.type, APPROACH[step.at].name)
            or step.view == "occlusion" and string.format("occlusion_%d", step.at)
            or string.format("%s%s_%s", step.moon and "moon_" or "", step.type, step.view)
        Log.Info("PlanetGallery: %s, exposure x%.2f", name, RenderCoreSystem.starExposure or 1)
        self:captureSave(string.format("%s/%s.png", self.tourDir, name))
        local count = step.view == "star" and not step.bare and tonumber(os.getenv("LTHEORY_STAR_MOTION")) or 0
        if count > 0 then
            self.motion = { name = name, count = count, at = 0 }
            self.tourFrame = 0
        else
            self:nextTourStep()
        end
    end
end

return PlanetGalleryTestbed

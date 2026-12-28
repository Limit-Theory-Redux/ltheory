-- Cinematic scenes testbed: one star system with fixed cameras on views the game should look its best in, to
-- judge and tune the sky, the haze, the lights and the post-processing together (shaders reload while it runs).
-- The HUD is hidden and nothing moves by itself: the ships are held where a view put them, engines burning.
--
--   ringworld  the ringed planet beside the star, its rings across the picture
--   backlit    a wing flying toward the star through the ring's rubble
--   lit        large ships among rocks lit by the star, before the sky away from it
--   battle     warships side by side over the planet's night side, a blast between them
--   limb       rocks and ships before the planet's lit edge, the star beside it
--   open       a lone ship in empty space
--   day        the planet's sunlit side
--   dense      inside a dense field of rocks and its dust, toward the star; `denseaway` away from it
--   mining     a miner's laser on a rock in the thick of the field
--   station    a station, lit; `stationback` before the star
--   gate       a gate, lit; `gateback` before the star
--   dust, dustaway, cloud, storm: inside the ring's dust, a dust cloud and an ion storm
--
--   LTHEORY_CINEMATIC_VIEW=<name>  the first view (default ringworld); Left and Right step through them
--   LTHEORY_CINEMATIC_SKY=<seed>   the sky's seed (default the system's own); Up and Down try the next ones
--   LTHEORY_CINEMATIC_SHOTS=<dir>  save every view under every sky of LTHEORY_CINEMATIC_SKIES=<seed,seed,..>
--                                  (default: the one sky) into this directory as <sky>-<view>.png, then quit
--
--   ./bin/ltr Testbeds/CinematicScenes

local Registry              = require("Core.ECS.Registry")
local Physics               = require("Modules.Physics.Components")
local Celestial             = require("Modules.CelestialObjects.Components")
local Constructs            = require("Modules.Constructs.Components")
local AsteroidFieldSystem   = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidPockets       = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local ExplosionEffectEntity = require("Modules.Constructs.Entities.ExplosionEffectEntity")
local ExplosionEffect       = require("Modules.Constructs.Components.ExplosionEffectComponent")
local CameraEntity          = require("Modules.Cameras.Entities").Camera
local CameraManager         = require("Modules.Cameras.Managers.CameraManager")
local SpawnerSystem         = require("Modules.Spawning.Systems.SpawnerSystem")
local Economy               = require("Modules.Economy.Components")
local MiningSystem          = require("Modules.Economy.Systems.MiningSystem")
local EconomySetup          = require("Modules.Economy.Managers.EconomySetup")
local Items                 = require("Shared.Registries.Items")
local DensePlaces           = require("Modules.Spawning.Managers.DensePlaces")
local GateManager           = require("Modules.Travel.Managers.GateManager")
local NebulaCloudSystem     = require("Modules.CelestialObjects.Systems.NebulaCloudSystem")
local WeatherSystem         = require("Modules.Weather.Systems.WeatherSystem")
local Skybox                = require("Shared.Generation.Skybox")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")
local Scenarios             = require("Config.Scenarios")
local Game                  = require("States.App.LTheoryRedux")

---@class CinematicScenes: LimitTheoryRedux
local CinematicScenes = Subclass("CinematicScenes", Game)
-- The number of each view, by name
CinematicScenes.views = {}

local CAMERA = "CinematicScenes"
local METRE = ScaleConfig:toGameUnits(1, "starSystem")
local SHOTS = os.getenv("LTHEORY_CINEMATIC_SHOTS")
-- Seconds a view and a new sky have to settle before their picture: the fog and the exposure follow over frames.
local SETTLE_S, SKY_S = 2.5, 1.5
-- The cosine of the angle between the star and the planet, seen from the ring's views
local RING_PLANET_COS = 0.7

---A view: `at` where its middle is (`ring`: in the ring's largest pocket of rubble; `planet`: the planet, lengths in
---its radii; `far`: far out from the planet), its axes toward the star (z), to the planet's side of it (x) and
---up (y); `eye` and `look` in metres (radii at the planet) along them; `ships`: kind, place and heading
---(degrees from toward the star, to the right; then up), and throttle; `blast`: a death explosion's class,
---place and age (0..1).
local VIEWS = {
    { name = "ringworld", at = "planet", eye = { 1.9, 0.62, -3.1 }, look = { 0.9, -0.02, 0.6 }, ships = {} },
    { name = "backlit", at = "ring", eye = { 0, 40, -900 }, look = { 60, 60, 400 }, ships = {
        { "Fighter", { 0, -40, -560 }, { 0, 4 }, 1 }, { "Fighter", { 170, 110, -250 }, { 8, 6 }, 1 },
        { "Fighter", { -210, 150, -150 }, { -6, 5 }, 1 }, { "Fighter", { 420, 40, 200 }, { 12, 2 }, 1 },
        { "Hauler", { -600, 60, 900 }, { -30, 3 }, 0.6 },
    } },
    { name = "lit", at = "ring", eye = { 900, 500, 1500 }, look = { 0, 0, 0 }, ships = {
        { "Cruiser", { 0, 40, 0 }, { 120, 4 }, 0.8 }, { "Hauler", { 700, -150, -500 }, { 150, 0 }, 0.9 },
        { "Fighter", { 480, 280, 760 }, { 160, -8 }, 1 }, { "Fighter", { 330, 120, 820 }, { 165, -4 }, 1 },
    } },
    { name = "battle", at = "night", eye = { -1400, 650, 1500 }, look = { 300, -250, -1200 }, ships = {
        { "Cruiser", { -100, 0, 0 }, { 80, 3 }, 0.9 }, { "Destroyer", { 500, -250, -1400 }, { 100, 0 }, 0.7 },
        { "Frigate", { -500, 330, -800 }, { 70, -5 }, 1 }, { "Fighter", { -900, 420, 700 }, { 95, 0 }, 1 },
        { "Fighter", { -820, 500, 620 }, { 100, 4 }, 1 },
    }, blast = { "large", { 900, 150, -500 }, 0.18 } },
    { name = "limb", at = "ring", eye = { -300, 160, -900 }, look = { 260, 60, 100 }, ships = {
        { "Cruiser", { 520, -60, 700 }, { 60, 0 }, 0.6 }, { "Fighter", { -40, 90, -480 }, { 30, 2 }, 1 },
    } },
    { name = "open", at = "far", eye = { -60, 45, -190 }, look = { 30, 0, 60 }, ships = {
        { "Fighter", { 0, 0, 0 }, { 25, 5 }, 1 },
    } },
    -- Inside what is thick: in the plane of the ring's dust, toward the star and away from it, in a dust cloud and
    -- in an ion storm
    { name = "dust", at = "band", eye = { -300, 20, -900 }, look = { 60, 10, 400 }, ships = {
        { "Cruiser", { 260, -30, 300 }, { 40, 2 }, 0.8 }, { "Fighter", { -160, 0, -480 }, { 10, 2 }, 1 },
    } },
    { name = "dustaway", at = "band", eye = { 300, 40, 1100 }, look = { 0, 0, 0 }, ships = {
        { "Cruiser", { 0, -20, 0 }, { 130, 3 }, 0.8 }, { "Fighter", { 160, 30, 640 }, { 170, -3 }, 1 },
    } },
    { name = "cloud", at = "cloud", eye = { -300, 120, -900 }, look = { 200, 0, 300 }, ships = {
        { "Cruiser", { 260, -60, 300 }, { 50, 2 }, 0.8 }, { "Fighter", { -160, 40, -480 }, { 10, 2 }, 1 },
    } },
    { name = "storm", at = "storm", eye = { -300, 120, -900 }, look = { 200, 0, 300 }, ships = {
        { "Cruiser", { 260, -60, 300 }, { 50, 2 }, 0.8 }, { "Fighter", { -160, 40, -480 }, { 10, 2 }, 1 },
    } },
    { name = "day", at = "planet", eye = { 1.6, 0.7, 2.6 }, look = { 0.3, 0, 0 }, ships = {} },
    { name = "dense", at = "dense", eye = { -300, 60, -900 }, look = { 100, 0, 400 }, ships = {
        { "Cruiser", { 300, -60, 260 }, { 40, 2 }, 0.8 }, { "Fighter", { -160, 30, -480 }, { 10, 2 }, 1 },
    } },
    { name = "denseaway", at = "dense", eye = { 400, 120, 1100 }, look = { 0, 0, 0 }, ships = {
        { "Cruiser", { 0, -20, 0 }, { 130, 3 }, 0.8 }, { "Fighter", { 220, 60, 640 }, { 170, -3 }, 1 },
    } },
    { name = "mining", at = "mine", eye = { 90, 60, -330 }, look = { -10, 0, 0 }, ships = {
        { "Fighter", { -420, 160, 500 }, { 60, 0 }, 0.8 },
    } },
    { name = "station", at = "station", eye = { 3000, 1300, 5200 }, look = { 0, 0, 0 }, ships = {
        { "Hauler", { 1500, 300, 2600 }, { 200, -2 }, 0.7 }, { "Fighter", { 2300, 1000, 4300 }, { 190, -5 }, 1 },
    } },
    { name = "stationback", at = "station", eye = { -2200, 500, -5600 }, look = { 200, 100, 0 }, ships = {
        { "Hauler", { -900, 100, -2800 }, { 20, 0 }, 0.7 }, { "Fighter", { -1900, 420, -4900 }, { 20, 0 }, 1 },
    } },
    { name = "gate", at = "gate", eye = { 1300, 500, 3300 }, look = { 0, 0, 0 }, ships = {
        { "Cruiser", { 350, -80, 1500 }, { 190, 0 }, 0.8 }, { "Fighter", { 900, 300, 2500 }, { 195, -3 }, 1 },
    } },
    { name = "gateback", at = "gate", eye = { -1100, 300, -3300 }, look = { 100, 0, 0 }, ships = {
        { "Cruiser", { -300, -60, -1500 }, { 10, 0 }, 0.8 },
    } },
}

for i, view in ipairs(VIEWS) do CinematicScenes.views[view.name] = i end

local scenario = {}
for key, value in pairs(Scenarios.find("SinglePlanetWithBelt")) do scenario[key] = value end
scenario.name = "Cinematic Scenes Testbed"
scenario.economyDensity = 1
scenario.setup = function(game) game.hudHidden = true end
CinematicScenes.autostartScenario = scenario
CinematicScenes.autostartSeed = 1

local function posOf(entity) return entity:get(Physics.Transform):getPos() end

---The field of the planet's ring: the widest there is.
---@return Entity|nil
function CinematicScenes:ring()
    local widest, width = nil, 0
    for entity, belt in Registry:view(Celestial.AsteroidBeltData) do
        if belt:getWidth() > width then widest, width = entity, belt:getWidth() end
    end
    return widest
end

---Makes what a kind of place needs that the system has none of, once.
---@param at string
---@param position Position
---@param toStar Vec3f
function CinematicScenes:make(at, position, toStar)
    self.made = self.made or {}
    if self.made[at] then return end
    self.made[at] = true
    if at == "dense" then
        self.field = SpawnerSystem:spawnDenseField(DensePlaces.fieldSpec({ seed = 11 }, position, {}))
    elseif at == "station" then
        SpawnerSystem:spawnStation({ kind = "Shipyard", owner = self:ownerOf(), position = position, seed = 4 })
    elseif at == "gate" then
        GateManager:build({ id = 1, toward = 1, state = "active", size = 3, seed = 21, name = "Gate" }, nil, position,
            toStar)
    end
end

---The dense field the scene made and the rock of it with the most others round it.
---@return Entity field, table rock its record (`AsteroidBeltData`), integer index
function CinematicScenes:thickest()
    if self.thick then return self.thick[1], self.thick[2], self.thick[3] end
    local field = self.field
    local rocks = field:get(Celestial.AsteroidBeltData):getAsteroidData()
    local best, most, reach2 = 1, -1, (2500 * METRE) ^ 2
    for i = 1, #rocks do
        local a, n = rocks[i], 0
        if a.scale < 260 * METRE and a.scale > 170 * METRE then
            for j = 1, #rocks do
                local b = rocks[j]
                local x, y, z = a.px - b.px, a.py - b.py, a.pz - b.pz
                if x * x + y * y + z * z < reach2 then n = n + 1 end
            end
            if n > most then best, most = i, n end
        end
    end
    self.thick = { field, rocks[best], best }
    Log.Info("[CinematicScenes] the thickest of the field: %d rocks within 2.5 km", most)
    return field, rocks[best], best
end

---A miner cutting ore out of the rock in the thick of the field, begun afresh for each look: its rock turns.
---@return Position middle the middle of its beam
function CinematicScenes:mine()
    local field, a, index = self:thickest()
    if self.miner and self.miner:isValid() then
        MiningSystem:finish(self.miner)
    else
        local ox, oy, oz = AsteroidFieldSystem.originOf(field)
        self.miner = SpawnerSystem:spawnAgent({ kind = "Miner", owner = self:ownerOf(), economy = false,
            position = Position(ox + a.px + a.scale + 200 * METRE, oy + a.py + 60 * METRE, oz + a.pz) })
    end
    local rock = AsteroidFieldSystem:hold(field, index, self.miner)
    -- Its ore on the side the view sees across, and the miner standing off that: the beam in full view
    local body = rock:get(Physics.RigidBody):getRigidBody()
    local c = body:getPos()
    local r, u, f = self:axesAt(c)
    local way = Vec3f(r.x * 0.9 - f.x * 0.45 + u.x * 0.25, r.y * 0.9 - f.y * 0.45 + u.y * 0.25,
        r.z * 0.9 - f.z * 0.45 + u.z * 0.25):normalize()
    local spot = MiningSystem:toLocal(body, Position(c.x + way.x, c.y + way.y, c.z + way.z))
    EconomySetup.equipAsteroid(rock, Items.RawMaterials.IronOre, 1e6, 0, 3, { Vec3f(spot.x, spot.y, spot.z):normalize() })
    MiningSystem:begin(self.miner, rock, 1e6, 1e6, Engine:getTime())
    local run = self.miner:get(Economy.Mining)
    run.speed, run.angle, run.settleS = 1e-6, 0, 0.2
    local k = 0.5 * (run.radius + a.scale)
    return Position(c.x + way.x * k, c.y + way.y * k, c.z + way.z * k)
end

---The middle of a kind of place and the length its views are given in.
---@param at string
---@return Position, number
function CinematicScenes:placeOf(at)
    local ring, planet = self:ring(), self.planets[1]
    local p, R = posOf(planet), planet:get(Physics.Transform):getScale()
    local s = posOf(self.starEntity)
    local toStar = Vec3f(s.x - p.x, s.y - p.y, s.z - p.z):normalize()
    if at == "planet" then return p, R end
    if at == "night" then
        return Position(p.x - toStar.x * 1.5 * R, p.y + 0.35 * R, p.z - toStar.z * 1.5 * R), METRE
    end
    if at == "far" then return Position(p.x + toStar.z * 60 * R, p.y + 9 * R, p.z - toStar.x * 60 * R), METRE end
    local away = ({ station = { 2.6, 1.2 }, gate = { 26, 3 }, dense = { 34, 5 } })[at]
    if away then
        -- Beside the planet as the star sees it, so that the star lights it whole
        local middle = Position(p.x + (toStar.z * away[1] + toStar.x * away[2]) * R, p.y + 0.2 * R,
            p.z + (toStar.z * away[2] - toStar.x * away[1]) * R)
        self:make(at, middle, toStar)
        if at == "dense" then
            local field, a = self:thickest()
            local ox, oy, oz = AsteroidFieldSystem.originOf(field)
            -- Beside that rock, not in it
            middle = Position(ox + a.px, oy + a.py + a.scale + 350 * METRE, oz + a.pz)
        end
        return middle, METRE
    end
    if at == "mine" then
        self:placeOf("dense")
        return self:mine(), METRE
    end
    if at == "cloud" then
        local best, least = nil, math.huge
        for _, c in pairs(NebulaCloudSystem.clouds or {}) do
            local d = c.entity:isValid() and posOf(c.entity):distance(p) or math.huge
            if d < least then best, least = posOf(c.entity), d end
        end
        return best or p, METRE
    elseif at == "storm" then
        local storm = WeatherSystem:getStorms()[1]
        return storm and Position(storm.x, storm.y, storm.z) or p, METRE
    end
    -- The pocket of rubble from which the planet stands nearest to the wanted angle from the star
    local ox, oy, oz = AsteroidFieldSystem.originOf(ring)
    local best, least = nil, math.huge
    for _, k in ipairs(AsteroidPockets.of(ring)) do
        local r = math.sqrt(k.x * k.x + k.y * k.y + k.z * k.z)
        local off = math.abs(-(k.x * toStar.x + k.y * toStar.y + k.z * toStar.z) / r - RING_PLANET_COS)
        if off < least then best, least = k, off end
    end
    return Position(ox + best.x, oy + (at == "band" and 0 or best.y), oz + best.z), METRE
end

---The axes a place's views are given in: right (the planet's side of the star), up, toward the star.
---@param middle Position
---@return Vec3f right, Vec3f up, Vec3f forward
function CinematicScenes:axesAt(middle)
    local s, p = posOf(self.starEntity), posOf(self.planets[1])
    local f = Vec3f(s.x - middle.x, s.y - middle.y, s.z - middle.z):normalize()
    local x, y, z = p.x - middle.x, p.y - middle.y, p.z - middle.z
    local along = x * f.x + y * f.y + z * f.z
    x, y, z = x - f.x * along, y - f.y * along, z - f.z * along
    if x * x + y * y + z * z < 1 then x, y, z = f.z, 0, -f.x end
    local r = Vec3f(x, y, z):normalize()
    return r, Vec3f(f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x), f
end

---Shows a view: moves the camera and the ships there.
---@param index integer
function CinematicScenes:look(index)
    local view = VIEWS[index]
    self.viewIndex = index
    if not self.camera then
        self.camera = CameraEntity()
        CameraManager:registerCamera(CAMERA, self.camera)
    end
    local middle, unit = self:placeOf(view.at)
    local r, u, f = self:axesAt(middle)
    local function place(p)
        local a, b, c = p[1] * unit, p[2] * unit, p[3] * unit
        return Position(middle.x + r.x * a + u.x * b + f.x * c, middle.y + r.y * a + u.y * b + f.y * c,
            middle.z + r.z * a + u.z * b + f.z * c)
    end
    local from, to = place(view.eye), place(view.look)
    local transform = self.camera:get(Physics.Transform)
    transform:setPos(from)
    transform:setRot(Quat.FromLookUp(Vec3f(to.x - from.x, to.y - from.y, to.z - from.z):normalize(), u))
    -- The other views' ships go far away: their shadows reach this one's
    local n = 0
    for _, ship in pairs(self.fleet or {}) do
        n = n + 1
        local body = ship:isValid() and ship:get(Physics.RigidBody):getRigidBody()
        if body then body:setPos(Position(middle.x, middle.y + 5000 + 10 * n, middle.z)) end
    end
    self.held = {}
    for i, spec in ipairs(view.ships) do
        local yaw, pitch = math.rad(spec[3][1]), math.rad(spec[3][2])
        local c, s, up = math.cos(yaw) * math.cos(pitch), math.sin(yaw) * math.cos(pitch), math.sin(pitch)
        local way = Vec3f(f.x * c + r.x * s + u.x * up, f.y * c + r.y * s + u.y * up, f.z * c + r.z * s + u.z * up)
        self.held[i] = { ship = self:shipOf(spec[1], i, view.name), pos = place(spec[2]), throttle = spec[4],
            rot = Quat.FromLookUp(way, u) }
    end
    -- The rocks round the player's ship are the ones there are: it waits behind the camera
    self.held[#self.held + 1] = { ship = self.playerShip, pos = place({ 1.15 * view.eye[1] - 0.15 * view.look[1],
        1.15 * view.eye[2] - 0.15 * view.look[2], 1.15 * view.eye[3] - 0.15 * view.look[3] }), throttle = 0,
        rot = Quat.FromLookUp(f, u) }
    if self.blast and self.blast:isValid() then
        Registry:destroyEntity(self.blast, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
    self.blast = nil
    if view.blast then
        local preset = Config.weapons.deathExplosion[view.blast[1]]
        self.blast = ExplosionEffectEntity(7919, { position = place(view.blast[2]), size = preset.size,
            duration = preset.duration, lightIntensity = preset.lightIntensity, lightRadius = preset.lightRadius,
            loop = true })
        local effect = self.blast:get(ExplosionEffect)
        effect.age, effect.frozen = view.blast[3] * effect.duration, true
    end
    self:hold()
    self.changedAt = Engine:getTime()
    Log.Info("[CinematicScenes] view %s", view.name)
end

---Who the scene's ships and station belong to.
---@return Entity
function CinematicScenes:ownerOf()
    if not self.owner then
        local _
        _, self.owner = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild, seed = 5, credits = 0 })
    end
    return self.owner
end

---A ship of a kind for a view, made once.
---@param kind string
---@param index integer
---@param viewName string
---@return Entity
function CinematicScenes:shipOf(kind, index, viewName)
    self.fleet = self.fleet or {}
    local key = viewName .. index
    local ship = self.fleet[key]
    if ship and ship:isValid() then return ship end
    local p = posOf(self.playerShip)
    ship = SpawnerSystem:spawnAgent({ kind = kind, owner = self:ownerOf(), economy = false,
        position = Position(p.x, p.y + 5 + index, p.z) })
    self.fleet[key] = ship
    return ship
end

---Keeps the view's ships where they belong, their engines burning, and looks through the scene's camera.
function CinematicScenes:hold()
    for _, held in ipairs(self.held or {}) do
        local body = held.ship:isValid() and held.ship:get(Physics.RigidBody):getRigidBody()
        if body then
            body:setPos(held.pos)
            body:setRot(held.rot)
            body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
            local input = held.ship:get(Constructs.ControlInput)
            if input then input:setThrustForward(held.throttle) end
        end
    end
    if self.camera and CameraManager:getActiveCameraEntity() ~= self.camera then
        CameraManager:setActiveCamera(CAMERA)
    end
end

---Puts another sky round the system.
---@param seed integer
function CinematicScenes:sky(seed)
    Skybox.Destroy(self.skybox)
    self.skybox = Skybox.Create(seed, true)
    self.skySeed, self.changedAt = seed, Engine:getTime() + SKY_S
end

---Saves the view once it has settled and goes to the next; quits after the last under the last sky.
function CinematicScenes:nextShot()
    if Engine:getTime() - self.changedAt < SETTLE_S then return end
    self:captureSave(string.format("%s/%s-%s.png", SHOTS, self.skySeed or "own", VIEWS[self.viewIndex].name))
    if self.viewIndex < #VIEWS then return self:look(self.viewIndex + 1) end
    self.skyIndex = self.skyIndex + 1
    if not self.skies[self.skyIndex] then return self:quit(Core.ExitCode.Success) end
    self:sky(self.skies[self.skyIndex])
    self:look(1)
end

---@param data EventData
function CinematicScenes:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or not self.starEntity then return end
    if not self.viewIndex then
        self.skies = {}
        for seed in (os.getenv("LTHEORY_CINEMATIC_SKIES") or os.getenv("LTHEORY_CINEMATIC_SKY") or ""):gmatch("%d+") do
            self.skies[#self.skies + 1] = tonumber(seed)
        end
        self.skyIndex = 1
        if self.skies[1] then self:sky(self.skies[1]) end
        self:look(not SHOTS and self.views[os.getenv("LTHEORY_CINEMATIC_VIEW")] or 1)
    end
    if Input:isPressed(Button.KeyboardRight) then self:look(self.viewIndex % #VIEWS + 1) end
    if Input:isPressed(Button.KeyboardLeft) then self:look((self.viewIndex - 2) % #VIEWS + 1) end
    if Input:isPressed(Button.KeyboardUp) then self:sky((self.skySeed or 0) + 1) end
    if Input:isPressed(Button.KeyboardDown) then self:sky(math.max(1, (self.skySeed or 2) - 1)) end
    self:hold()
    if SHOTS then self:nextShot() end
end

return CinematicScenes

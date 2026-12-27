-- The natural bodies of a star system on the player's sensor in a normal game (`BodySignatures`,
-- doc/script/sensors.md): starts the Standard Solar System scenario and takes the player's ship round:
-- - every star, planet and moon has a signature, and so has every belt rock near the ship;
-- - the star is heard wherever the ship is: at a planet, at a moon and past the outermost orbit;
-- - a planet and a moon are classed from close by, one in good starlight identified, and none is heard
--   from afar;
-- - a planet with a magnetic field gives something off at the low end of the axis, one without nothing;
-- - a body goes by the name discovery allows, and none of them is news to the HUD;
-- - the HUD marks the star, the planet and the moon the ship is at, and the star past the outermost orbit too.
-- Logs each failed check and ends with a failure exit code. With LTHEORY_BODIES_SHOT set to a path
-- without an ending, saves screenshots there of the tuning panel with the star, a planet and a moon as the
-- sensor's target, of the star's mark from past the outermost orbit, and of the ship among a belt's rocks.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr SensorBodiesTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local DiscoveryThings = require('Modules.Discovery.Managers.DiscoveryThings')
local HudFeeds = require('Modules.UI.HudFeeds')
local PhysicsComponents = require('Modules.Physics.Components')
local StarHeat = require('Modules.CelestialObjects.StarHeat')
local SensorComponents = require('Modules.Sensors.Components')
local SensorKinds = require('Modules.Sensors.SensorKinds')
local Spectrum = require('Modules.Sensors.Spectrum')
local Game = require('States.App.LTheoryRedux')
require('UI.HmGui.Components.Hud.SensorTuningPanel')

---@class SensorBodiesTest: LimitTheoryRedux
local SensorBodiesTest = Subclass("SensorBodiesTest", Game)

local SHOT = os.getenv('LTHEORY_BODIES_SHOT')
-- Seconds the sensor gets to read what changed (it works its model out once a second).
local SETTLE_S = 3
-- Where the ship looks at a body from: this many of its radii from its middle, on its sunlit side.
local CLOSE_RADII = 5
-- Starlight, in solar constants, in which a body that close is seen well enough to identify it. Far from
-- a star it reflects too little: a scan or a closer look identifies it there.
local WELL_LIT = 0.01
-- The bins below 10^7, where only a magnetic field is heard.
local LOW_END = Spectrum.binOf(7)

local panel = UIComponent.SensorTuningPanel {}

local scenario = {}
for key, value in pairs(Scenarios.find("StandardSolarSystem")) do scenario[key] = value end
scenario.picksSensorTarget = true
scenario.hud = { panel }
SensorBodiesTest.autostartScenario = scenario
SensorBodiesTest.autostartSeed = 3

function SensorBodiesTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("SensorBodiesTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SensorBodiesTest: FAILED: " .. what, ...)
    end
end

function SensorBodiesTest:finish()
    self.step = "done"
    Log.Info("SensorBodiesTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function transformOf(entity) return entity:get(PhysicsComponents.Transform) end

local function entitiesWith(component)
    local list = {}
    for entity in Registry:view(component) do list[#list + 1] = entity end
    return list
end

local function signatureOf(entity)
    local signature = entity:get(SensorComponents.SensorSignature)
    return signature and signature:getObject()
end

function SensorBodiesTest:movePlayer(at)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

--- Puts the ship on the sunlit side of a planet or a moon, close by.
function SensorBodiesTest:visit(entity)
    local p, s = transformOf(entity):getPos(), transformOf(self.star):getPos()
    local gap = CLOSE_RADII * transformOf(entity):getScale() / p:distance(s)
    self:movePlayer(Position(p.x + (s.x - p.x) * gap, p.y + (s.y - p.y) * gap, p.z + (s.z - p.z) * gap))
end

--- What the sensor makes of a body now.
---@return SensorResult|nil
function SensorBodiesTest:readingOf(entity)
    local sensor = self.playerShip:get(SensorComponents.Sensor)
    for _, o in ipairs(sensor:getObjects()) do
        if o.entity == entity then return sensor:getReadings()[o] end
    end
    return nil
end

--- Whether the sensor hears anything that is no natural body, such as a station.
function SensorBodiesTest:hearsOthers()
    for o, reading in pairs(self.playerShip:get(SensorComponents.Sensor):getReadings()) do
        if reading.tier >= 1 and not SensorKinds[o.kind].natural then return true end
    end
    return false
end

--- Checks what the sensor makes of the planet or moon the ship visits.
function SensorBodiesTest:checkVisited(where, entity)
    local luminosity = self.star:get(CelestialComponents.Luminosity):getLuminosity()
    local flux = StarHeat.flux(luminosity, transformOf(entity):getPos():distance(transformOf(self.star):getPos()))
    self:checkHeard(where, string.format("it, in starlight of %.2g,", flux), entity, flux >= WELL_LIT and 3 or 2)
end

function SensorBodiesTest:checkHeard(where, what, entity, tier)
    local r = self:readingOf(entity)
    self:check(r ~= nil and r.tier >= tier, "%s: %s is T%s (%s), expected at least T%d", where, what,
        tostring(r and r.tier), tostring(r and r.why), tier)
end

--- Checks that the HUD marks a body as one of the places the player knows.
function SensorBodiesTest:checkMarked(where, what, entity)
    local mark
    for _, place in ipairs(HudFeeds.places or {}) do
        if place.entity == entity then mark = place end
    end
    self:check(mark ~= nil, "%s: the HUD marks %s (%s)", where, what, tostring(mark and mark.name))
end

function SensorBodiesTest:checkUnheard(where, what, entity)
    local r = self:readingOf(entity)
    self:check(r ~= nil and r.tier == 0, "%s: %s isn't heard (T%s, SNR %s)", where, what, tostring(r and r.tier),
        tostring(r and r.passive.snr))
end

--- Makes a body the sensor's target, and shows the panel with it if there are shots to take; with nil, no target
--- and no panel.
function SensorBodiesTest:aimAt(entity)
    local sensor = self.playerShip:get(SensorComponents.Sensor)
    sensor:setTargetEntity(entity)
    panel:update(SHOT and entity and { sensor = sensor, hull = "frigate", selected = 0 } or nil)
end

function SensorBodiesTest:shoot(name)
    if SHOT then self.pendingShot = SHOT .. "-" .. name .. ".png" end
end

local steps = {}

function steps.start(self)
    -- The ship gets its sensor once the sensor system has run
    if not self.playerShip:get(SensorComponents.Sensor) then return end
    self.star = self.starEntity
    self.planetList = entitiesWith(CelestialComponents.Planet)
    self.moons = entitiesWith(CelestialComponents.Moon)
    self:check(self.star ~= nil and #self.planetList >= 2 and #self.moons >= 1,
        "the system has a star, planets (%d) and moons (%d)", #self.planetList, #self.moons)
    if not self.star or #self.planetList < 2 or #self.moons < 1 then return self:finish() end
    self:aimAt(self.star)
    self:go("signed")
end

function steps.signed(self)
    if self:elapsed() < SETTLE_S then return end
    local unsigned, wrongName, wrongField = 0, 0, 0
    for what, component in pairs({ star = CelestialComponents.Star, planet = CelestialComponents.Planet,
        moon = CelestialComponents.Moon }) do
        for _, entity in ipairs(entitiesWith(component)) do
            local object = signatureOf(entity)
            if not object then
                unsigned = unsigned + 1
            else
                local name = DiscoveryThings.shownName(entity, DiscoveryThings.fullName(what, entity))
                if object.name ~= name then wrongName = wrongName + 1 end
                local low = 0
                for i = 1, LOW_END do low = low + object.spectrum[i] end
                local magnetic = entity:get(CelestialComponents.MagneticField) ~= nil
                local strongest = 0
                for i = 1, Spectrum.BINS do strongest = math.max(strongest, object.spectrum[i]) end
                if magnetic ~= (low > 1e-6 * strongest) then wrongField = wrongField + 1 end
            end
        end
    end
    self:check(unsigned == 0, "%d stars, planets and moons have no signature", unsigned)
    self:check(wrongName == 0, "%d go by another name than discovery allows", wrongName)
    self:check(wrongField == 0, "%d have a low end that isn't their magnetic field's", wrongField)
    local others = self:hearsOthers()
    self:check(others or HudFeeds.events.contact == nil, "a body heard is no news%s",
        others and " (not checked: something else is heard too)" or "")
    self:go("rocks")
end

function steps.rocks(self)
    local rocks = AsteroidFieldSystem:getSpawnedEntities()
    if #rocks == 0 and self:elapsed() < 20 then return end
    local unsigned = 0
    for _, record in ipairs(rocks) do
        local object = signatureOf(record.entity)
        if not object or not object.spectrum or not SensorKinds[object.kind].natural then unsigned = unsigned + 1 end
    end
    self:check(#rocks > 0, "belt rocks are near the ship (%d)", #rocks)
    self:check(unsigned == 0, "%d of them have no signature", unsigned)
    self:shoot("belt")
    self:go("visitPlanet")
end

function steps.visitPlanet(self)
    if self:elapsed() < 1 then return end
    self.at = (self.at or 0) + 1
    local planet = self.planetList[self.at]
    if not planet then return self:go("visitMoon") end
    self:visit(planet)
    self:aimAt(planet)
    self:go("atPlanet")
end

function steps.atPlanet(self)
    if self:elapsed() < SETTLE_S then return end
    local where = "at planet " .. self.at
    self:checkVisited(where, self.planetList[self.at])
    self:checkHeard(where, "the star", self.star, 1)
    self:checkMarked(where, "the star", self.star)
    self:checkMarked(where, "the planet", self.planetList[self.at])
    self:checkUnheard(where, "the next planet", self.planetList[self.at % #self.planetList + 1])
    if self.at == 1 then self:shoot("planet") end
    self:go("visitPlanet")
end

function steps.visitMoon(self)
    self:visit(self.moons[1])
    self:aimAt(self.moons[1])
    self:go("atMoon")
end

function steps.atMoon(self)
    if self:elapsed() < SETTLE_S then return end
    self:checkVisited("at a moon", self.moons[1])
    self:checkHeard("at a moon", "the star", self.star, 1)
    self:checkMarked("at a moon", "the moon", self.moons[1])
    self:shoot("moon")
    self:go("leave")
end

function steps.leave(self)
    if self:elapsed() < 1 then return end
    local s, far = transformOf(self.star):getPos(), 0
    for _, planet in ipairs(self.planetList) do far = math.max(far, s:distance(transformOf(planet):getPos())) end
    -- the ship never turns: on the first planet's side of the star, a little above it, the star is in view
    -- as it is at that planet
    local p = transformOf(self.planetList[1]):getPos()
    local out = 1.35 * far / s:distance(p)
    self:movePlayer(Position(s.x + (p.x - s.x) * out, s.y + (p.y - s.y) * out + 0.05 * far, s.z + (p.z - s.z) * out))
    self:aimAt(self.star)
    self:go("edge")
end

function steps.edge(self)
    if self:elapsed() < SETTLE_S then return end
    self:checkHeard("past the outermost orbit", "the star", self.star, 1)
    self:checkMarked("past the outermost orbit", "the star", self.star)
    for i, planet in ipairs(self.planetList) do
        self:checkUnheard("past the outermost orbit", "planet " .. i, planet)
    end
    self:checkUnheard("past the outermost orbit", "a moon", self.moons[1])
    self:shoot("star")
    self:go("untarget")
end

function steps.untarget(self)
    if self:elapsed() < 1 then return end
    self:aimAt(nil)
    self:go("unaimed")
end

function steps.unaimed(self)
    if self:elapsed() < SETTLE_S then return end
    self:checkMarked("past the outermost orbit, no target", "the star", self.star)
    self:shoot("far")
    self:go("last")
end

function steps.last(self)
    if self:elapsed() < 1 then return end
    self:finish()
end

function SensorBodiesTest:go(step) self.step, self.stepAt = step, self.clock end

function SensorBodiesTest:elapsed() return self.clock - self.stepAt end

function SensorBodiesTest:onInput(data)
    Game.onInput(self, data)
    if (self.loadJob and not self.loadJob.done) or not self.playerShip then return end
    self.clock = (self.clock or 0) + data:deltaTime()
    if not self.step then self:go("start") end
    if steps[self.step] then steps[self.step](self) end
end

function SensorBodiesTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        self.pendingShot = nil
    end
end

return SensorBodiesTest

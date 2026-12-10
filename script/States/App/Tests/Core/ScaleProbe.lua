-- Logs the sizes and speeds of a running game, in game units and as the game shows them
-- (`UniverseScaleConfig:formatDistance`): the player's ship, the stations, ships, asteroids, planets,
-- moons, the star and the gates, and the travel drive's top speed in each gravity-well zone. For
-- checking the scales against each other; quits once it has logged them.
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructsComponents = require('Modules.Constructs.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class ScaleProbe: LimitTheoryRedux
local ScaleProbe = Subclass("ScaleProbe", Game)

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
ScaleProbe.autostartScenario = scenario
ScaleProbe.autostartSeed = 7

local function radiusOf(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    rb = rb and rb:getRigidBody()
    if rb then return rb:getBoundingRadius() end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getScale() or nil
end

---Logs the smallest, middle and largest radius of the entities with `component`.
local function report(what, component, limit)
    local radii = {}
    for entity in Registry:view(component) do
        local r = radiusOf(entity)
        if r and r > 0 then radii[#radii + 1] = r end
        if limit and #radii >= limit then break end
    end
    if #radii == 0 then return Log.Info("ScaleProbe: %-10s none", what) end
    table.sort(radii)
    local function show(r) return string.format("%.4g u (%s)", r, ScaleConfig:formatDistance(r)) end
    Log.Info("ScaleProbe: %-10s %4d  radius min %s  mid %s  max %s", what, #radii, show(radii[1]),
        show(radii[math.ceil(#radii / 2)]), show(radii[#radii]))
end

function ScaleProbe:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < 60 then return end
    Log.Info("ScaleProbe: globalScale %g (1 game unit shows as %s)", ScaleConfig.globalScale, ScaleConfig:formatDistance(1))
    Log.Info("ScaleProbe: player ship radius %.4g u (%s)", radiusOf(self.playerShip), ScaleConfig:formatDistance(radiusOf(self.playerShip)))
    report("stations", ConstructsComponents.SpaceStation)
    report("ships", ConstructsComponents.ShipData)
    report("asteroids", CelestialComponents.Asteroid, 4000)
    report("stars", CelestialComponents.Star)
    report("planets", CelestialComponents.Planet)
    report("moons", CelestialComponents.Moon)
    report("gates", require('Modules.Travel.Components').Gate)
    local profile = ConstructsComponents.FlightProfile.ProfileOf(self.playerShip)
    Log.Info("ScaleProbe: ship top speed %.4g u/s (%s)", profile.maxSpeed, ScaleConfig:formatSpeed(profile.maxSpeed))
    for zone, mult in pairs(Config.game.travelDrive.maxSpeedByZone) do
        Log.Info("ScaleProbe: drive cap zone %s x%d: %s", tostring(zone), mult, ScaleConfig:formatSpeed(profile.maxSpeed * mult))
    end
    local GravityWellSystem = require('Modules.Physics.Systems.GravityWellSystem')
    for _, z in ipairs(GravityWellSystem.zones or {}) do
        Log.Info("ScaleProbe: zone %s of %s radius %s", tostring(z.zoneType), tostring(z.parentName), ScaleConfig:formatDistance(z.radius or 0))
    end
    self:quit(Core.ExitCode.Success)
end

return ScaleProbe

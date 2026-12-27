-- Made-up HUD feeds, to show the HUD's elements without a game (Settings >
-- HUD > Edit HUD): a speed, your ship with a generated fighter for its
-- hologram, the travel drive and the autopilot at work, a zone, the camera's
-- name, and a sensor picture of a few contacts round you, one of them your
-- target. The elements draw from them as they draw from the HUD feeds
-- (Modules.UI.HudFeeds), and they don't change, so the HUD looks the same
-- every time.
--
--   local feeds = HudSample.feeds()
--   element:update(feeds, dt)

local SensorModel = require("Modules.Sensors.SensorModel")
local SensorPicture = require("Modules.Sensors.SensorPicture")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

local HudSample = {}

local SEED = 7  -- the fighter's
local HULL = 1  -- the fighter generator's hull: Solo
local DEG = math.pi / 180

--- A point `distance` metres away, `bearing` degrees clockwise from your
--- nose and `elevation` degrees above your plane (the sensor's frame: x
--- right, y up, z forward).
local function at(distance, bearing, elevation)
    local flat = distance * math.cos((elevation or 0) * DEG)
    return {
        x = flat * math.sin(bearing * DEG),
        y = distance * math.sin((elevation or 0) * DEG),
        z = flat * math.cos(bearing * DEG),
    }
end

--- What is round you: your target (a freighter), a station, a hostile
--- fighter, a rock, and a ship too far off to class.
local function scene()
    local target = {
        kind = "ship", label = "Freighter", pos = at(1200, 24, 6), radius = 20, mw = 50, activity = "idle", hot = 0,
        name = "Halvorsen Mule (2312)", details = "Free traders", shield = 0.7, standing = "neutral",
    }
    return {
        target,
        { kind = "station", label = "Station", pos = at(9000, -58, -4), radius = 316, mw = 500, standing = "friendly" },
        { kind = "ship", label = "Fighter", pos = at(2600, 128, 10), radius = 8, mw = 8, activity = "thrust",
            hot = 0.4, standing = "hostile" },
        { kind = "asteroid", label = "Asteroid", pos = at(4800, 72, -12), radius = 400 },
        { kind = "ship", label = "Freighter", pos = at(32000, -150, 3), radius = 20, mw = 50, activity = "idle",
            hot = 0 },
    }, target
end

--- The picture a frigate's sensor makes of the scene, its target identified.
local function sensorPicture()
    local state = SensorModel.newState(SensorModel.copyDials(SensorModel.hulls.frigate))
    local objects, target = scene()
    state.objects, state.target = objects, target
    state.reads[target], state.ownMw = 3, 50
    SensorModel.step(state, SensorModel.evaluate(state), 0)
    local readings = SensorModel.evaluate(state)
    local sensor = {
        getState = function() return state end,
        getReadings = function() return readings end,
        getTargetEntity = function() return nil end,
        hasTarget = function() return true end,
    }
    local picture = SensorPicture.build(sensor, { x = 0, y = 0, z = 1 }, { x = 1, y = 0, z = 0 },
        { x = 0, y = 1, z = 0 })
    picture.target.brief = { captain = "Mira Voss", rank = "Capt.", work = "Steel to Aurora Colony",
        faction = "Aurora Combine" }
    return picture
end

local fighter = nil -- the fighter's meshes, made once; false when they couldn't be

--- Your ship's meshes: one generated fighter (none if generating it failed).
local function shipMeshes()
    if fighter == nil then
        local ok, mesh = pcall(function()
            local ShipFighter = require("Shared.Generation.Meshes.ShipFighter")
            return ShipFighter.Standard(RNG.Create(SEED), HULL)
        end)
        if ok and mesh then
            fighter = { mesh }
        else
            Log.Warn("HudSample: no fighter for the ship's hologram: %s", tostring(mesh))
            fighter = false
        end
    end
    return fighter or {}
end

--- New made-up feeds: `flight`, `ship`, `navigation`, `view`, `sensor` and
--- `comms` (see HudFeeds), and `since(name)`, 0 for every event: each element has
--- news.
---@return table
function HudSample.feeds()
    local metres = UniverseScaleConfig.globalScale -- game units per metre
    local maxSpeed, travelCap = 300 * metres, 2005
    return {
        flight = {
            speed = 0.7 * maxSpeed, maxSpeed = maxSpeed, boostSpeed = 1.6 * maxSpeed,
            travelSpeed = travelCap * maxSpeed, travel = false, setSpeed = maxSpeed,
        },
        ship = { meshes = shipMeshes(), shield = 0.82, hull = 0.94, turn = { 0, 0.15, 0 } },
        navigation = {
            driveState = "active", driveCharge = 1, zoneType = Enums.GravityWellZone.Planet, travelCap = travelCap,
            driveThrottle = 1, throttleChangedAt = 0, driveRefusedAt = -math.huge, drivePaced = false,
            autopilot = true, autopilotTarget = "SpaceStationEntity(7)", autopilotPlanning = false,
            autopilotEta = 125, autopilotDistance = 1.8e6 * metres, autopilotNext = nil, autopilotToGo = 0,
        },
        view = { cameraMode = 2, cameraName = "Chase", piloting = false, names = true, pointed = {} },
        sensor = sensorPicture(),
        comms = {
            { id = 1, name = "Halvorsen Mule", text = "Aurora control, requesting a berth.", age = 6,
                stance = "neutral" },
            { id = 2, name = "Aurora Colony", text = "Halvorsen Mule, you are cleared to dock.", age = 3,
                stance = "friendly" },
        },
        time = 0,
        events = {},
        since = function() return 0 end,
    }
end

return HudSample

-- HUD feeds: what the player's ship knows, as plain tables, refreshed once a
-- frame. HUD elements draw from these tables and nothing else: the HUD reads
-- the ECS here and nowhere else, so an element can show the data its own way
-- but never more of it than the feed holds.
--
-- The feeds, each a fresh table per refresh (read-only for everyone else):
--   flight      speed and the ranges of the speed tape
--   ship        hull, shield, the meshes for the hologram, the turn rate
--   navigation  travel drive, gravity zone, autopilot and its route
--   view        camera mode, whether the player flies the ship, whether the camera is on it
--   sensor      the sensor picture
-- A feed is nil while there is nothing to show (no ship; no meshes; no sensor).
--
-- Once `setPlayer` has a player, every feed but the sensor refreshes each frame
-- before rendering (PreRender), after every simulation stage, so the feeds
-- hold the state the frame renders. They are game data: they refresh whether
-- or not any HUD is on screen, and menus or screens over the HUD don't stop
-- them. While the game is paused the time step is 0. The sensor feed is
-- refreshed with `updateSensor` right after the sensor system has updated, so
-- the picture never lags the sensor by a frame.

local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local TravelDriveSystem   = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local SensorComponents    = require("Modules.Sensors.Components")
local RenderComp          = require("Modules.Rendering.Components").Render
local SensorPicture       = require("Modules.Sensors.SensorPicture")

---@class HudFlightFeed
---@field speed number game units per second
---@field maxSpeed number top speed without boost
---@field boostSpeed number top speed at full boost
---@field travelSpeed number the speed the travel drive heads for here (its throttle, within its cap here)
---@field travel boolean the travel drive is active or slowing down

---@class HudShipFeed
---@field meshes Mesh[] the ship's meshes, for its hologram
---@field shield number 0 to 1 (0 without a shield)
---@field hull number 0 to 1
---@field turn number[] how fast it turns about its own x, y and z axes, radians per second

---@class HudNavigationFeed
---@field driveState string the travel drive: "idle", "charging", "active" or "decelerating"
---@field driveCharge number how far the travel drive has charged, 0 to 1
---@field zoneType integer the gravity zone the ship is in (`Enums.GravityWellZone`)
---@field travelCap number the gravity well's cap on the travel drive's speed multiplier here
---@field driveThrottle number the travel drive's throttle the player set, 0 to 1
---@field throttleChangedAt number when the player last changed it (`Engine:getTime`)
---@field autopilot boolean the autopilot flies the ship
---@field autopilotTarget string what it flies to: the target entity's name, or "Position"
---@field autopilotPlanning boolean it is still planning the route
---@field autopilotEta number seconds to go (0: unknown)
---@field autopilotDistance number|nil game units to the target's centre or point (nil: unknown)
---@field autopilotNext number|nil game units to the route's next corner, while more than one is left
---@field autopilotToGo integer the corners left after the next one (0 without a route)

---@class HudViewFeed
---@field cameraMode integer the camera mode
---@field cameraName string its name: "FirstPerson", "Chase", "Orbit", "Free" or "RTS"
---@field piloting boolean the player flies the ship (not a camera flying free)
---@field onShip boolean the camera is on the ship: flying it, or the orbit camera following it

---@class HudFeeds
---@field flight HudFlightFeed|nil
---@field ship HudShipFeed|nil
---@field navigation HudNavigationFeed|nil
---@field view HudViewFeed|nil
---@field sensor SensorPictureData|nil
local HudFeeds = {}

-- ShipFlightSystem multiplies the thrust by 1 + BOOST_GAIN x boost; with linear drag the
-- top speed scales with the thrust, so full boost multiplies it by the same factor.
local BOOST_SPEED_FACTOR = 1 + ShipFlightSystem.BOOST_GAIN

---@param ship Entity
---@param maxSpeed number its flight profile's top speed
---@param driveState string
---@return HudFlightFeed
local function flightOf(ship, maxSpeed, driveState)
    return {
        speed = ShipFlightSystem:getSpeed(ship),
        maxSpeed = maxSpeed,
        boostSpeed = maxSpeed * BOOST_SPEED_FACTOR,
        travelSpeed = maxSpeed * TravelDriveSystem:targetMultOf(ship),
        travel = driveState == "active" or driveState == "decelerating",
    }
end

-- A RenderComp's mesh list ({ mesh, material } pairs) as the meshes alone,
-- built once per list.
local meshesOf = setmetatable({}, { __mode = "k" })
-- The ship's rotation the frame before, to tell how fast it turns.
local lastRot = {}

--- How fast the ship turns, about its own axes: the rotation since the frame
--- before (conj(before) * now), as an angle per second.
---@param ship Entity
---@param rb RigidBody
---@param dt number
---@return number[]
local function turnOf(ship, rb, dt)
    local turn = { 0, 0, 0 }
    local q = rb:getRot()
    local p = lastRot
    if p.ship == ship and dt > 0 then
        local w = p.w * q.w + p.x * q.x + p.y * q.y + p.z * q.z
        local x = p.w * q.x - p.x * q.w - p.y * q.z + p.z * q.y
        local y = p.w * q.y + p.x * q.z - p.y * q.w - p.z * q.x
        local z = p.w * q.z - p.x * q.y + p.y * q.x - p.z * q.w
        local sign = w < 0 and -2 or 2
        turn[1], turn[2], turn[3] = sign * x / dt, sign * y / dt, sign * z / dt
    end
    p.ship, p.x, p.y, p.z, p.w = ship, q.x, q.y, q.z, q.w
    return turn
end

---@param ship Entity
---@param rb RigidBody
---@param dt number
---@return HudShipFeed|nil nil while the ship has no meshes to show
local function shipOf(ship, rb, dt)
    local rend = ship:get(RenderComp)
    local list = rend and rend:getMeshes()
    if not list or #list == 0 then return nil end
    local meshes = meshesOf[list]
    if not meshes then
        meshes = {}
        for i, entry in ipairs(list) do meshes[i] = entry.mesh end
        meshesOf[list] = meshes
    end

    local health = ship:get(CoreComponents.Health)
    local defense = ship:get(ConstructComponents.Defense)
    return {
        meshes = meshes,
        shield = defense and defense:getMaxShield() > 0
            and defense:getCurrentShield() / defense:getMaxShield() or 0,
        hull = health and health:getCurrentHealth() / math.max(1e-6, health:getMaxHealth()) or 1,
        turn = turnOf(ship, rb, dt),
    }
end

-- `AutoPilotSystem:getRoute`'s table, refilled at each refresh; only distances leave it.
local route = {}

---@param player PlayerController
---@param ship Entity its ship
---@param pos Position the ship's
---@param drive table|nil the ship's TravelDrive component
---@param driveState string
---@param travelCap number
---@return HudNavigationFeed
local function navigationOf(player, ship, pos, drive, driveState, travelCap)
    local charge = 0
    if driveState == "charging" then
        charge = math.min(1, drive:getChargeProgress())
    elseif driveState ~= "idle" then
        charge = 1
    end
    local well = ship:get(PhysicsComponents.GravityWell)

    local feed = {
        driveState = driveState,
        driveCharge = charge,
        zoneType = well and well:getZoneType() or Enums.GravityWellZone.OpenSpace,
        travelCap = travelCap,
        driveThrottle = player:getDriveThrottle(),
        throttleChangedAt = player:getThrottleChangedAt(),
        autopilot = AutoPilotSystem:isActive(ship),
        autopilotTarget = "",
        autopilotPlanning = false,
        autopilotEta = 0,
        autopilotDistance = nil,
        autopilotNext = nil,
        autopilotToGo = 0,
    }
    if not feed.autopilot then return feed end

    feed.autopilotTarget = AutoPilotSystem:getTargetName(ship)
    feed.autopilotPlanning = AutoPilotSystem:isPlanning(ship)
    local progress = AutoPilotSystem:getProgress(ship)
    feed.autopilotEta = progress and progress.eta or 0
    -- To the target's centre (or the target point), not to the stop short of it.
    local targetPos = AutoPilotSystem:getTargetPosition(ship)
    if targetPos then feed.autopilotDistance = pos:distance(targetPos) end
    local corners = AutoPilotSystem:getRoute(ship, route)
    if corners and #corners >= 2 then
        feed.autopilotNext = pos:distance(corners[1])
        feed.autopilotToGo = #corners - 1
    end
    return feed
end

---@param player PlayerController
---@return HudViewFeed
local function viewOf(player)
    return {
        cameraMode = player:getMode(),
        cameraName = player:getModeName(),
        piloting = player:isPiloting(),
        onShip = player:isPiloting() or player:getOrbitTarget() == player:getShip(),
    }
end

---@type PlayerController|nil
local currentPlayer = nil
local subscribed = false

--- Empties every feed, the sensor too.
function HudFeeds:clear()
    self.flight, self.ship, self.navigation, self.view, self.sensor = nil, nil, nil, nil, nil
    lastRot.ship = nil
end

--- The player whose ship the feeds follow; nil stops the refresh and empties
--- them. The first player starts the refresh: subscribed once to PreRender and
--- never unsubscribed, because an event the bus has already queued for a
--- removed subscription would call a handler that is gone. Without a player
--- the handler returns at once.
---@param player PlayerController|nil
function HudFeeds:setPlayer(player)
    currentPlayer = player
    if not player then
        self:clear()
        return
    end
    if not subscribed then
        subscribed = true
        EventBus:subscribe(Event.PreRender, self, function(feeds, data)
            if currentPlayer then feeds:update(currentPlayer, data:deltaTime()) end
        end)
    end
end

--- Refreshes every feed but the sensor from the player's ship: flight,
--- navigation and view together, ship while it has meshes. Without a ship it
--- empties every feed, as `clear` does.
---@param player PlayerController
---@param dt number simulated seconds since the last refresh (0 while paused)
function HudFeeds:update(player, dt)
    local ship = player:getShip()
    local rbCmp = ship and ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then
        self:clear()
        return
    end
    local pos = rb:getPos()
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local travelCap = GravityWellSystem:getMaxDriveSpeedAt(pos, profile)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local driveState = drive and drive:getState() or "idle"
    self.flight = flightOf(ship, profile.maxSpeed, driveState)
    self.ship = shipOf(ship, rb, dt)
    self.navigation = navigationOf(player, ship, pos, drive, driveState, travelCap)
    self.view = viewOf(player)
end

--- Refreshes the sensor feed from the ship's sensor: nil without a sensor, or
--- without a rigid body to point it. Call it right after the sensor system has
--- updated.
---@param ship Entity|nil
function HudFeeds:updateSensor(ship)
    local sensor = ship and ship:get(SensorComponents.Sensor)
    local body = sensor and ship:get(PhysicsComponents.RigidBody)
    if not (body and body:getRigidBody()) then
        self.sensor = nil
        return
    end
    self.sensor = SensorPicture.build(sensor, body:getForward(), body:getRight(), body:getUp())
end

return HudFeeds

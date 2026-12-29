-- HUD feeds: what the player's ship knows, as plain tables, refreshed once a
-- frame. HUD elements draw from these tables and nothing else: the HUD reads
-- the ECS here and nowhere else, so an element can show the data its own way
-- but never more of it than the feed holds.
--
-- The feeds, each a fresh table per refresh (read-only for everyone else):
--   flight      speed and the ranges of the speed tape
--   ship        hull, shield, the meshes for the hologram, the turn rate
--   navigation  travel drive, gravity zone, autopilot and its route, docking
--   view        camera mode, whether the player flies the ship, whether the camera is on it, whether marks have names
--   sensor      the sensor picture
--   places      the known stars, planets, moons, stations and gates, with where they are (HudPlaces)
--   aim         the flight's cursor, the weapons' aim, the target and its leads (PlayerAim)
--   fleet       the player's groups, how many ships each, what they do, and the fleet's latest line
--               (PlayerFleet:feed), refreshed every `FLEET_PERIOD` seconds; nil without ships here
--   weapons     the weapons' capacitor charge, how long a running cloak lasts on it, and the weapon groups
--               with the picked one
--               (PlayerWeaponGroups:feed); whether they fire is the aim feed's
--   comms       the radio's latest calls (RadioSystem), as many as the Radio setting shows
--   action      what the player can do now or is doing, one thing at a time (PlayerActions)
--   missiles    the guided missiles homing on the ship: how many, and how soon the nearest hits
-- A feed is nil while there is nothing to show (no ship; no meshes; no sensor).
--
-- Once `setPlayer` has a player, every feed refreshes each frame before
-- rendering (PreRender), after every simulation stage, so the feeds hold the
-- state the frame renders; the sensor system updates after the simulation
-- step (PostSim), so the sensor's picture never lags it. They are game data:
-- they refresh whether or not any HUD is on screen, and menus or screens over
-- the HUD don't stop them. While the game is paused the time step is 0.
--
-- Events: what just happened, each with the time it last happened, on the
-- feeds' clock (`time`: simulated seconds; it stands still while the game is
-- paused). `since(name)` is how long ago, `math.huge` if it hasn't happened.
-- An event that lasts (a scan, the travel drive at work) happens again at
-- every refresh while it lasts.
--   hit      the shield, the armor or the hull dropped
--   speed    the speed moved by a step (`SPEED_STEP` of the top speed): again
--            and again while it keeps changing
--   drive    the travel drive charges, travels or slows down, or the
--            autopilot flies; and once more as either stops
--   zone     the ship entered another gravity zone
--   camera   the camera mode changed
--   contact  the sensor hears something it didn't
--   tier     the sensor knows something better (a tier from 2 up it hadn't had)
--   target   a new target
--   scan     the sensor scans
--   pulse    the sensor sent a pulse
--   mode     the HUD's mode changed (noted from outside, with `note`)
--   fire     the trigger is held on the ship's weapons
--   missile  a guided missile homes on the ship
--   group    another weapon group was picked
--   fleet    the fleet answered an order, an order ended, or what a group does changed
-- A value seen for the first time (a new ship, the first refresh) is no event,
-- except in the sensor's picture: what it hears, knows and targets is news
-- the first time too (a first pulse age is not).

local Registry            = require("Core.ECS.Registry")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local CloakSystem         = require("Modules.Constructs.Systems.CloakSystem")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local DockingSystem       = require("Modules.Docking.Systems.DockingSystem")
local TravelDriveSystem   = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local SensorComponents    = require("Modules.Sensors.Components")
local RenderComp          = require("Modules.Rendering.Components").Render
local SensorKinds         = require("Modules.Sensors.SensorKinds")
local FleetContacts       = require("Modules.Sensors.FleetContacts")
local SensorPicture       = require("Modules.Sensors.SensorPicture")
local PlayerAim           = require("Modules.Player.Managers.PlayerAim")
local FlightPointer       = require("Modules.Player.Managers.FlightPointer")
local PlayerWeaponGroups  = require("Modules.Player.Managers.PlayerWeaponGroups")
local RadioSystem         = require("Modules.Comms.Systems.RadioSystem")
local ShipBrief           = require("Modules.Player.Managers.ShipBrief")
local HudPlaces           = require("Modules.UI.HudPlaces")
local ScanReads           = require("Modules.Sensors.Managers.ScanReads")
local MarketplaceSystem   = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectileSystem    = require("Modules.Constructs.Systems.ProjectileSystem")
local SimClock            = require("Shared.Helpers.SimClock")

---@class HudFlightFeed
---@field speed number game units per second
---@field maxSpeed number top speed without boost
---@field boostSpeed number top speed at full boost
---@field travelSpeed number the speed the travel drive heads for here (its throttle, within its cap here)
---@field travel boolean the travel drive is active or slowing down
---@field setSpeed number|nil the speed the ship holds, below zero backwards (nil: it holds none)

---@class HudShipFeed
---@field meshes Mesh[] the ship's meshes, for its hologram
---@field shield number 0 to 1 (0 without a shield)
---@field armor number 0 to 1 (0 without armor)
---@field hull number 0 to 1
---@field turn number[] how fast it turns about its own x, y and z axes, radians per second

---@class HudNavigationFeed
---@field driveState string the travel drive: "idle", "charging", "active" or "decelerating"
---@field driveCharge number how full the travel drive is, 0 to 1: how far it has charged, and what hits left of it
---@field zoneType integer the gravity zone the ship is in (`Enums.GravityWellZone`)
---@field travelCap number the cap that the bodies near and a station ahead put on the travel drive's multiplier here
---@field driveThrottle number the travel drive's throttle the player set, 0 to 1
---@field throttleChangedAt number when the player last changed it (`Engine:getTime`)
---@field driveOffIn number|nil how far a running drive still goes before what is ahead stops it, once that is near
---@field driveOffByRocks boolean|nil what stops it is a dense field of rocks, not a station
---@field amongRocks boolean|nil the ship is in such a field, where no drive runs
---@field drivePaced boolean a slower ship of the wing sets the speed the drive heads for
---@field driveRefusedAt number when the player last asked for the drive too near a station (`Engine:getTime`)
---@field autopilot boolean the autopilot flies the ship
---@field autopilotTarget string what it flies to: the target entity's name, or "Position"
---@field autopilotPlanning boolean it is still planning the route
---@field autopilotEta number seconds to go (0: unknown)
---@field autopilotDistance number|nil game units to the target's centre or point (nil: unknown)
---@field autopilotNext number|nil game units to the route's next corner, while more than one is left
---@field autopilotToGo integer the corners left after the next one (0 without a route)
---@field dockState string "approaching", "entering", "docked" or "leaving" while docking flies the ship; else "none"

---@class HudViewFeed
---@field cameraMode integer the camera mode
---@field cameraName string its name: "FirstPerson", "Chase", "Orbit", "Free" or "RTS"
---@field piloting boolean the player flies the ship (not a camera flying free)
---@field onShip boolean the camera is on the ship: flying it, or the orbit camera following it
---@field names boolean the marks in the view have names (Settings > Interface)
---@field pointed table<integer, boolean> the entities the free cursor names itself (`FlightPointer:named`)
---@field inWormhole boolean|nil the ship goes into its own wormhole, whose tunnel hides what the marks stand on

---@class HudAimLead
---@field kind string "projectile", "beam" or "missile"
---@field point Position where that weapon's shot meets the target
---@field weight number how far the assist pulls the aim to it now, 0 to 1
---@field inRange boolean the point is within the weapon's range
---@field count integer how many mounts carry the weapon

---@class HudAimFeed
---@field marker table|nil { x, y, kind, deadZone }: the flight's cursor in window pixels ("cursor") and the
---dead zone's radius; nil while the player doesn't steer by hand
---@field nose table { position, forward }: the ship's place and where its nose points
---@field free boolean the cursor is free of the steering (`FlightPointer`): no marker, the nose shows
---@field armed boolean the ship carries weapons
---@field firing boolean the trigger is held
---@field guns Position|nil where the guns point now, converged
---@field strength number the Aim Assist setting, 0 (off) to 1 (full)
---@field cone number its cone, radians round the aim ray
---@field target table|nil { id, name, position, radius, distance, hull, shield, picked, assisted, sizeClass }
---@field leads HudAimLead[] one per kind of weapon on the ship, the most mounts first
---@field lock table|nil a missile launcher's lock: { progress 0..1, locked }
---@field mining table|nil the hand-fired mining laser while it is on: { direction, reach, lasing, onVein }

---@class HudWeaponsFeed
---@field charge number|nil the capacitor's charge, 0 to 1; nil without a capacitor
---@field cloakLeft number|nil seconds the charge lasts the cloak that runs; nil while none does
---@field groups HudWeaponGroup[] the weapon groups, in their order (none before they are known)
---@field picked integer the picked group's number

---@class HudCommsCall
---@field id integer counts up
---@field name string who speaks
---@field text string
---@field age number seconds since it was said
---@field stance Stance the speaker's, to the player
---@field distance number|nil how far off a distress call came from, game units; nil for other calls

---@class HudMissilesFeed
---@field count integer the guided missiles closing in on the ship that still steer
---@field impact number seconds until the nearest reaches it at the speed it closes in (`math.huge` while
---  none closes in)

---@class HudFeeds
---@field flight HudFlightFeed|nil
---@field ship HudShipFeed|nil
---@field navigation HudNavigationFeed|nil
---@field view HudViewFeed|nil
---@field sensor SensorPictureData|nil
---@field places HudKnownPlace[]|nil
---@field aim HudAimFeed|nil
---@field fleet table|nil { groups = { { n, count, doing } }, ack = string|nil, ackAge = number }
---@field weapons HudWeaponsFeed|nil nil without a capacitor and weapon groups
---@field comms HudCommsCall[]|nil oldest first; nil while nobody has spoken lately
---@field action HudActionFeed|nil nil while there is nothing to do or to tell
---@field missiles HudMissilesFeed|nil nil while no missile homes on the ship
---@field time number the feeds' clock: simulated seconds of refreshes
---@field events table<string, number> each event's last time on the clock
local HudFeeds = { time = 0, events = {} }

---@class HudFeedsBefore the feeds a refresh earlier (all nil for a new ship)
---@field flight HudFlightFeed|nil
---@field ship HudShipFeed|nil
---@field navigation HudNavigationFeed|nil
---@field view HudViewFeed|nil

-- A speed event each time the speed has moved this fraction of the top speed
HudFeeds.SPEED_STEP = 0.02
-- The fleet feed walks the player's ships: twice a second is enough for a strip of text.
HudFeeds.FLEET_PERIOD = 0.5
--- How long the radio's feed keeps a call, seconds, and how many at most.
HudFeeds.COMMS_S, HudFeeds.COMMS_MAX = 10, 3
local fleetLeft, fleetSeen = 0, nil

---@param ship Entity
---@param profile FlightProfile the ship's
---@param driveState string
---@param setSpeed number|nil the share of the top speed the ship holds
---@return HudFlightFeed
local function flightOf(ship, profile, driveState, setSpeed)
    local maxSpeed = profile.maxSpeed
    return {
        speed = ShipFlightSystem:getSpeed(ship),
        maxSpeed = maxSpeed,
        boostSpeed = maxSpeed * (1 + profile.boostGain), -- with linear drag the top speed scales with the thrust
        travelSpeed = maxSpeed * TravelDriveSystem:targetMultOf(ship),
        travel = driveState == "active" or driveState == "decelerating",
        setSpeed = setSpeed and setSpeed * maxSpeed,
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
        armor = defense and defense:getMaxArmor() > 0 and defense:getArmor() / defense:getMaxArmor() or 0,
        hull = health and health:getCurrentHealth() / math.max(1e-6, health:getMaxHealth()) or 1,
        turn = turnOf(ship, rb, dt),
    }
end

-- `AutoPilotSystem:getRoute`'s table, refilled at each refresh; only distances leave it.
local route = {}

-- The docking's phases as the navigation feed names them. A failed docking lets the ship go.
-- A running drive's bar tells of a station ahead this many seconds before it stops the drive, at the ship's speed.
-- Its braking toward the station begins a little later.
local STATION_NEAR_S = 10

local DOCK_STATES = {
    [Enums.DockingPhase.Approaching] = "approaching",
    [Enums.DockingPhase.Entering] = "entering",
    [Enums.DockingPhase.Docked] = "docked",
    [Enums.DockingPhase.Leaving] = "leaving",
}

---How far a running drive still goes before a station or a field of rocks ahead stops it; nil while none does within
---`STATION_NEAR_S` at the ship's speed.
---@param rb RigidBody
---@param profile FlightProfile
---@param driveState string
---@return number|nil distance
---@return boolean isRocks Whether it is rocks
local function driveOffIn(rb, profile, driveState)
    if driveState ~= "active" then return nil, false end
    local distance, isRocks = GravityWellSystem:distanceToStation(rb:getPos(), rb:getRot():getForward(),
        FlightProfileHelper.stationGap(profile, rb:getBoundingRadius()))
    return distance < rb:getSpeed() * STATION_NEAR_S and distance or nil, isRocks
end

---Whether a slower ship of the wing sets the speed a running drive heads for, not a body near, a station ahead or the
---throttle.
---@param drive table|nil the ship's TravelDrive component
---@param profile FlightProfile
---@param travelSpeed number the speed it heads for
---@return boolean
local function pacedByWing(drive, profile, travelSpeed)
    local pace = drive and drive:getPace()
    if not pace or pace >= 0.99 * FlightProfileHelper.driveOpenCap(profile) * profile.maxSpeed then return false end
    return travelSpeed >= 0.99 * pace
end

---@param player PlayerController
---@param ship Entity its ship
---@param pos Position the ship's
---@param drive table|nil the ship's TravelDrive component
---@param driveState string
---@param travelCap number
---@return HudNavigationFeed
local function navigationOf(player, ship, pos, drive, driveState, travelCap)
    local charge = 0
    if driveState == "charging" or driveState == "active" then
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
        driveRefusedAt = player:getDriveRefusedAt(),
        autopilot = AutoPilotSystem:isActive(ship),
        autopilotTarget = "",
        autopilotPlanning = false,
        autopilotEta = 0,
        autopilotDistance = nil,
        autopilotNext = nil,
        autopilotToGo = 0,
        dockState = DOCK_STATES[DockingSystem:phaseOf(ship)] or "none",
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
        names = GameState.ui.showIndicatorNames,
        pointed = FlightPointer:named(player),
        inWormhole = require("Modules.Travel.Systems.WormholeDriveSystem"):isGoingIn(player:getShip()),
    }
end

---@param player PlayerController
---@param rb RigidBody the ship's
---@return HudAimFeed
local function aimOf(player, rb)
    local aim = PlayerAim:feedNow() or {}
    local x, y, kind = player:aimMarker()
    local pos = rb:getPos()
    return {
        marker = x and { x = x, y = y, kind = kind, deadZone = kind == "cursor" and player:aimDeadZoneRadius() or 0 },
        nose = { position = Position(pos.x, pos.y, pos.z), forward = rb:getRot():getForward() },
        free = player:isCursorFree(),
        armed = aim.armed == true, firing = aim.firing == true, guns = aim.guns,
        strength = aim.strength or 0, cone = aim.cone or 0,
        target = aim.target, leads = aim.leads or {}, lock = aim.lock, mining = aim.mining,
    }
end

---@param ship Entity
---@return HudWeaponsFeed|nil
local function weaponsOf(ship)
    local capacitor = ship:get(ConstructComponents.WeaponCapacitor)
    local charge = capacitor and capacitor:getChargeShare()
    local groups = PlayerWeaponGroups.ship == ship and PlayerWeaponGroups:feed()
    if not charge and not groups then return nil end
    return {
        charge = charge,
        cloakLeft = CloakSystem:of(ship.id) and CloakSystem:secondsLeft(ship) or nil,
        groups = groups and groups.groups or {}, picked = groups and groups.picked or 1,
    }
end

--- The guided shots in flight that threaten `ship` (`ProjectileSystem:homingOn`): those that still
--- steer and close in on it. How many, and how soon the nearest hits; nil when none does.
---@param ship Entity
---@param rb RigidBody
---@return HudMissilesFeed|nil
local function missilesOf(ship, rb)
    local count, impact = 0, math.huge
    local pos, vel = rb:getPos(), rb:getVelocity()
    for record in pairs(ProjectileSystem:homingOn(ship.id)) do
        if ProjectileSystem:steers(record) then
            local p, v = record.pos, record.component.velocity
            local dx, dy, dz = pos.x - p.x, pos.y - p.y, pos.z - p.z
            local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
            local closing = distance > 0
                and ((v.x - vel.x) * dx + (v.y - vel.y) * dy + (v.z - vel.z) * dz) / distance or 0
            if closing > 0 then
                count = count + 1
                impact = math.min(impact, distance / closing)
            end
        end
    end
    if count == 0 then return nil end
    return { count = count, impact = impact }
end

---@type PlayerController|nil
local currentPlayer = nil
local subscribed = false

-- What the events compare with: the ship the feeds follow, the speed at the
-- last speed event, the sensor's target and the age of its last pulse; per
-- sensor object, the tier it was heard at and the best tier known (weak keys:
-- objects come and go).
local seen = {}
local heardAt = setmetatable({}, { __mode = "k" })
local knownAt = setmetatable({}, { __mode = "k" })

local function happened(feeds, name) feeds.events[name] = feeds.time end

---@param nav HudNavigationFeed|nil
local function driveBusy(nav)
    return nav ~= nil and (nav.driveState ~= "idle" or nav.autopilot)
end

-- Who flies the ships the player had as identified targets, and what they did when last seen, by their sensor
-- object; and seconds of the feeds' clock between two looks at a target.
local briefs, BRIEF_PERIOD = setmetatable({}, { __mode = "k" }), 0.5
-- What their scans read, in lines, by sensor object too, as old at the most.
local contents = setmetatable({}, { __mode = "k" })

local function forgetSensor()
    seen.target, seen.pulseAge = nil, nil
    for o in pairs(briefs) do briefs[o] = nil end
    for o in pairs(contents) do contents[o] = nil end
    for o in pairs(heardAt) do heardAt[o] = nil end
    for o in pairs(knownAt) do knownAt[o] = nil end
end

--- Empties every feed, the sensor too, and forgets every event.
function HudFeeds:clear()
    self.flight, self.ship, self.navigation, self.view, self.sensor = nil, nil, nil, nil, nil
    self.aim, self.fleet, self.weapons, self.missiles, self.places, self.comms = nil, nil, nil, nil, nil, nil
    self.action = nil
    HudPlaces:clear()
    fleetLeft, fleetSeen = 0, nil
    self.events = {}
    lastRot.ship = nil
    seen.ship, seen.speed, seen.picked, seen.call = nil, nil, nil, nil
    forgetSensor()
end

--- Seconds on the feeds' clock since event `name` last happened; `math.huge`
--- if it hasn't.
---@param name string
---@return number
function HudFeeds:since(name)
    local at = self.events[name]
    return at and self.time - at or math.huge
end

--- Notes event `name` now, for news the feeds don't see themselves: the HUD's
--- mode changing (`mode`).
---@param name string
function HudFeeds:note(name)
    happened(self, name)
end

-- A hit: the shield, the armor or the hull went down since the last refresh.
---@param ship HudShipFeed|nil
---@param shipWas HudShipFeed|nil
local function noteHit(feeds, ship, shipWas)
    if not (ship and shipWas) then return end
    if ship.shield < shipWas.shield - 1e-4 or ship.armor < shipWas.armor - 1e-4
        or ship.hull < shipWas.hull - 1e-4 then
        happened(feeds, "hit")
    end
end

-- A speed event each time the speed has moved SPEED_STEP of the top speed
-- since the last one; a new flight feed starts counting from its speed.
---@param flight HudFlightFeed|nil
---@param flightWas HudFlightFeed|nil
local function noteSpeed(feeds, flight, flightWas)
    if not flight then return end
    if seen.speed == nil or not flightWas then seen.speed = flight.speed end
    if math.abs(flight.speed - seen.speed) > feeds.SPEED_STEP * flight.maxSpeed then
        seen.speed = flight.speed
        happened(feeds, "speed")
    end
end

-- A drive event while the drive or the autopilot is busy (or was, a refresh
-- ago) and when the drive is refused, a zone event when the zone type changed.
---@param nav HudNavigationFeed|nil
---@param navWas HudNavigationFeed|nil
local function noteNavigation(feeds, nav, navWas)
    if driveBusy(nav) or driveBusy(navWas) then happened(feeds, "drive") end
    if nav and navWas and nav.driveRefusedAt ~= navWas.driveRefusedAt then happened(feeds, "drive") end
    if nav and navWas and nav.zoneType ~= navWas.zoneType then happened(feeds, "zone") end
end

--- Notes the events in the feeds just refreshed (flight, ship, navigation,
--- view) against `before`: the same feeds a refresh earlier, empty for a new
--- ship. `update` calls it after each refresh.
---@param before HudFeedsBefore
function HudFeeds:noteEvents(before)
    noteHit(self, self.ship, before.ship)
    noteSpeed(self, self.flight, before.flight)
    noteNavigation(self, self.navigation, before.navigation)
    local view, viewWas = self.view, before.view
    if view and viewWas and view.cameraMode ~= viewWas.cameraMode then happened(self, "camera") end
end

-- Notes what is new of a contact: heard, or known better. Of a natural body
-- neither is news.
local function noteContact(self, c)
    local o, tier, known = c.object, SensorPicture.tierNow(c), math.max(c.known, c.shared or 0)
    if not SensorKinds[o.kind].natural then
        if tier >= 1 and (heardAt[o] or 0) == 0 then happened(self, "contact") end
        if known >= 2 and known > (knownAt[o] or 0) then happened(self, "tier") end
    end
    heardAt[o], knownAt[o] = tier, known
end

--- Notes the sensor's events in `picture`, the sensor feed just refreshed.
--- `updateSensor` calls it after each refresh.
---@param picture SensorPictureData
function HudFeeds:noteSensorEvents(picture)
    for _, c in ipairs(picture.objects) do noteContact(self, c) end
    -- A new target is news, heard or not: its entity, else its object
    local target = picture.targetId or (picture.target and picture.target.contact.object)
    if target and target ~= seen.target then happened(self, "target") end
    seen.target = target
    if picture.scanning then happened(self, "scan") end
    if seen.pulseAge and picture.pulseAge < seen.pulseAge then happened(self, "pulse") end
    seen.pulseAge = picture.pulseAge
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

--- Refreshes every feed from the player's ship: flight, navigation and view
--- together, ship while it has meshes, the fleet every `FLEET_PERIOD` seconds,
--- the sensor while it has one; moves the clock on and notes the events.
--- Without a ship it empties every feed, as `clear` does.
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
    local before = {}
    if seen.ship == ship then
        before.flight, before.ship, before.navigation, before.view = self.flight, self.ship, self.navigation, self.view
    end
    seen.ship = ship
    self.time = self.time + dt

    local pos = rb:getPos()
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local travelCap = GravityWellSystem:getMaxDriveSpeedAt(pos, profile, rb:getRot():getForward(),
        FlightProfileHelper.stationGap(profile, rb:getBoundingRadius()))
    local drive = ship:get(ConstructComponents.TravelDrive)
    local driveState = drive and drive:getState() or "idle"
    -- On the way into the ship's own wormhole it only gives it its gas: the action line tells of that.
    if (driveState == "charging" or driveState == "active") and drive:isReserved() then driveState = "idle" end
    self.flight = flightOf(ship, profile, driveState, player:getSetSpeed())
    self.ship = shipOf(ship, rb, dt)
    self.navigation = navigationOf(player, ship, pos, drive, driveState, travelCap)
    self.navigation.driveOffIn, self.navigation.driveOffByRocks = driveOffIn(rb, profile, driveState)
    self.navigation.amongRocks = GravityWellSystem:rocksAt(rb:getPos()) ~= nil
    self.navigation.drivePaced = pacedByWing(drive, profile, self.flight.travelSpeed)
    self.view = viewOf(player)
    self.aim = aimOf(player, rb)
    self.weapons = weaponsOf(ship)
    self.action = require("Modules.Player.Managers.PlayerActions"):current(ship)
    self.missiles = missilesOf(ship, rb)
    self:updateComms()
    if self.aim.firing and self.aim.armed then happened(self, "fire") end
    if self.missiles then happened(self, "missile") end
    local picked = self.weapons and #self.weapons.groups > 0 and self.weapons.picked or nil
    if picked and seen.picked and picked ~= seen.picked and before.view then happened(self, "group") end
    seen.picked = picked
    self:noteEvents(before)
    self:updateFleet(dt)
    self:updateSensor(ship)
    self.places = HudPlaces:refresh(pos, self.sensor, dt)
end

--- Refreshes the radio's feed, the calls of the last `COMMS_S` seconds that the Radio setting
--- (`GameState.ui.hudRadio`) shows, `COMMS_MAX` at most, and notes `radio` with a new one.
function HudFeeds:updateComms()
    self.comms = nil
    local setting, now, calls = GameState.ui.hudRadio, SimClock:now(), RadioSystem.calls
    if setting == "off" then return end
    local shown = {}
    for i = #calls, 1, -1 do
        local call = calls[i]
        local age = now - call.at
        if age >= HudFeeds.COMMS_S or #shown >= HudFeeds.COMMS_MAX then break end
        if setting ~= "important" or call.priority >= 2 then
            table.insert(shown, 1, { id = call.id, name = call.name, text = call.text, age = age, stance = call.stance,
                distance = call.channel == "distress" and call.distance or nil })
        end
    end
    local newest = shown[#shown]
    if not newest then return end
    if newest.id ~= seen.call then happened(self, "radio") end
    seen.call = newest.id
    self.comms = shown
end

--- Refreshes the fleet feed every `FLEET_PERIOD` seconds (`PlayerFleet:feed`), and notes `fleet` when
--- what a group does changes. `fleetDue` set refreshes it at the next refresh (the fleet just spoke).
---@param dt number
function HudFeeds:updateFleet(dt)
    fleetLeft = fleetLeft - dt
    if fleetLeft > 0 and not self.fleetDue then return end
    self.fleetDue = false
    fleetLeft = HudFeeds.FLEET_PERIOD
    local fleet = require("Modules.Player.Managers.PlayerFleet"):feed(self.time)
    self.fleet = fleet
    local parts = {}
    for _, g in ipairs(fleet and fleet.groups or {}) do parts[#parts + 1] = g.n .. ":" .. g.count .. ":" .. g.doing end
    local sig = table.concat(parts, "|")
    if fleetSeen ~= nil and sig ~= fleetSeen then happened(self, "fleet") end
    fleetSeen = sig
end

--- Puts who flies the target and what it does (`ShipBrief`) in its scan (`brief`): looked up while the
--- sensor identifies it, and as last seen once it doesn't. One known by a scan before the feeds saw it
--- identified (in a loaded game) tells who flies it, not what it does.
---@param target SensorTargetScan
---@param ship Entity the player's
function HudFeeds:briefTarget(target, ship)
    local contact, o = target.contact, target.contact.object
    local known = briefs[o]
    local identified = contact.reading.tier >= 3 or (contact.reading.tier >= 1 and target.read >= 3)
    local due = not known or not contact.stale and self.time - known.at >= BRIEF_PERIOD
    if identified and due and o.entity and Registry:hasEntity(o.entity) then
        known = { at = self.time, words = ShipBrief.of(o.entity, ship) }
        if contact.stale and known.words then known.words.work = nil end
        briefs[o] = known
    end
    target.brief = known and known.words
end

--- Puts what the player's scans read of the target's cargo and log in its scan (`contents`).
---@param target SensorTargetScan
function HudFeeds:readTarget(target)
    local o = target.contact.object
    if target.read < ScanReads.Full or not o.entity then return end
    local held = contents[o]
    if not held or self.time - held.at >= BRIEF_PERIOD then
        local read = ScanReads.known(o.entity)
        held = { at = self.time, lines = read and ScanReads.lines(read, MarketplaceSystem:now()) }
        contents[o] = held
    end
    target.contents = held.lines
end

-- The contacts of the sensor feed's picture, written into again by the next.
local keptContacts = {}

--- Refreshes the sensor feed from the ship's sensor and what the player's other
--- ships tell of (`FleetContacts`), and notes its events: nil
--- without a sensor, or without a rigid body to point it. `update` calls it
--- after the other feeds.
---@param ship Entity|nil
function HudFeeds:updateSensor(ship)
    local sensor = ship and ship:get(SensorComponents.Sensor)
    local body = sensor and ship:get(PhysicsComponents.RigidBody)
    if not (body and body:getRigidBody()) then
        self.sensor = nil
        forgetSensor()
        return
    end
    self.sensor = SensorPicture.build(sensor, body:getForward(), body:getRight(), body:getUp(), keptContacts)
    SensorPicture.addShared(self.sensor, FleetContacts:heardFrom(body:getRigidBody():getPos()), keptContacts)
    local cloak = CloakSystem:of(ship.id)
    self.sensor.foundWithin = cloak and ScaleConfig:toRealMeters(cloak.foundWithin, "starSystem")
    if self.sensor.target then
        self:briefTarget(self.sensor.target, ship)
        self:readTarget(self.sensor.target)
    end
    self:noteSensorEvents(self.sensor)
end

return HudFeeds

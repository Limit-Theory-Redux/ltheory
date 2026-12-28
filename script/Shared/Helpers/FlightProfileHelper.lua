---Applies a flight profile to a rigid body.
---@class FlightProfileHelper
local FlightProfileHelper = {}

---Set the body's mass, drag and soft-CCD distance from the profile. The body is frictionless
---and never sleeps, because thrust is the only thing that moves a ship.
---@param profile FlightProfile
---@param rb RigidBody
function FlightProfileHelper.applyToRigidBody(profile, rb)
    -- With a box's inertia about its own axes: a hull's shape can give an inertia whose axes are off
    -- the body's, and its pitch and yaw would roll it too (the controller turns each axis alone).
    rb:setMassAxisAligned(profile.mass)
    rb:setDrag(profile.linearDrag, profile.angularDrag)
    rb:setFriction(0)
    rb:setSleepThreshold(0, 0)
    rb:setSoftCcdPrediction(Config.game.physics.softCcdDistance(profile.maxSpeed))
end

---The thrust along the nose an autopilot may count on both ways: it brakes with what it speeds up with, so
---the weaker of the engines' and the thrusters'.
---@param profile FlightProfile
---@return number Force in gameunits
function FlightProfileHelper.steeredThrust(profile)
    return (math.min(profile.thrustForward, profile.thrustReverse))
end

---The travel drive's multiplier in open space, of the ship's top speed: the drive's cap of the profile's
---`driveSpeed`.
---@param profile FlightProfile
---@return number
function FlightProfileHelper.driveOpenCap(profile)
    return Config.game.travelDrive.maxSpeedByZone[Enums.GravityWellZone.OpenSpace]
        * profile.driveSpeed / profile.maxSpeed
end

---How far from a station's hull a ship's travel drive stops and can't be charged: what the ship flies in
---`travelDrive.stationStretchS` at its top speed, from its own hull.
---@param profile FlightProfile
---@param shipRadius gameunit The ship's bounding radius, 0 without a hull
---@return gameunit
function FlightProfileHelper.stationGap(profile, shipRadius)
    return Config.game.travelDrive.stationStretchS * profile.maxSpeed + shipRadius
end

return FlightProfileHelper

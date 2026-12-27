-- Moves a ship away from the stations that keep its travel drive off, for a test that uses the drive.

local PhysicsComponents = require("Modules.Physics.Components")
local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local ScaleConfig       = require("Config.Gen.UniverseScaleConfig")

-- How far it moves at a time, in metres.
local STEP_M = 1000

---Moves `ship` straight on, the way its nose points, until no station is too near for its drive.
---@param ship Entity
return function(ship)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local forward, step = body:getRot():getForward(), ScaleConfig:toGameUnits(STEP_M, "starSystem")
    GravityWellSystem:refreshStations()
    while TravelDriveSystem:isStationNear(ship) do
        local p = body:getPos()
        body:setPos(Position(p.x + forward.x * step, p.y + forward.y * step, p.z + forward.z * step))
    end
end

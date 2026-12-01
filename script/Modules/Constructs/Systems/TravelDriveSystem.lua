local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local JumpEvents          = require("Shared.Helpers.JumpEvents")
local WeatherSystem       = require("Modules.Weather.Systems.WeatherSystem")

-- A decelerating drive goes idle once its multiplier falls to this.
local IDLE_MULT = 1.1

--- Travel Drive System — provides high-speed interplanetary travel.
--- Operates on every ship with a TravelDriveComponent; the drive is requested through
--- the ship's ControlInputComponent and the system reads no input device.
---
--- States: Idle -> Charging -> Active -> Decelerating -> Idle
--- Each change that matters to the eye is reported to `JumpEvents`: the spool-up (idle -> charging),
--- the jump out (charging -> active), the arrival (active -> decelerating) and a cancelled charge.
---@class TravelDriveSystem
local TravelDriveSystem = {}

--- Take the ship's pending drive request and apply it to the drive state.
---@param drive TravelDriveComponent
---@param input ControlInputComponent
---@return JumpEventKind|nil moment what the request started, if anything
local function consumeRequest(drive, input)
    local request = input:getDriveRequest()
    if request == Enums.TravelDriveRequest.None then return nil end
    input:setDriveRequest(Enums.TravelDriveRequest.None)

    local state = drive:getState()
    if request == Enums.TravelDriveRequest.Engage then
        if state == "idle" then
            drive:setState("charging")
            drive:setChargeTime(0)
            return JumpEvents.Spool
        end
    elseif state == "active" or state == "charging" then
        drive:setState("decelerating")
        return state == "active" and JumpEvents.Arrive or JumpEvents.Abort
    end
    return nil
end

--- The drive multiplier to approach while active: the zone cap at the ship's position, lowered by a
--- storm there (`WeatherSystem`) and by the ship's cap.
---@param input ControlInputComponent|nil
---@param rb RigidBody
---@return number
local function targetMult(input, rb)
    local pos = rb:getPos()
    local target = math.max(1.0, GravityWellSystem:getMaxDriveSpeedAt(pos) * WeatherSystem:driveCapAt(pos))
    local cap = input and input:getDriveSpeedCap()
    if cap then
        target = math.min(target, math.max(1.0, cap))
    end
    return target
end

--- Advance one ship's drive.
---@param dt number
---@param drive TravelDriveComponent
---@param input ControlInputComponent|nil
---@param rb RigidBody
---@param profile FlightProfile
---@return JumpEventKind|nil moment the moment the drive passed this step, if any
local function updateDrive(dt, drive, input, rb, profile)
    local cfg = Config.game.travelDrive

    local moment = input and consumeRequest(drive, input) or nil

    local state = drive:getState()
    local currentMult = drive:getCurrentMult()

    if state == "idle" then
        currentMult = math.max(1.0, currentMult - cfg.rampDownSpeed * dt)

    elseif state == "charging" then
        local chargeTime = drive:getChargeTime() + dt
        drive:setChargeTime(chargeTime)
        if chargeTime >= cfg.chargeRequired then
            drive:setState("active")
            drive:setActiveTime(0)
            moment = JumpEvents.Depart
        end
        currentMult = math.max(1.0, currentMult - cfg.rampDownSpeed * dt)

    elseif state == "active" then
        drive:setActiveTime(drive:getActiveTime() + dt)

        local target = targetMult(input, rb)
        if currentMult > target then
            -- Exponential approach, exact for any step length.
            currentMult = math.max(target, Math.EMA(currentMult, target, dt, 1.0 / cfg.rampDownSpeed))
        else
            currentMult = math.min(target, currentMult + (target - 1) * cfg.rampUpSpeed * dt)
        end

        -- Apply forward thrust, and a storm's push off the line
        local fwd = rb:getRot():getForward()
        local force = profile.thrustForward * currentMult
        rb:applyForce(fwd:scale(force))
        local px, py, pz = WeatherSystem:deflectionAt(rb:getPos(), fwd)
        if px then rb:applyForce(Vec3f(px * force, py * force, pz * force)) end

    elseif state == "decelerating" then
        local openCap = cfg.maxSpeedByZone[Enums.GravityWellZone.OpenSpace]
        currentMult = math.max(1.0, currentMult - (openCap - 1) * cfg.rampDownSpeed * dt)
        if currentMult <= IDLE_MULT then
            drive:setState("idle")
            currentMult = 1.0
        end
    end

    drive:setCurrentMult(currentMult)
    return moment
end

--- Advance the drive of every ship that has one and controls (a virtual ship, which has none, keeps
--- its drive for the estimates of its legs but isn't flown by it).
---@param dt number Delta time
function TravelDriveSystem:update(dt)
    for shipEntity, drive in Registry:iterEntities(ConstructComponents.TravelDrive) do
        local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb and shipEntity:get(ConstructComponents.ControlInput) then
            local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
            local moment = updateDrive(dt, drive, shipEntity:get(ConstructComponents.ControlInput), rb, profile)
            if moment then
                JumpEvents:report(moment, shipEntity, rb:getPos(), rb:getRot():getForward())
            end
        end
    end
end

return TravelDriveSystem

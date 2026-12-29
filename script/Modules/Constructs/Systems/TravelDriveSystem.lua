local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local JumpEvents          = require("Shared.Helpers.JumpEvents")
local WeatherSystem       = require("Modules.Weather.Systems.WeatherSystem")
local TravelDriveMath     = require("Shared.Helpers.TravelDriveMath")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local DamageEvents        = require("Shared.Helpers.DamageEvents")
local CoreComponents      = require("Modules.Core.Components")
local ShipFit             = require("Modules.Fitting.ShipFit")

-- A drive switched off above this multiplier drops the ship out with a snap; below it (the
-- autopilot's release at the end of its braking) it goes idle at once.
local SNAP_OUT_MULT = 4
-- A drop out is over once the ship is down to this many times its own top speed, or this many seconds after
-- its time. In single precision the step that takes the last off a very fast ship leaves it well above that,
-- and the next one hits it.
local DROPPED_OUT, DROP_OUT_GRACE_S = 1.1, 0.2
-- How hard a hit shakes the drive's field for the share of its charge it costs, and the seconds that takes to die down.
local SHAKE, SHAKE_S = 6, 0.45
-- How a ship a wing's drive carries is held on its slot: how fast it closes on it (1/s of the way), at most at its
-- top speed or this share of the leader's speed, and how strongly it takes on the leader's velocity (1/s).
local SLOT_CLOSE, SLOT_CLOSE_SHARE, SLOT_MATCH = 1.5, 0.01, 12

--- Travel Drive System — provides high-speed interplanetary travel.
--- Operates on every ship with a TravelDriveComponent; the drive is requested through
--- the ship's ControlInputComponent and the system reads no input device.
---
--- States: Idle -> Charging -> Active -> Decelerating -> Idle
--- Engaged, its multiplier climbs to the cap, doubling again and again in the time of the ship's flight
--- profile (`driveDoubleS`); a lower cap (a zone, the autopilot's braking law) it approaches
--- exponentially. It snaps out: switched off from above `SNAP_OUT_MULT`, it brakes the ship to its
--- normal top speed in `snapOutS`, hardest first.
--- Near a station no drive runs (`FlightProfileHelper.stationGap`): one that comes too near stops, and one
--- there doesn't begin to charge.
--- Hits knock charge out of a drive that charges or runs (`onHit`), and its reactor fills it again all the
--- time, as fast as it charges. A running drive is the slower the less charge it has, and one that is empty
--- stops.
--- A ship of a wing whose leader's drive runs is carried by it (`TravelDriveComponent:getWing`, `WingDrive`): it
--- flies at the leader's velocity, held on its slot, and stops with the leader or when hits empty its own drive.
--- Under the drive a ship's velocity follows the nose with the drive's own drag, not the ship's, so a
--- heavy ship answers its drive as a light one does. That drag goes on after the drive lets go until the
--- ship is down to its normal top speed: a ship with little drag would carry the rest past its goal.
--- Each change that matters to the eye is reported to `JumpEvents`: the spool-up (idle -> charging),
--- the jump out (charging -> active), the arrival (active -> decelerating) and a cancelled charge.
---@class TravelDriveSystem
local TravelDriveSystem = {}

--- Stops a drive that charges or runs.
---@param drive TravelDriveComponent
---@return JumpEventKind moment
local function letGo(drive)
    local running = drive:getState() == "active"
    drive:setState("decelerating")
    drive:setActiveTime(0)
    drive:setDropMult(drive:getCurrentMult())
    return running and JumpEvents.Arrive or JumpEvents.Abort
end

--- Whether a station is too near the ship for its drive.
---@param rb RigidBody
---@param profile FlightProfile
---@return boolean
local function stationNear(rb, profile)
    return GravityWellSystem:isStationNear(rb:getPos(), FlightProfileHelper.stationGap(profile, rb:getBoundingRadius()))
end

--- Take the ship's pending drive request and apply it to the drive state.
---@param drive TravelDriveComponent
---@param input ControlInputComponent
---@param rb RigidBody
---@param profile FlightProfile
---@return JumpEventKind|nil moment what the request started, if anything
local function consumeRequest(drive, input, rb, profile)
    local request = input:getDriveRequest()
    if request == Enums.TravelDriveRequest.None then return nil end
    input:setDriveRequest(Enums.TravelDriveRequest.None)

    local state = drive:getState()
    if request == Enums.TravelDriveRequest.Engage then
        if state == "idle" and not drive:isReserved() and (drive:getWing() or not stationNear(rb, profile)) then
            drive:setState("charging")
            drive:setChargeTime(0)
            return JumpEvents.Spool
        end
    elseif state == "active" or state == "charging" then
        return letGo(drive)
    end
    return nil
end

--- The drive multiplier to approach while active: the zone cap at the ship's position and on
--- its way (a station ahead counts), lowered by a storm there (`WeatherSystem`), by the pilot's throttle
--- (a share of that on a log scale, so each step of it is the same factor of speed, near a planet as in open
--- space), by the charge hits left it and by the ship's cap.
---@param drive TravelDriveComponent|nil
---@param input ControlInputComponent|nil
---@param rb RigidBody
---@param profile FlightProfile
---@return number
local function targetMult(drive, input, rb, profile)
    local pos = rb:getPos()
    local gap = FlightProfileHelper.stationGap(profile, rb:getBoundingRadius())
    local zoneMax = GravityWellSystem:getMaxDriveSpeedAt(pos, profile, rb:getRot():getForward(), gap)
    local target = math.max(1.0, zoneMax * WeatherSystem:driveCapAt(pos))
    local throttle = input and input:getDriveThrottle()
    if throttle and throttle < 1 then
        target = math.max(1.0, target ^ math.max(0, throttle))
    end
    if drive and drive:isActive() then
        target = TravelDriveMath.chargedMultiplier(target, drive:getChargeProgress())
    end
    local pace = drive and drive:getPace()
    if pace then target = math.min(target, math.max(1.0, pace / profile.maxSpeed)) end
    local cap = input and input:getDriveSpeedCap()
    if cap then
        target = math.min(target, math.max(1.0, cap))
    end
    return target
end

--- The ship's velocity less what its gravity well carries it at: the part its thrust and drag act on.
---@param rb RigidBody
---@param well GravityWellComponent|nil
---@return number vx
---@return number vy
---@return number vz
local function ownVelocity(rb, well)
    local v = rb:getVelocity()
    if not well then return v.x, v.y, v.z end
    local cx, cy, cz = well:getCarriedVelocity()
    return v.x - cx, v.y - cy, v.z - cz
end

--- Moves the ship's velocity toward (`wx`, `wy`, `wz`) with the drive's drag in place of its own: the
--- force that, with the drag the body has, ends this step where a body with the drive's drag would.
--- The body keeps its drag, which its gravity well counts on.
---@param rb RigidBody
---@param profile FlightProfile
---@param well GravityWellComponent|nil
---@param wx number
---@param wy number
---@param wz number
---@param dt number
local function follow(rb, profile, well, wx, wy, wz, dt)
    local drag, ownDrag = Config.game.travelDrive.drag, profile.linearDrag
    local vx, vy, vz = ownVelocity(rb, well)
    local mass = rb:getMass() / (1 + drag * dt)
    local push, hold = mass * drag * (1 + ownDrag * dt), mass * (drag - ownDrag)
    rb:applyForce(Vec3f(push * wx - hold * vx, push * wy - hold * vy, push * wz - hold * vz))
end

--- Goes on slowing a ship its drive has let go with the drive's drag, for the settle time left.
---@param dt number
---@param drive TravelDriveComponent
---@param rb RigidBody
---@param profile FlightProfile
---@param well GravityWellComponent|nil
local function settle(dt, drive, rb, profile, well)
    local left = drive:getSettleTime()
    if left <= 0 then return end
    drive:setSettleTime(math.max(0, left - dt))
    follow(rb, profile, well, 0, 0, 0, dt)
end

--- Brakes the ship so its speed along `dir` (its velocity less what its gravity well carries) is at
--- most `speed` at the end of this step: the force that gets there, net of what the ship's drag
--- takes off. A ship already slower is left alone. The drop out brakes the ship with it.
---@param rb RigidBody
---@param profile FlightProfile
---@param well GravityWellComponent|nil
---@param dir Vec3f Unit
---@param speed number
---@param dt number
local function brakeTo(rb, profile, well, dir, speed, dt)
    local vx, vy, vz = ownVelocity(rb, well)
    local along = vx * dir.x + vy * dir.y + vz * dir.z
    -- What the drag alone leaves of it after the step.
    local coasting = along / (1 + profile.linearDrag * dt)
    if coasting <= speed then return end
    local accel = (speed - along) / dt + profile.linearDrag * speed
    rb:applyForce(dir:scale(rb:getMass() * accel))
end

-- The solver substeps of the physics step this update is for.
local solverSubsteps = 1

--- How far a ship flown at a steady velocity gets in a step, against that velocity times the step. The solver takes
--- a body's drag off its velocity once a step, but moves it by substeps that each feel only their own part of the
--- drag, so of two ships at one velocity the one with more drag gets farther.
---@param profile FlightProfile
---@param dt number
---@return number
local function travelled(profile, dt)
    return 1 + profile.linearDrag * dt * (solverSubsteps - 1) / (2 * solverSubsteps)
end

--- Flies a ship its wing's drive carries: at the velocity the leader's drive heads for, and toward its slot.
---@param dt number
---@param drive TravelDriveComponent
---@param wing DriveWing
---@param lead TravelDriveComponent The leader's
---@param rb RigidBody
---@param profile FlightProfile
---@param well GravityWellComponent|nil
local function carried(dt, drive, wing, lead, rb, profile, well)
    local wx, wy, wz = lead:getWanted()
    local match = travelled(ConstructComponents.FlightProfile.ProfileOf(wing.lead), dt) / travelled(profile, dt)
    wx, wy, wz = wx * match, wy * match, wz * match
    drive:setCurrentMult(math.max(1.0, math.sqrt(wx * wx + wy * wy + wz * wz) / profile.maxSpeed))
    drive:setWanted(wx, wy, wz)
    local v, lv = rb:getVelocity(), wing.lead:get(PhysicsComponents.RigidBody):getRigidBody():getVelocity()
    local off = SLOT_CLOSE * math.sqrt(wing.x * wing.x + wing.y * wing.y + wing.z * wing.z)
    local most = math.max(profile.maxSpeed, SLOT_CLOSE_SHARE * lv:length())
    local close = off > most and SLOT_CLOSE * most / off or SLOT_CLOSE
    local lx, ly, lz = lv.x * match + close * wing.x, lv.y * match + close * wing.y, lv.z * match + close * wing.z
    -- (weaker in a long step, or it would overshoot; `follow` counts in the drive's drag)
    local gain = SLOT_MATCH / (1 + SLOT_MATCH * dt) / Config.game.travelDrive.drag
    follow(rb, profile, well, wx + gain * (lx - v.x), wy + gain * (ly - v.y), wz + gain * (lz - v.z), dt)
end

--- Advance one ship's drive.
---@param dt number
---@param drive TravelDriveComponent
---@param input ControlInputComponent|nil
---@param rb RigidBody
---@param profile FlightProfile
---@param well GravityWellComponent|nil
---@return JumpEventKind|nil moment the moment the drive passed this step, if any
local function updateDrive(dt, drive, input, rb, profile, well)
    local cfg = Config.game.travelDrive

    local moment = input and consumeRequest(drive, input, rb, profile) or nil

    local state = drive:getState()
    local wing = drive:getWing()
    local lead = wing and Registry:hasEntity(wing.lead) and wing.lead:get(ConstructComponents.TravelDrive)
    if wing and (state == "charging" or state == "active") then
        -- It goes where its leader's drive goes, and no farther.
        if not lead or not (lead:getState() == "charging" or lead:getState() == "active")
            or state == "active" and drive:getChargeProgress() <= 0 then
            moment = letGo(drive)
            state = drive:getState()
        end
    elseif (state == "charging" or state == "active") and stationNear(rb, profile) then
        moment = letGo(drive)
        state = drive:getState()
    elseif state == "active" and drive:getChargeProgress() <= 0 then
        moment = letGo(drive)
        state = drive:getState()
    end
    local currentMult = drive:getCurrentMult()

    if state == "idle" then
        settle(dt, drive, rb, profile, well)
        currentMult = math.max(1.0, currentMult - cfg.rampDownSpeed * dt)

    elseif state == "charging" then
        settle(dt, drive, rb, profile, well)
        local chargeTime = drive:getChargeTime() + dt
        drive:setChargeTime(math.min(chargeTime, cfg.chargeRequired))
        local waits = drive:isHeld() or wing ~= nil and lead:getState() ~= "active"
        if chargeTime >= cfg.chargeRequired and not waits then
            drive:setState("active")
            drive:setActiveTime(0)
            drive:setLostCharge(0)
            drive:setSettleTime(0)
            moment = JumpEvents.Depart
        end
        currentMult = math.max(1.0, currentMult - cfg.rampDownSpeed * dt)

    elseif state == "active" and wing then
        drive:setActiveTime(drive:getActiveTime() + dt)
        drive:setLostCharge(math.max(0, drive:getLostCharge() - dt))
        carried(dt, drive, wing, lead, rb, profile, well)
        return moment

    elseif state == "active" then
        drive:setActiveTime(drive:getActiveTime() + dt)
        drive:setLostCharge(math.max(0, drive:getLostCharge() - dt))

        local target = targetMult(drive, input, rb, profile)
        if currentMult > target then
            -- Exponential approach, exact for any step length.
            currentMult = math.max(target, Math.EMA(currentMult, target, dt, 1.0 / cfg.rampDownSpeed))
        else
            currentMult = TravelDriveMath.rise(currentMult, target,
                TravelDriveMath.climbRate(math.max(profile.driveDoubleS, select(2, drive:getPace()) or 0)), dt)
        end

        -- Along the nose, with a storm's push off the line
        local fwd = rb:getRot():getForward()
        local speed = profile.maxSpeed * currentMult
        local wx, wy, wz = fwd.x * speed, fwd.y * speed, fwd.z * speed
        local px, py, pz = WeatherSystem:deflectionAt(rb:getPos(), fwd)
        if px then wx, wy, wz = wx + px * speed, wy + py * speed, wz + pz * speed end
        drive:setWanted(wx, wy, wz)
        follow(rb, profile, well, wx, wy, wz, dt)

    elseif state == "decelerating" then
        -- The drop out: from the speed it had to the ship's own top speed, braking hardest first.
        local t = drive:getActiveTime() + dt
        drive:setActiveTime(t)
        local from = drive:getDropMult()
        local mult = TravelDriveMath.snapOutSpeed(from, 1, t, cfg.snapOutS)
        if t >= cfg.snapOutS or from <= SNAP_OUT_MULT then
            currentMult = 1.0
            local vx, vy, vz = ownVelocity(rb, well)
            local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
            local over = true
            if from > SNAP_OUT_MULT then
                -- The last of the snap: whichever way the ship still moves, it is down to its own top
                -- speed as the drive lets go.
                if speed > profile.maxSpeed then
                    brakeTo(rb, profile, well, Vec3f(vx / speed, vy / speed, vz / speed), profile.maxSpeed, dt)
                end
                over = speed <= DROPPED_OUT * profile.maxSpeed or t >= cfg.snapOutS + DROP_OUT_GRACE_S
            elseif from > 1 then
                -- (a multiplier of 1 is a charge given up: the ship's speed is its own, a boost's too)
                drive:setSettleTime(TravelDriveMath.settleTime(speed, profile.maxSpeed, cfg.drag, profile.linearDrag))
                settle(dt, drive, rb, profile, well)
            end
            if over then drive:setState("idle") end
        else
            local fwd = rb:getRot():getForward()
            brakeTo(rb, profile, well, fwd, profile.maxSpeed * mult, dt)
            currentMult = mult
        end
    end

    drive:setCurrentMult(currentMult)
    return moment
end

--- The multiplier of its top speed a ship's running drive approaches where the ship is now: the zone
--- cap lowered by the weather, the pilot's throttle and the ship's cap (1 for a ship without a body).
---@param ship Entity
---@return number
function TravelDriveSystem:targetMultOf(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 1.0 end
    return targetMult(ship:get(ConstructComponents.TravelDrive), ship:get(ConstructComponents.ControlInput), rb,
        ConstructComponents.FlightProfile.ProfileOf(ship))
end

--- Whether a station is so near the ship that its drive doesn't run or charge
--- (`FlightProfileHelper.stationGap`).
---@param ship Entity
---@return boolean
function TravelDriveSystem:isStationNear(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    return rb ~= nil and stationNear(rb, ConstructComponents.FlightProfile.ProfileOf(ship))
end

--- How far the ship has to fly straight away from the stations near it before its drive runs.
---@param ship Entity
---@return gameunit distance 0 when no station is too near (`isStationNear`)
function TravelDriveSystem:wayFromStations(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 0 end
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local gap = FlightProfileHelper.stationGap(profile, rb:getBoundingRadius())
    return GravityWellSystem:wayFromStations(rb:getPos(), gap)
end

--- The damage past its shield that empties a ship's full drive: its kind's, or the config's share of what its hull
--- and its plates take.
---@param ship Entity
---@param drive TravelDriveComponent
---@return number|nil strength Nil for a ship without a hull to damage
local function strengthOf(ship, drive)
    local strength = drive:getStrength()
    if strength then return strength end
    local health, targetable = ship:get(CoreComponents.Health), ship:get(ConstructComponents.Targetable)
    local shares = Config.game.travelDrive.hitShare
    return health and ShipFit.strengthOf(ship) * (shares[targetable and targetable:getSizeClass()] or shares.small)
end

--- The damage past its shield that empties a ship's full drive.
---@param ship Entity
---@return number|nil strength Nil for a ship without a drive or a hull
function TravelDriveSystem:strengthOf(ship)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local strength = drive and strengthOf(ship, drive)
    return strength and strength > 0 and strength or nil
end

--- A hit knocks charge out of the drive of the ship it strikes, while it charges or runs. A star's heat
--- strikes nothing.
---@param victim Entity
---@param amount number
---@param absorbed number What the shield took of it
---@param heat boolean
function TravelDriveSystem:onHit(victim, amount, absorbed, heat)
    if heat then return end
    local ship = DamageEvents:rootOf(victim)
    local drive = ship and ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState()
    if state ~= "charging" and state ~= "active" then return end
    local strength = strengthOf(ship, drive)
    if not strength or strength <= 0 then return end
    local cfg = Config.game.travelDrive
    local lost = cfg.chargeRequired
        * TravelDriveMath.chargeLost(math.max(0, amount - absorbed), absorbed, strength, cfg.shieldHitShare)
    if state == "charging" then
        drive:setChargeTime(math.max(0, drive:getChargeTime() - lost))
    else
        drive:setLostCharge(math.min(cfg.chargeRequired, drive:getLostCharge() + lost))
    end
    drive:setShake(math.min(1, drive:getShake() + SHAKE * lost / cfg.chargeRequired))
end

DamageEvents:subscribe(function(victim, _, amount, absorbed, heat)
    TravelDriveSystem:onHit(victim, amount, absorbed, heat)
end)

--- Advance one ship's drive, if it has anything to do, and tell of the moment it passed.
---@param dt number
---@param shipEntity Entity
---@param drive TravelDriveComponent
local function updateShip(dt, shipEntity, drive)
    local input = shipEntity:get(ConstructComponents.ControlInput)
    -- An idle drive at rest with nothing asked of it has nothing to do (most ships, most of the time).
    local resting = drive:getState() == "idle" and drive:getCurrentMult() <= 1.0
        and drive:getSettleTime() <= 0 and (not input or input:getDriveRequest() == Enums.TravelDriveRequest.None)
    if not input or resting then return end
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return end
    local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
    drive:setShake(drive:getState() == "idle" and 0 or drive:getShake() * math.exp(-dt / SHAKE_S))
    local moment = updateDrive(dt, drive, input, rb, profile, shipEntity:get(PhysicsComponents.GravityWell))
    if moment then
        JumpEvents:report(moment, shipEntity, rb:getPos(), rb:getRot():getForward())
    end
end

-- The ships wings carry, of this update (reused): they go after their leaders, whose velocity they take.
local carriedShips = {}

--- Advance the drive of every ship that has one and controls (a virtual ship, which has none, keeps
--- its drive for the estimates of its legs but isn't flown by it).
---@param dt number Delta time
---@param substeps integer|nil How many solver substeps the physics step after it runs (`Physics:getSolverSubsteps`), 1
---without it. Ships of a wing need it to stay on their slots.
function TravelDriveSystem:update(dt, substeps)
    solverSubsteps = substeps or 1
    GravityWellSystem:refreshStations()
    local n = 0
    local count, ships, drives = Registry:listOf(ConstructComponents.TravelDrive, ConstructComponents.ControlInput)
    for i = 1, count do
        local ship, drive = ships[i], drives[i]
        if drive:getWing() then
            n = n + 1
            carriedShips[n] = ship
        else
            updateShip(dt, ship, drive)
        end
    end
    for i = 1, n do
        local ship = carriedShips[i]
        carriedShips[i] = nil
        if Registry:hasEntity(ship) then updateShip(dt, ship, ship:get(ConstructComponents.TravelDrive)) end
    end
end

return TravelDriveSystem

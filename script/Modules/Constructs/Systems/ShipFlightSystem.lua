local PhysicsComponents    = require("Modules.Physics.Components")
local ConstructComponents  = require("Modules.Constructs.Components")
local FlightModifierHelper = require("Modules.Constructs.Systems.FlightModifierHelper")
local ModuleTraits         = require("Modules.Constructs.Systems.ModuleTraits")
local GravityWellSystem    = require("Modules.Physics.Systems.GravityWellSystem")
local ShipActions          = require("Input.ActionBindings.ShipActions")
local UserSettings         = require("Shared.UserSettings")

--- Ship flight system — direct port of Legacy ThrustController into ECS.
--- Raw input -> forces/torques each frame. Physics handles the rest.
--- Per-ship FPS aiming state stored in ShipFlightControlComponent.
---@class (exact) ShipFlightSystem
---@field _wasFocused boolean|nil
local ShipFlightSystem = {}

-- Chase steering: the cursor's offset from the screen centre, as a fraction
-- of the half-screen, is the turn rate. Within the dead zone (around the
-- centre, where the cursor rests) the ship holds its heading.
local CURSOR_DEAD_ZONE = 0.06

--- Turn rate toward the cursor (chase): the cursor's offset from the screen
--- centre, outside the dead zone, scaled by the Mouse Sensitivity setting.
--- Also the gamepad's right stick (the same bindings).
---@return number yaw
---@return number pitch
local function cursorSteering()
    local yaw = ShipActions.Yaw:get()
    local pitch = ShipActions.Pitch:get()
    local len = math.sqrt(yaw * yaw + pitch * pitch)
    if len < CURSOR_DEAD_ZONE then return 0, 0 end
    -- Rescale so the rate starts from 0 at the dead zone's edge
    local scale = (len - CURSOR_DEAD_ZONE) / (1 - CURSOR_DEAD_ZONE) / len
        * UserSettings.mouseSensitivityFactor()
    return Math.Clamp(yaw * scale, -1, 1), Math.Clamp(pitch * scale, -1, 1)
end

--- The Invert Vertical Look setting (and the config's inversions), read every
--- frame so changing it applies straight away.
---@return number yaw
---@return number pitch
---@param yaw number
---@param pitch number
local function applyInversion(yaw, pitch)
    local cfg = Config.game.shipFlight
    if cfg.invertYaw then yaw = -yaw end
    if cfg.invertPitch or GameState.input.invertPitch then pitch = -pitch end
    return yaw, pitch
end

--- Hull-size turning agility multiplier: nimble scouts/fighters turn sharply,
--- cruisers feel weighty, and capitals rotate with deliberate mass.
---@param shipEntity Entity
---@return number
local function hullTurnScale(shipEntity)
    local targetable = shipEntity and shipEntity:get(ConstructComponents.Targetable)
    local sz = targetable and targetable:getSizeClass() or "medium"
    if sz == "small" or sz == Enums.Target.SizeClass.Small then return 1.35 end
    if sz == "large" or sz == Enums.Target.SizeClass.Large then return 0.55 end
    if sz == "capital" or sz == Enums.Target.SizeClass.Capital then return 0.28 end
    return 0.95
end

--- Cargo weight penalty for the player's ship (1.0x when empty or for NPCs).
---@param shipEntity Entity
---@return number flightMult, number turnMult
local function cargoWeightScale(shipEntity)
    if Meridian and Meridian.playerShip == shipEntity then
        local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
        local targetable = shipEntity and shipEntity:get(ConstructComponents.Targetable)
        local sz = targetable and targetable:getSizeClass() or "medium"
        local w = PlayerCargo:weightPenalty(sz)
        return w.flightMult, w.turnMult
    end
    return 1.0, 1.0
end

--- How much what is fitted helps the ship turn: a module that helps it, or
--- armour plate that does not (ShipFittingSystem writes `fitTurnScale`). It
--- scales how quickly the ship reaches the rate asked for.
---@param shipEntity Entity
---@return number
local function fitTurnScale(shipEntity)
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    local _, turnMult = cargoWeightScale(shipEntity)
    return (flightCtrl and flightCtrl.fitTurnScale or 1) * turnMult
end

--- How much the ship's thrust is scaled by what is fitted: engines up,
--- plating and cargo pods down, an afterburner while it burns, or a grav-tether
--- dragging it down (ShipFittingSystem writes `fitThrustScale`; AbilitySystem the boost).
---@param shipEntity Entity
---@return number
local function thrustScale(shipEntity)
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return 1 end
    local flightMult = cargoWeightScale(shipEntity)
    local isPlayer = Meridian and Meridian.playerShip == shipEntity
    return (flightCtrl.fitThrustScale or 1)
        * FlightModifierHelper.abilitySpeedMultiplier(shipEntity)
        * ModuleTraits.thrustScale(shipEntity, isPlayer and GravityWellSystem:playerDepth() or 0)
        * flightMult
end

-- LTR_DEBUG_INPUT=1 logs what the mouse is actually telling the game, once a
-- second while the mouse is steering: the cursor's position against the
-- window's size, the movement reported this frame, the steering that came
-- out of it and the rate the ship is turning at. The numbers say which of
-- those is lying when the ship will not fly straight.
local DEBUG_INPUT = (os.getenv("LTR_DEBUG_INPUT") or "") ~= ""
local debugTimer = 0

---@param _rb RigidBody
---@param yaw number
---@param pitch number
---@param spin Vec3f|{ x: number, y: number, z: number } the ship's angular velocity, in its own axes
---@param dt number
local function logSteering(_rb, yaw, pitch, spin, dt)
    debugTimer = debugTimer + (dt or 0)
    if debugTimer < 1.0 then return end
    debugTimer = 0
    local pos = Input:mouse():position()
    local delta = Input:mouse():delta()
    Log.Info(
        "input: cursor (%.0f, %.0f) of %.0fx%.0f logical, %.0fx%.0f physical" ..
        "  ·  moved (%.1f, %.1f)  ·  steering yaw %.3f pitch %.3f" ..
        "  ·  turning (%.2f, %.2f, %.2f) rad/s  ·  scheme %s",
        pos.x, pos.y, Window:width(), Window:height(),
        Window:physicalWidth(), Window:physicalHeight(),
        delta.x, delta.y, yaw, pitch, spin.x, spin.y, spin.z,
        tostring(Config.game.shipFlight.chaseSteering))
end

--- Steer the ship toward the turn rate the input asks for.
---
--- The input asks for a *rate* (a share of `maxTurnRate`), and the ship's
--- turn rate is moved toward it directly: by `turnRateGain` of the difference
--- a second, never faster than `maxTurnAccel` (scaled by what is fitted), and
--- set on the body as an angular velocity.
---
--- It used to be done with torque, converting the acceleration wanted into a
--- torque through an *estimate* of the hull's inertia (a sphere's). The
--- physics works out the real inertia from the collider's shape, and a long
--- hull's about its roll axis is a small fraction of a sphere's: every
--- correction there landed many times too hard, overshot, and the next one
--- harder still, until the ship span at whatever the torque limit allowed
--- (with `torqueScale` up to 400). The chase camera turns with the ship's up,
--- so the whole view span with it: the "slight mouse movement and the camera
--- goes wild" bug. Setting the rate needs no inertia at all, so it cannot
--- ring, whatever the hull.
---
--- Letting go brings the ship back to straight at the same pace, which also
--- recovers from a spin a collision started.
---@param shipEntity Entity
---@param rb RigidBody
---@param pitch number -1..1
---@param yaw number -1..1
---@param roll number -1..1
---@param dt number
---@param rateScale number|nil a share of the maximum turn rate (travel drive)
local function applySteering(shipEntity, rb, pitch, yaw, roll, dt, rateScale)
    local cfg = Config.game.shipFlight
    local rot = rb:getRot()
    local hullScale = hullTurnScale(shipEntity)
    local _, cargoTurnMult = cargoWeightScale(shipEntity)
    local maxRate = (cfg.maxTurnRate or 1.8) * hullScale * cargoTurnMult * (rateScale or 1)
        * FlightModifierHelper.gaze(shipEntity)
    local rollRate = maxRate * (cfg.rollRateShare or 0.6)
    local gain = cfg.turnRateGain or 6.0
    local step = math.max(dt or 0, 1e-4)
    local accelLimit = (cfg.maxTurnAccel or 8.0) * hullScale * fitTurnScale(shipEntity) * step

    -- Where the ship is turning now, in its own axes
    local spin = rot:inverse():mulV(rb:getVelocityA())

    --- The new rate about one axis: toward the rate asked for, by the gain's
    --- share of the difference, at most the acceleration limit this step.
    ---@param input number
    ---@param current number
    ---@param limit number
    ---@return number
    local function axisRate(input, current, limit)
        local desired = Math.Clamp(input, -1, 1) * limit
        local change = (desired - current) * math.min(1, gain * step)
        return current + Math.Clamp(change, -accelLimit, accelLimit)
    end

    -- A knock (a rock, a hull) can leave the ship spinning faster than it
    -- ever turns itself; the gyros take that out at once, or each knock
    -- while still in contact adds to the last and it tumbles away
    local spinCap = (cfg.maxTurnRate or 1.8) * hullScale * 2
    local x = axisRate(pitch, Math.Clamp(spin.x, -spinCap, spinCap), maxRate)
    local y = axisRate(-yaw, Math.Clamp(spin.y, -spinCap, spinCap), maxRate)
    local z = axisRate(-roll, Math.Clamp(spin.z, -spinCap, spinCap), rollRate)

    -- The physics damps angular velocity by angularDrag during the step that
    -- follows (rapier: by 1 / (1 + dt * damping)); set it that much higher so
    -- the rate the ship turns at is the one worked out here
    local undamp = 1 + step * (cfg.angularDrag or 0)
    rb:setVelocityA(rot:mulV(Vec3f(x * undamp, y * undamp, z * undamp)))

    if DEBUG_INPUT then logSteering(rb, yaw, pitch, spin, dt) end
end

--- Steering from the mouse's *movement*: the ship holds a turn while the
--- mouse is pushed, and the turn decays back to straight when the mouse
--- stops. Nothing here depends on where the cursor is, which is what makes
--- it work when the cursor cannot be trusted -- it is confined at the
--- window's edge, or a remote desktop session is placing it.
---@param shipEntity Entity
---@param dt number
---@return number yaw
---@return number pitch
local function movementSteering(shipEntity, dt)
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return 0, 0 end
    local cfg = Config.game.shipFlight
    local delta = Input:mouse():delta()
    local sx = math.max(Window:width(), 1)
    local sy = math.max(Window:height(), 1)
    local sens = UserSettings.mouseSensitivityFactor() -- Mouse Sensitivity setting

    local yaw = Math.Clamp(flightCtrl:getTargetYaw() + delta.x / sx * sens, -0.8, 0.8)
    local pitch = Math.Clamp(flightCtrl:getTargetPitch() - delta.y / sy * sens, -0.8, 0.8)

    -- Back toward straight when the mouse stops. Clamped so a long frame
    -- cannot send the factor negative and flip the turn.
    local keep = Math.Clamp(1.0 - (cfg.steeringDecay or 4.0) * dt, 0, 1)
    flightCtrl:setTargetYaw(yaw * keep)
    flightCtrl:setTargetPitch(pitch * keep)

    -- Dead zones
    if math.abs(yaw) < 0.004 then yaw = 0 end
    if math.abs(pitch) < 0.008 then pitch = 0 end
    return yaw, pitch
end

--- The virtual joystick: the mouse's movement moves a stick (kept on the
--- ship's flight control, in shares of full deflection), and where the stick
--- is *is* the turn rate. Centred, the ship flies straight; it stays where
--- it was left, so the same place always means the same turn. Nothing reads
--- the OS cursor, so a confined cursor or a remote desktop cannot wedge it.
--- The HUD shows the stick (Meridian's flight HUD).
---@param shipEntity Entity
---@return number yaw
---@return number pitch
local function virtualSteering(shipEntity)
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return 0, 0 end
    local cfg = Config.game.shipFlight
    local delta = Input:mouse():delta()
    -- Full deflection is this many pixels of mouse travel from the centre
    local radius = math.max(1, Window:height() * (cfg.stickRadius or 0.22))
    local sens = UserSettings.mouseSensitivityFactor()
    local x = flightCtrl:getTargetYaw() + delta.x / radius * sens
    local y = flightCtrl:getTargetPitch() - delta.y / radius * sens
    local len = math.sqrt(x * x + y * y)
    if len > 1 then
        x, y, len = x / len, y / len, 1
    end
    flightCtrl:setTargetYaw(x)
    flightCtrl:setTargetPitch(y)

    -- Within the dead zone (where "centred" is) the ship holds its heading;
    -- outside it, a gentle curve keeps small adjustments smooth while preserving
    -- full turn rate at the rim.
    local dead = cfg.stickDeadZone or 0.18
    if len < dead then return 0, 0 end
    local mag = (len - dead) / (1 - dead)
    local curve = cfg.stickCurve or 1.6
    local shaped = mag ^ curve
    local k = shaped / len
    return x * k, y * k
end

--- Where the virtual stick is (shares of full deflection, y up), and the
--- dead zone, for the HUD.
---@param shipEntity Entity
---@return number x, number y, number deadZone
function ShipFlightSystem:stick(shipEntity)
    local flightCtrl = shipEntity and shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return 0, 0, 0 end
    return flightCtrl:getTargetYaw() or 0, flightCtrl:getTargetPitch() or 0,
        Config.game.shipFlight.stickDeadZone or 0.18
end

--- The stick back to the centre (the mouse handed to a panel, a new ship).
---@param shipEntity Entity
function ShipFlightSystem:centreStick(shipEntity)
    local flightCtrl = shipEntity and shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return end
    flightCtrl:setTargetYaw(0)
    flightCtrl:setTargetPitch(0)
end

--- What the mouse is asking the ship to do, by the scheme in force
--- (shipFlight.chaseSteering): the virtual stick by default, in both
--- piloting cameras.
---@param shipEntity Entity
---@param dt number
---@param useDelta boolean first person
---@return number yaw
---@return number pitch
local function mouseSteering(shipEntity, dt, useDelta)
    local scheme = Config.game.shipFlight.chaseSteering or "virtual"
    if scheme == "virtual" then
        return virtualSteering(shipEntity)
    end
    if useDelta or scheme ~= "cursor" then
        return movementSteering(shipEntity, dt)
    end
    return cursorSteering()
end

--- Update ship from input.
---@param dt number
---@param shipEntity Entity
---@param mouseAim boolean Mouse controls ship rotation
---@param useDelta boolean First person (always steers by movement)
function ShipFlightSystem:update(dt, shipEntity, mouseAim, useDelta)
    if not shipEntity then return end

    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    if not rbCmp then return end
    local rb = rbCmp:getRigidBody()
    if not rb then return end

    local cfg = Config.game.shipFlight

    local fitThrust = thrustScale(shipEntity)
    -- Read thrust input
    local forward = ShipActions.ThrustZ:get()
    local right   = ShipActions.ThrustX:get()
    local up      = ShipActions.ThrustY:get()
    local roll    = ShipActions.Roll:get()
    local boost   = ShipActions.Boost:get()

    -- Disable boost during travel drive
    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    if drive and drive:isActive() then
        boost = 0
    end
    -- What the pilot is asking for, for the engine plumes (EnginePlumeSystem
    -- reads it once and clears it: a frame not flown by hand has none)
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    if flightCtrl then
        flightCtrl.thrustInput = forward
        flightCtrl.boostInput = boost
    end

    -- Read rotation input
    local yaw   = 0
    local pitch = 0
    local focused = Window:isFocused()
    if mouseAim and focused and self._wasFocused then
        yaw, pitch = mouseSteering(shipEntity, dt, useDelta)
        yaw, pitch = applyInversion(yaw, pitch)
    else
        -- The mouse is elsewhere (a panel, free look, or just regained focus):
        -- the stick recentres so taking it back is not a sudden turn
        ShipFlightSystem:centreStick(shipEntity)
    end
    self._wasFocused = focused

    -- Boost (matches legacy: 1.0 + 2.0 * boost)
    local mult = 1.0 + 2.0 * boost

    -- Ship orientation
    local rot = rb:getRot()

    -- Apply translational forces
    if math.abs(forward) > 1e-6 then
        rb:applyForce(rot:getForward():scale(forward * cfg.thrustForward * mult * fitThrust))
    end
    if math.abs(right) > 1e-6 then
        rb:applyForce(rot:getRight():scale(right * cfg.thrustRight * 0.5 * fitThrust))
    end
    if math.abs(up) > 1e-6 then
        rb:applyForce(rot:getUp():scale(up * cfg.thrustUp * fitThrust))
    end

    -- Steer toward the rate asked for (and brake toward a stop with no input)
    applySteering(shipEntity, rb, pitch, yaw, roll, dt)
end

--- Reduced steering only (for travel drive — no thrust, slower rotation)
---@param dt number
---@param shipEntity Entity
---@param mouseAim boolean Mouse controls ship rotation
---@param useDelta boolean Use mouse delta (first person) vs steering toward the cursor (chase)
function ShipFlightSystem:updateSteeringOnly(dt, shipEntity, mouseAim, useDelta)
    if not shipEntity then return end

    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    if not rbCmp then return end
    local rb = rbCmp:getRigidBody()
    if not rb then return end

    local roll = ShipActions.Roll:get()
    local yaw, pitch = 0, 0
    local focused = Window:isFocused()
    if mouseAim and focused and self._wasFocused then
        yaw, pitch = mouseSteering(shipEntity, dt, useDelta)
        yaw, pitch = applyInversion(yaw, pitch)
    else
        ShipFlightSystem:centreStick(shipEntity)
    end
    self._wasFocused = focused

    -- A tenth of the turn rate under travel drive: the ship is covering
    -- ground, not dogfighting
    applySteering(shipEntity, rb, pitch, yaw, roll, dt, 0.1)
end

--- The autopilot's turn: the most it turns at (rad/s), and the gain on the
--- angle left (1/s). The gain is a third of turnRateGain, as the rate follows
--- a request with a lag of 1 / turnRateGain s (damping ~0.87: it settles
--- with no swing back), and low enough that the hull's turn acceleration
--- can always stop the turn in time.
---@param shipEntity Entity
---@return number maxRate
---@return number gain
function ShipFlightSystem:turnLimits(shipEntity)
    local cfg = Config.game.shipFlight
    local maxRate = cfg.maxTurnRate or 1.8
    local accel = (cfg.maxTurnAccel or 8.0) * fitTurnScale(shipEntity)
    return maxRate, math.min((cfg.turnRateGain or 6.0) / 3, 0.8 * accel / maxRate)
end

--- Turn the ship to face `course` (a unit vector) without overshooting:
--- the autopilot's steering. The turn asked for is proportional to the
--- angle left (turnLimits), about the axis that turns the nose onto it.
---@param shipEntity Entity
---@param course Vec3f the way to face, unit length
---@param dt number
function ShipFlightSystem:steerToward(shipEntity, course, dt)
    local rbCmp = shipEntity and shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return end
    local rot = rb:getRot()
    local fwd, rt, up = rot:getForward(), rot:getRight(), rot:getUp()
    -- The rotation axis (fwd x course) in the ship's pitch / yaw terms
    local cx = fwd.y * course.z - fwd.z * course.y
    local cy = fwd.z * course.x - fwd.x * course.z
    local cz = fwd.x * course.y - fwd.y * course.x
    local yawPart = -(up.x * cx + up.y * cy + up.z * cz)
    local pitchPart = rt.x * cx + rt.y * cy + rt.z * cz
    local sinA = math.sqrt(yawPart * yawPart + pitchPart * pitchPart)
    local cosA = fwd.x * course.x + fwd.y * course.y + fwd.z * course.z
    local angle = math.atan2(sinA, cosA)
    ---@type number
    local yaw
    ---@type number
    local pitch
    if sinA > 1e-6 then
        yaw, pitch = angle * yawPart / sinA, angle * pitchPart / sinA
    elseif cosA < 0 then
        yaw, pitch = math.pi, 0 -- straight behind: either way round
    else
        yaw, pitch = 0, 0
    end

    local maxRate, k = self:turnLimits(shipEntity)
    -- A long frame: no more than turns most of the way there in one step
    k = math.min(k, 0.8 / math.max(dt or 0, 1e-4))
    applySteering(shipEntity, rb, Math.Clamp(k * pitch / maxRate, -1, 1),
        Math.Clamp(k * yaw / maxRate, -1, 1), 0, dt)
end

--- How much the ship's thrust is scaled by what is fitted (and an
--- afterburner): for the autopilot's engine limit.
---@param shipEntity Entity
---@return number
function ShipFlightSystem:thrustScale(shipEntity)
    return thrustScale(shipEntity)
end

---@param shipEntity Entity
---@return number
function ShipFlightSystem:getSpeed(shipEntity)
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    if not rbCmp then return 0 end
    local rb = rbCmp:getRigidBody()
    if not rb then return 0 end
    return rb:getSpeed()
end

return ShipFlightSystem

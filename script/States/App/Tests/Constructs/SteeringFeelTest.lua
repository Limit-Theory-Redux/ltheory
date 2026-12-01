-- Checks how the player's ship answers its steering, and logs the numbers that set its feel: the
-- steering SteeringResponse makes of a cursor offset, and the yaw rate the player's fighter (built
-- as the game builds it) settles at for it, with and without the steering's slew. Logs each failed
-- check and ends with a failure exit code.
--
-- LTHEORY_STEER_TABLE=1 also logs, at the default settings, the offset → turn-rate table as
-- `steer-table` lines (offset as a share of the half-screen, steering, deg/s) and a flick to a
-- quarter of the half-screen over time as `steer-trace` lines (s, deg/s).
local Application         = require("States.Application")
local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local ConstructManager    = require("Modules.Constructs.Managers.ConstructManager")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem   = require("Modules.Constructs.Systems.TravelDriveSystem")
local SteeringResponse    = require("Input.SteeringResponse")
local HullStyles          = require("Shared.Definitions.HullStyleDefs")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")

---@class ConstructsSteeringFeelTest: Application
local SteeringFeelTest = Subclass("ConstructsSteeringFeelTest", Application)

local STEP         = 1 / 60
local SETTLE_STEPS = 180
local SHIP_SEED    = 7
-- Distance between test ships; they only turn, so they never meet.
local SHIP_SPACING = 1000
-- Shares of the pilot turn rate a turn is measured at.
local SHARES       = { 0.05, 0.1, 0.25, 0.5, 1.0 }
-- Turn rates settle within this share of their final value.
local SETTLED      = 0.9
local TOLERANCE    = 1e-6

function SteeringFeelTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("ConstructsSteeringFeelTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

-- THE RESPONSE

function SteeringFeelTest:checkShape()
    local cfg = Config.game.playerFlight
    local dz, curve = cfg.chaseDeadZone, cfg.steeringCurve
    local shape = SteeringResponse.shape

    self:check(shape(0, dz, curve) == 0 and shape(dz, dz, curve) == 0 and shape(-dz, dz, curve) == 0,
        "no turn inside the dead zone")
    self:check(math.abs(shape(dz + 1e-4, dz, curve)) < 1e-3,
        "the response starts at 0 at the dead zone's edge", tostring(shape(dz + 1e-4, dz, curve)))
    self:check(math.abs(shape(1, dz, curve) - 1) < TOLERANCE and math.abs(shape(-1, dz, curve) + 1) < TOLERANCE,
        "full deflection gives a full turn")
    self:check(shape(-0.5, dz, curve) == -shape(0.5, dz, curve), "the response is symmetric")

    local last, rising = 0, true
    for i = 1, 100 do
        local v = shape(i / 100, dz, curve)
        if v < last then rising = false end
        last = v
    end
    self:check(rising, "the response never falls as the input grows")
    self:check(shape(0.3, dz, curve) < shape(0.3, dz, 0), "the curve is gentler than linear off centre")
    self:check(math.abs(shape(0.5, 0, 0) - 0.5) < TOLERANCE, "curve 0 without a dead zone is linear")

    -- The settings: Steering Sensitivity scales the target, which stays within -1..1.
    local saved = GameState.input.steeringSensitivity
    GameState.input.steeringSensitivity = 0.25
    local half = SteeringResponse.target(1, dz)
    GameState.input.steeringSensitivity = 1
    local double = SteeringResponse.target(0.5, dz)
    GameState.input.steeringSensitivity = saved
    self:check(math.abs(half - 0.5) < TOLERANCE, "Steering Sensitivity 25% halves the turn", tostring(half))
    self:check(math.abs(double - 2 * shape(0.5, dz, SteeringResponse.curve())) < TOLERANCE,
        "Steering Sensitivity 100% doubles the turn", tostring(double))

    local rate, back = cfg.slewRate, cfg.slewReturnRate
    local slew = SteeringResponse.slew
    self:check(slew(0, 1, rate, back, STEP) == rate * STEP, "the slew limits a turn building up")
    self:check(slew(0, -1, rate, back, STEP) == -rate * STEP, "the slew limits both ways")
    self:check(slew(0.5, 0.5, rate, back, STEP) == 0.5, "the slew holds a reached target")
    self:check(slew(0.5, 0, rate, back, STEP) == 0.5 - back * STEP, "a turn eases off at the return rate")
    self:check(slew(-0.5, 0.5, rate, back, STEP) == -0.5 + back * STEP, "a reversed turn first eases off")
end

-- THE SHIP

---The player's fighter, built and tuned as the flight app spawns it.
function SteeringFeelTest:spawnFighter()
    local generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter")
    local handle = self.constructManager:createShip({
        seed = SHIP_SEED,
        shipType = Enums.ShipType.Fighter,
        config = {
            position = Position(self.nextX, 0, 0),
            scale = Config.game.shipHulls.scale[Enums.ShipHulls.Solo],
            isKinematic = false,
            flightProfile = Enums.FlightProfile.Solo,
            generation = generation,
        },
    })
    self.nextX = self.nextX + SHIP_SPACING
    local ship = handle.root
    ship:add(ConstructComponents.TravelDrive())
    local input = ship:add(ConstructComponents.ControlInput())
    return { entity = ship, rb = handle.rigidBody, input = input }
end

---The ship's yaw rate in degrees per second (positive to the right).
local function yawRate(rb)
    local spin, up = rb:getVelocityA(), rb:getRot():getUp()
    return -math.deg(spin.x * up.x + spin.y * up.y + spin.z * up.z)
end

---Fly a fresh fighter for `SETTLE_STEPS` with the yaw axis `axisAt(ship, step)` gives each step.
---@return number[] rates deg/s per step
function SteeringFeelTest:fly(axisAt)
    local ship = self:spawnFighter()
    local rates = {}
    for i = 1, SETTLE_STEPS do
        ship.input:setYaw(axisAt(ship, i))
        TravelDriveSystem:update(STEP)
        ShipFlightSystem:update()
        self.world:update(STEP)
        rates[i] = yawRate(ship.rb)
    end
    self.world:removeRigidBody(ship.rb)
    Registry:destroyEntity(ship.entity)
    return rates
end

---The rate a turn settles at, and the time it takes to reach `SETTLED` of it.
---@param rates number[]
---@return number rate deg/s, number riseTime s
local function settle(rates)
    local final = rates[#rates]
    for i, r in ipairs(rates) do
        if math.abs(r) >= SETTLED * math.abs(final) then return final, i * STEP end
    end
    return final, #rates * STEP
end

---The yaw axis for a share of the pilot turn rate, as PlayerController:turnAxes makes it.
local function pilotAxis(ship, share)
    local _, maxYawRate = ShipFlightSystem:maxTurnRates(ship.entity)
    local pilotRate = ConstructComponents.FlightProfile.ProfileOf(ship.entity).pilotTurnRate
    return Math.Clamp(share * pilotRate / maxYawRate, -1, 1)
end

---Fly a share of the pilot turn rate, through the slew (as the player's steering is) or held.
function SteeringFeelTest:flyShare(share, slewed)
    local cfg, current = Config.game.playerFlight, 0
    return self:fly(function(ship)
        current = slewed and SteeringResponse.slew(current, share, cfg.slewRate, cfg.slewReturnRate, STEP) or share
        return pilotAxis(ship, current)
    end)
end

function SteeringFeelTest:checkTurnRates()
    -- The flight model's own rate at full yaw, as the flight system works it out and as flown.
    local probe = self:spawnFighter()
    local _, predicted = ShipFlightSystem:maxTurnRates(probe.entity)
    self.world:removeRigidBody(probe.rb)
    Registry:destroyEntity(probe.entity)
    local fullRate, fullRise = settle(self:fly(function() return 1 end))
    Log.Info("ConstructsSteeringFeelTest: full yaw axis: %.1f deg/s (predicted %.1f), %.0f%% after %.2f s",
        fullRate, predicted, SETTLED * 100, fullRise)
    self:check(math.abs(fullRate - predicted) <= 0.03 * fullRate, "maxTurnRates gives the rate a full axis flies",
        string.format("%.1f vs %.1f", predicted, fullRate))

    local pilotRate = FlightProfileRegistry:get(Enums.FlightProfile.Solo).pilotTurnRate
    for _, share in ipairs(SHARES) do
        local rate, rise = settle(self:flyShare(share, false))
        local _, slewedRise = settle(self:flyShare(share, true))
        Log.Info("ConstructsSteeringFeelTest: steering %.2f: %.1f deg/s, %.0f%% after %.2f s; slewed %.2f s",
            share, rate, SETTLED * 100, rise, slewedRise)
        self:check(math.abs(rate - share * pilotRate) <= 0.03 * pilotRate,
            string.format("steering %.2f turns at that share of the pilot turn rate", share),
            string.format("%.1f vs %.1f deg/s", rate, share * pilotRate))
    end
    -- A full turn builds up over the slew's time rather than in the flight model's moment.
    local _, heldRise = settle(self:flyShare(1, false))
    local _, slewedRise = settle(self:flyShare(1, true))
    self:check(slewedRise > heldRise, "the slew softens a flick",
        string.format("%.2f s vs %.2f s", slewedRise, heldRise))
    self.fullRate, self.pilotRate = fullRate, pilotRate

    if os.getenv("LTHEORY_STEER_TABLE") then
        local cfg = Config.game.playerFlight
        for i = 0, 40 do
            local offset = i / 40
            local share = SteeringResponse.target(offset, cfg.chaseDeadZone)
            Log.Info("steer-table %.3f %.4f %.2f", offset, share, share * pilotRate)
        end
        -- A flick of the cursor to a quarter of the half-screen: the turn rate over time.
        local share = SteeringResponse.target(0.25, cfg.chaseDeadZone)
        local trace = self:flyShare(share, true)
        for i = 1, 30 do Log.Info("steer-trace %.3f %.2f", i * STEP, trace[i]) end
    end
end

function SteeringFeelTest:onInit()
    self.passed, self.failed = 0, 0
    self.nextX = 0
    self.world = Physics.Create()
    self.world:setLengthUnit(Config.game.physics.lengthUnit)
    self.world:setContactNaturalFrequency(Config.game.physics.contactNaturalFrequency)
    self.constructManager = ConstructManager(Registry, self.world)

    self:checkShape()
    self:checkTurnRates()

    Log.Info("ConstructsSteeringFeelTest: full axis %.1f deg/s, full steering %.1f deg/s; %d checks passed, %d failed",
        self.fullRate or 0, self.pilotRate or 0, self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SteeringFeelTest

-- What an order does when its ship's flight limits change on the way (`NavAgents.outdated`), stepped by hand in a
-- bare physics world. A ship flies to a point while its engines lose thrust and get it back:
--   1. thrust that comes and goes, a little or nearly all of it, leaves the flight as it is, and the ship arrives;
--   2. thrust that stays away starts the flight over once, with an agent that knows, after a while;
--   3. much more thrust than its agent knows of starts it over at once.
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Navigation/ChangedLimitsTest
-- Design: doc/script/nav/navigation.md

local Application           = require("States.Application")
local Nav                   = require("Modules.Navigation")
local NavConfig             = require("Config.Navigation.NavConfig")
local ConstructComponents   = require("Modules.Constructs.Components")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightScene           = require("States.App.Tests.Support.FlightScene")

---@class NavigationChangedLimitsTest: Application
local ChangedLimitsTest = Subclass("NavigationChangedLimitsTest", Application)

local STEP = 1 / 60
local Status = Enums.NavOrderStatus
local RULE = NavConfig.changedLimits
-- How far the ship flies, in seconds at its top speed: less than it takes the travel drive for.
local LEG_S = 40
-- The thrust the engines give when they are short, a little and by nearly all, as shares, and how long that and the
-- rest lasts (seconds).
local SHORT, WITHOUT, SWING_S = 0.85, 0.1, 0.5 * RULE.settledS
-- Bounds that only turn a flight that never gets there into a failure (seconds, the second one real).
local FLIGHT_S, PLAN_WAIT_S = 240, 10

function ChangedLimitsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("NavigationChangedLimitsTest: FAILED: " .. what, ...)
    end
    return ok
end

function ChangedLimitsTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP, self.world:getSolverSubsteps())
    ShipFlightSystem:update()
    self.world:update(STEP)
    self:countStarts()
end

---Counts the times the ship got another agent, which is when its flight starts over.
function ChangedLimitsTest:countStarts()
    local agent = self.ship.entity:get(Nav.Components.NavAgent)
    if agent and agent ~= self.agent then self.starts = self.starts + 1 end
    self.agent = agent
end

---@param seconds number
---@param done (fun(): boolean)|nil
---@return boolean done
function ChangedLimitsTest:fly(seconds, done)
    for _ = 1, math.floor(seconds / STEP + 0.5) do
        if done and done() then return true end
        self:step()
    end
    return done ~= nil and done()
end

---@param order Entity
---@return boolean Whether the order has ended. One that starts over waits for its new plan for a moment.
local function isOver(order)
    local status = Nav.status(order)
    return status ~= Status.Active and status ~= Status.Planning
end

---Gives the ship's engines and thrusters `share` of what its class has.
---@param share number
function ChangedLimitsTest:setThrust(share)
    local flight = self.ship.entity:get(ConstructComponents.FlightProfile)
    local own = flight:getOwn()
    for name, value in pairs(flight:getClass()) do own[name] = value end
    own.thrustForward, own.thrustReverse = own.thrustForward * share, own.thrustReverse * share
    flight:setProfile(own)
end

---The share of its class's thrust that the ship's agent plans with.
---@return number
function ChangedLimitsTest:planned()
    local flight = self.ship.entity:get(ConstructComponents.FlightProfile)
    return self.agent:getLimits().thrustForward / flight:getClass().thrustForward
end

---An order to a point `LEG_S` ahead, with its plan made.
---@return Entity
function ChangedLimitsTest:order()
    local at, ahead = self.ship.rb:getPos(), self.ship.rb:getRot():getForward()
    local leg = LEG_S * FlightProfileRegistry:get(Enums.FlightProfile.Solo).maxSpeed
    local order = Nav.order(self.ship.entity, Nav.Orders.MoveTo {
        target = Position(at.x + ahead.x * leg, at.y + ahead.y * leg, at.z + ahead.z * leg) })
    local asked = InstantTime.Now()
    repeat Nav.update(0) until Nav.status(order) ~= Status.Planning
        or InstantTime.Now():durationSince(asked) > PLAN_WAIT_S * 1000
    self:check(Nav.status(order) == Status.Active, "the plan comes")
    self:countStarts()
    self.starts = 0
    return order
end

---@param share number The thrust of the ship when it is short
function ChangedLimitsTest:runSwinging(share)
    local order = self:order()
    local arrived = false
    for i = 1, math.ceil(FLIGHT_S / SWING_S) do
        self:setThrust(i % 2 == 1 and share or 1)
        arrived = self:fly(SWING_S, function() return isOver(order) end)
        if arrived then break end
    end
    self:check(arrived and Nav.status(order) == Status.Done, "a ship arrives whose thrust goes to %g and comes back",
        share)
    self:check(self.starts == 0, "and flies its plan to the end (%d new starts)", self.starts)
    self:setThrust(1)
    Nav.release(order)
end

function ChangedLimitsTest:runLasting()
    local order = self:order()
    self:fly(3)
    self:setThrust(SHORT)
    self:fly(RULE.settledS - 1)
    self:check(self.starts == 0 and self:planned() > 0.99, "less thrust is no reason at first (%d new starts)",
        self.starts)
    self:fly(2)
    self:check(self.starts == 1 and math.abs(self:planned() - SHORT) < 0.01,
        "it is once it lasts, and the ship plans with what it has (%d, %.2f)", self.starts, self:planned())
    self:fly(3 * RULE.settledS)
    self:check(self.starts == 1, "it starts over once for it (%d)", self.starts)
    self:setThrust(WITHOUT)
    self:fly(RULE.settledS + 1)
    self:check(self.starts == 2 and math.abs(self:planned() - WITHOUT) < 0.01,
        "so it does when it has next to nothing left (%d, %.2f)", self.starts, self:planned())
    self:setThrust(1)
    local flight = self.ship.entity:get(ConstructComponents.FlightProfile)
    self:check(self.agent:isOutdated(flight, STEP) and self.agent:isOutdated(flight, STEP),
        "all of it back is a reason for as long as it isn't acted on")
    self:fly(2 * STEP)
    self:check(self.starts == 3 and self:planned() > 0.99, "and at once when it has it all back (%d, %.2f)",
        self.starts, self:planned())
    self:check(self:fly(FLIGHT_S, function() return isOver(order) end) and Nav.status(order) == Status.Done,
        "it arrives all the same")
    Nav.release(order)
end

function ChangedLimitsTest:onInit()
    self.passed, self.failed, self.starts = 0, 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    self.ship = FlightScene.spawnShip(self.world, Position(0, 0, 0))
    self.world:update(STEP)
    self:runSwinging(SHORT)
    self:runSwinging(WITHOUT)
    self:runLasting()
    FlightScene.despawn(self.world, { self.ship })
    Nav.detach()
    Log.Info("NavigationChangedLimitsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ChangedLimitsTest

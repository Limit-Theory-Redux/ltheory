-- Virtual wings far from the camera (`DormantShipSystem:moveAlong`), stepped by hand in a bare physics
-- world:
--   1. A leader patrols a small circle far off, its wingman following: the wingman arrives with it and
--      stays with it, rather than resting short at travel speed and creeping on.
--   2. A wingman timed while its leader was beside it closes up again once the leader is far away.
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Presence/VirtualWingTest
-- Design: doc/script/presence.md

local Application         = require("States.Application")
local Registry            = require("Core.ECS.Registry")
local PresenceComponents  = require("Modules.Presence.Components")
local DormantShipSystem   = require("Modules.Presence.Systems.DormantShipSystem")
local Nav                 = require("Modules.Navigation")
local FlightScene         = require("States.App.Tests.Support.FlightScene")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

---@class VirtualWingTest: Application
local VirtualWingTest = Subclass("VirtualWingTest", Application)

local STEP = 1 / 20
-- How far off the leader goes, how far apart its patrol's two points are, and how far behind it the
-- wingman starts, in metres.
local FAR_M, CIRCLE_M, BEHIND_M = 36e9, 6000, 2000
-- A wingman this near its leader is in the fight with it (the virtual fights' range).
local WITH_M = 50e3
-- How long the flight out may take, and how long after it the wingman may need.
local OUT_S, AFTER_S = 300, 180

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function VirtualWingTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("VirtualWingTest: FAILED: " .. what, ...)
    end
    return ok
end

---@param seconds number
function VirtualWingTest:step(seconds)
    local event = { deltaTime = function() return STEP end }
    for _ = 1, math.floor(seconds / STEP) do DormantShipSystem:onPreSim(event) end
end

---A virtual ship at `at`.
---@param at Position
---@return { entity: Entity, rb: RigidBody }
function VirtualWingTest:spawn(at)
    local ship = FlightScene.spawnShip(self.world, at)
    DormantShipSystem:allow(ship.entity)
    DormantShipSystem:sleep(ship.entity)
    return ship
end

---@return Position
local function at(ship) return ship.entity:get(PresenceComponents.Dormant).position end

---@return number metres
local function apart(a, b) return at(a):distance(at(b)) / units(1) end

function VirtualWingTest:despawn(...)
    for _, ship in ipairs({ ... }) do DormantShipSystem:wake(ship.entity) end
    FlightScene.despawn(self.world, { ... })
end

function VirtualWingTest:runPatrol()
    local leader = self:spawn(Position(0, 0, 0))
    local wingman = self:spawn(Position(-units(BEHIND_M), 0, 0))
    local far = units(FAR_M)
    local points = { Position(far, 0, 0), Position(far, 0, units(CIRCLE_M)) }
    Nav.order(leader.entity, Nav.Orders.Patrol { points = points, loop = true })
    Nav.order(wingman.entity, Nav.Orders.Follow { target = leader.entity, offset = Vec3d(0, 0, -BEHIND_M) })

    local flown = 0
    while flown < OUT_S and at(leader):distance(points[1]) > units(WITH_M) do
        self:step(1)
        flown = flown + 1
    end
    self:check(flown < OUT_S, "the leader reaches its patrol (%.0f km short)",
        at(leader):distance(points[1]) / units(1000))
    self:step(AFTER_S)
    self:check(at(leader):distance(points[1]) < units(WITH_M), "the leader is at its patrol (%.0f km off)",
        at(leader):distance(points[1]) / units(1000))
    self:check(apart(leader, wingman) < WITH_M, "the wingman is with its leader (%.0f km off)",
        apart(leader, wingman) / 1000)
    Log.Info("VirtualWingTest: out in %d s, wingman %.0f km off", flown, apart(leader, wingman) / 1000)
    self:despawn(leader, wingman)
end

function VirtualWingTest:runLeftBehind()
    local leader = self:spawn(Position(0, 0, 0))
    local wingman = self:spawn(Position(-units(BEHIND_M), 0, 0))
    Nav.order(wingman.entity, Nav.Orders.Follow { target = leader.entity, offset = Vec3d(0, 0, -BEHIND_M) })
    self:step(5)
    -- Gone, as a leader in the scene is under its travel drive.
    at(leader).x = units(FAR_M / 100)
    leader.rb:setPos(at(leader))
    self:step(AFTER_S)
    self:check(apart(leader, wingman) < WITH_M, "a wingman left behind closes up (%.0f km off)",
        apart(leader, wingman) / 1000)
    self:despawn(leader, wingman)
end

function VirtualWingTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    DormantShipSystem:attach(self.world, nil)

    self:runPatrol()
    self:runLeftBehind()

    DormantShipSystem:clear()
    Nav.detach()
    Log.Info("VirtualWingTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return VirtualWingTest

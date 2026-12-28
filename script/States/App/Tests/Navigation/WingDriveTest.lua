-- Wings under the travel drive (`WingDrive`), stepped by hand in a bare physics world. A fast leader with a fast
-- and a slow ship on its slots flies a long leg:
--   1. they leave together, keep their slots, fly no faster than the slowest can, and stop together;
--   2. a ship out of its place holds the leader's drive only for a while;
--   3. a ship whose drive hits empty drops out alone, and the others fly on;
--   4. a ship that pursues another (a Follow of a higher priority) is not of its wing;
--   5. ships that find themselves in each other's places as the wing charges change back without touching;
--   6. a ship that escorts a wingman flies with its ward's wing, on its place by the ward;
--   7. a stranger's ship is not waited for and doesn't slow the leader; one that keeps up leaves with it;
--   8. a wing whose leader switches its drive off at full speed drops out together;
--   9. a huge ship, or two, that drops out beside a small one only nudges it (`JumpShockwaveSystem`).
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Navigation/WingDriveTest
-- Design: doc/script/formations.md

local Application           = require("States.Application")
local Nav                   = require("Modules.Navigation")
local ConstructComponents   = require("Modules.Constructs.Components")
local Economy               = require("Modules.Economy.Components")
local EscortHire            = require("Modules.Economy.Managers.EscortHire")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local JumpShockwaveSystem   = require("Modules.Constructs.Systems.JumpShockwaveSystem")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightProfileHelper   = require("Shared.Helpers.FlightProfileHelper")
local FlightScene           = require("States.App.Tests.Support.FlightScene")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")

---@class NavigationWingDriveTest: Application
local WingDriveTest = Subclass("NavigationWingDriveTest", Application)

local STEP = 1 / 60
local STEP_EVENT = { deltaTime = function() return STEP end }
local LEADER, FAST, SLOW = Enums.FlightProfile.Corvette, Enums.FlightProfile.Corvette, Enums.FlightProfile.Cruiser
-- The slots (metres: right, up, forward), the leg the leader flies, and how far off its slot a ship may be.
local SLOTS = { Vec3d(600, 0, -600), Vec3d(-600, 0, -600) }
local LEG_M, OFF_SLOT_M = 3e6, 150
-- How far out of its place a ship starts that is waited for.
local ASTRAY_M = 3000
-- Bounds that only turn a flight that never gets there into a failure (seconds).
local LEAVE_S, FLIGHT_S = 60, 240
-- The most a leader waits for a ship out of its place, with the time it takes to turn (seconds).
local WAITED_S = 25
-- The share of its charge at which the leader's drive is about to jump.
local NEARLY_FULL = 0.9
-- A ship closer to its slot than this is on its own side of the leader (the slots are 600 m to each side).
local OWN_SIDE_M = 600
-- The radius of the huge ship that drops out beside a small one, how far off that is, and the most of its own top
-- speed the small one may be given.
local HUGE_M, BESIDE_M, NUDGED = 1000, 3000, 0.06
-- How long a wing flies before its leader switches the drive off, and the most the drop out may take (seconds).
local DROPPED_AFTER_S, DROPPED_S = 32, 2
-- Real seconds a plan may take.
local PLAN_WAIT_S = 10

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function WingDriveTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("NavigationWingDriveTest: FAILED: " .. what, ...)
    end
    return ok
end

---@return TravelDriveComponent
local function driveOf(ship) return ship.entity:get(ConstructComponents.TravelDrive) end

---A leader at the start with two ships on its slots, all pointing down the leg.
---@param at number metres across, so the wings of the checks don't meet
---@param astray number|nil How far behind its slot the second ship starts (metres)
---@param priority integer|nil The second ship's order's
---@param second integer|nil The second ship's flight profile, `SLOW` when nil
---@return table wing
function WingDriveTest:wing(at, astray, priority, second)
    local function spawn(kind, x, z)
        local ship = FlightScene.spawnShip(self.world, Position(units(at + x), 0, units(z)),
            { profile = FlightProfileRegistry:get(kind) })
        ship.rb:setRot(Quat.FromLook(Vec3f(0, 0, 1), Vec3f(0, 1, 0)))
        ship.profile = FlightProfileRegistry:get(kind)
        return ship
    end
    local wing = { leader = spawn(LEADER, 0, 0) }
    -- Where the leader's own level frame puts its slots.
    self.world:update(STEP)
    local ships, orders = {}, {}
    for i, kind in ipairs({ FAST, second or SLOW }) do
        local slot = Nav.slotPoint(wing.leader.entity, { x = units(SLOTS[i].x), y = 0, z = units(SLOTS[i].z) })
        local ship = spawn(kind, 0, 0)
        ship.rb:setPos(Position(slot.x, slot.y, slot.z - (i == 2 and units(astray or 0) or 0)))
        ship.slot = SLOTS[i]
        ships[i] = ship
    end
    self.world:update(STEP)
    for i, ship in ipairs(ships) do
        orders[i] = Nav.order(ship.entity, Nav.Orders.Follow { target = wing.leader.entity, offset = ship.slot,
            priority = i == 2 and priority or nil })
    end
    wing.ships, wing.orders = ships, orders
    wing.goal = Position(units(at), 0, units(LEG_M))
    -- As a formation holds its leader, so the slowest keeps up without the drive.
    Nav.setMaxSpeed(wing.leader.entity, FlightProfileRegistry:get(SLOW).maxSpeed / 2)
    orders[3] = Nav.order(wing.leader.entity, Nav.Orders.MoveTo { target = wing.goal })
    self:awaitPlan(orders[3])
    return wing
end

function WingDriveTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP, self.world:getSolverSubsteps())
    ShipFlightSystem:update()
    JumpShockwaveSystem:onPreSim(STEP_EVENT)
    self.world:update(STEP)
end

---Waits for the plan of `order` with the scene at rest: its worker needs time of its own, not the ships'.
function WingDriveTest:awaitPlan(order)
    local start = InstantTime.Now()
    repeat
        Nav.update(0)
    until Nav.status(order) ~= Enums.NavOrderStatus.Planning
        or InstantTime.Now():durationSince(start) > PLAN_WAIT_S * 1000
end

---Steps until `done`, at most `seconds`; returns the seconds it took, nil when it never was.
function WingDriveTest:flyUntil(seconds, done)
    for i = 1, math.ceil(seconds / STEP) do
        self:step()
        if done() then return i * STEP end
    end
    return nil
end

---@return number metres
local function offSlot(wing, ship)
    local at = Nav.slotPoint(wing.leader.entity, { x = units(ship.slot.x), y = 0, z = units(ship.slot.z) }, ship.entity)
    return at:distance(ship.rb:getPos()) / units(1)
end

function WingDriveTest:endWing(wing)
    for _, order in ipairs(wing.orders) do Nav.cancelAndRelease(order) end
    self:step()
    FlightScene.despawn(self.world, { wing.leader, wing.ships[1], wing.ships[2] })
end

function WingDriveTest:runTogether()
    local wing = self:wing(0)
    local leader, fast, slow = wing.leader, wing.ships[1], wing.ships[2]
    if not self:check(self:flyUntil(LEAVE_S, function() return driveOf(leader):isActive() end), "the leader's drive runs") then return end
    self:check(driveOf(fast):isActive() and driveOf(slow):isActive(), "all jump out in the same step (%s, %s)",
        driveOf(fast):getState(), driveOf(slow):getState())
    local cap = FlightProfileHelper.driveOpenCap(slow.profile) * slow.profile.maxSpeed
    local worst, worstSlow, fastest, together = 0, 0, 0, true
    local took = self:flyUntil(FLIGHT_S, function()
        if not driveOf(leader):isActive() then return true end
        worst, worstSlow = math.max(worst, offSlot(wing, fast)), math.max(worstSlow, offSlot(wing, slow))
        fastest = math.max(fastest, leader.rb:getSpeed())
        together = together and driveOf(fast):isActive() and driveOf(slow):isActive()
        return false
    end)
    self:check(took, "the leader's drive stops again")
    self:check(together, "all drives run as long as the leader's")
    self:check(math.max(worst, worstSlow) < OFF_SLOT_M, "the ships keep their slots (%.0f and %.0f m off at most)", worst, worstSlow)
    self:check(fastest <= cap * 1.001, "the wing is no faster than its slowest ship")
    self:check(not driveOf(fast):isActive() and not driveOf(slow):isActive(), "all stop in the same step")
    self:step()
    self:check(not driveOf(fast):getWing() and not driveOf(slow):getWing(), "the wing's drive lets go of them")
    Log.Info("NavigationWingDriveTest: together for %.1f s, the fast ship %.0f m off its slot at most, the slow one %.0f m, up to %.0f km/s",
        took or -1, worst, worstSlow, fastest / units(1000))
    self:endWing(wing)
end

function WingDriveTest:runAstray()
    local wing = self:wing(100e3, ASTRAY_M)
    local took = self:flyUntil(LEAVE_S, function() return driveOf(wing.leader):getState() == "charging" end)
    self:check(took and took > 5 and took < WAITED_S, "the leader waits a while for a ship out of its place (%.1f s)", took or -1)
    self:endWing(wing)
end

function WingDriveTest:runKnockedOut()
    local wing = self:wing(200e3)
    local leader, fast, slow = wing.leader, wing.ships[1], wing.ships[2]
    self:flyUntil(LEAVE_S, function() return driveOf(leader):isActive() end)
    self:flyUntil(2, function() return false end)
    -- As hits leave it: empty.
    driveOf(slow):setLostCharge(Config.game.travelDrive.chargeRequired)
    self:step()
    self:check(not driveOf(slow):isActive(), "a ship whose drive is empty drops out")
    self:flyUntil(3, function() return false end)
    self:check(driveOf(leader):isActive() and driveOf(fast):isActive(), "the others fly on")
    self:check(offSlot(wing, slow) > OFF_SLOT_M, "it falls behind")
    self:endWing(wing)
end

function WingDriveTest:runPursuer()
    local wing = self:wing(300e3, 0, Nav.Priority.Combat)
    self:check(self:flyUntil(LEAVE_S, function() return driveOf(wing.leader):isActive() end), "the pursued ship's drive runs")
    self:check(not driveOf(wing.ships[2]):getWing(), "its pursuer is not of its wing")
    self:check(driveOf(wing.ships[1]):isActive(), "its wingman is")
    self:endWing(wing)
end

---The two ships change places as the wing is about to leave, as when a leader on the move turns round and its
---slots go with it: the wing leaves once each is back in its own, and they pass each other on the way.
function WingDriveTest:runChangeSides()
    -- Two ships nimble enough to cross within the time the leader waits.
    local wing = self:wing(400e3, 0, nil, FAST)
    local leader, one, other = wing.leader, wing.ships[1], wing.ships[2]
    self:check(self:flyUntil(LEAVE_S, function()
        return driveOf(one):getWing() and driveOf(other):getWing() and driveOf(leader):getChargeProgress() >= NEARLY_FULL
    end), "the wing charges")
    local a, b = one.rb:getPos(), other.rb:getPos()
    a, b = Position(a.x, a.y, a.z), Position(b.x, b.y, b.z)
    one.rb:setPos(b)
    other.rb:setPos(a)
    local reach = one.rb:getBoundingRadius() + other.rb:getBoundingRadius()
    local nearest = math.huge
    local function watch()
        nearest = math.min(nearest, one.rb:getPos():distance(other.rb:getPos()))
        return false
    end
    local left = self:flyUntil(LEAVE_S, function()
        watch()
        return driveOf(leader):isActive()
    end)
    self:check(left, "the leader's drive runs")
    self:check(driveOf(one):isActive() and driveOf(other):isActive(), "its wing leaves with it")
    local offOne, offOther = offSlot(wing, one), offSlot(wing, other)
    self:check(math.max(offOne, offOther) < OWN_SIDE_M, "it leaves when its ships are back (%.0f and %.0f m off)",
        offOne, offOther)
    self:flyUntil(8, watch)
    self:check(nearest > reach, "ships that change sides don't touch (%.0f m apart at least, spheres reach %.0f m)",
        nearest / units(1), reach / units(1))
    Log.Info("NavigationWingDriveTest: sides changed, left after %.1f s, %.0f m apart at least, spheres reach %.0f m",
        left or -1, nearest / units(1), reach / units(1))
    self:endWing(wing)
end

---A guard beside the slow ship of a wing: a convoy's.
function WingDriveTest:runGuarded()
    local wing = self:wing(600e3)
    local ward = wing.ships[2]
    local slot = Nav.slotPoint(ward.entity, { x = units(SLOTS[2].x), y = 0, z = units(SLOTS[2].z) })
    local guard = FlightScene.spawnShip(self.world, slot, { profile = FlightProfileRegistry:get(FAST) })
    guard.rb:setRot(Quat.FromLook(Vec3f(0, 0, 1), Vec3f(0, 1, 0)))
    local order = Nav.order(guard.entity, Nav.Orders.Follow { target = ward.entity, offset = SLOTS[2] })
    self:check(self:flyUntil(LEAVE_S, function() return driveOf(wing.leader):isActive() end),
        "a leader with a guarded wingman leaves")
    local own = driveOf(guard):getWing()
    self:check(driveOf(guard):isActive() and own ~= nil and own.lead.id == wing.leader.entity.id,
        "the wingman's guard jumps out with the leader (%s)", driveOf(guard):getState())
    local worst, together = 0, true
    self:flyUntil(FLIGHT_S, function()
        if not driveOf(wing.leader):isActive() then return true end
        local at = Nav.slotPoint(ward.entity, { x = units(SLOTS[2].x), y = 0, z = units(SLOTS[2].z) }, guard.entity)
        worst = math.max(worst, at:distance(guard.rb:getPos()) / units(1))
        together = together and driveOf(guard):isActive()
        return false
    end)
    self:check(together and worst < 2 * OFF_SLOT_M, "it flies beside its ward all the way (%.0f m off at most)", worst)
    Nav.cancelAndRelease(order)
    self:step()
    FlightScene.despawn(self.world, { guard })
    self:endWing(wing)
end

---A slow ship of another owner far out of its place.
function WingDriveTest:runStranger()
    local wing = self:wing(500e3, ASTRAY_M)
    local leader, slow = wing.leader, wing.ships[2]
    leader.entity:add(Economy.Ownership(leader.entity.id))
    wing.ships[1].entity:add(Economy.Ownership(leader.entity.id))
    slow.entity:add(Economy.Ownership(slow.entity.id))
    self:check(not EscortHire.fliesFor(slow.entity, leader.entity), "a ship of another owner is a stranger's")
    local took = self:flyUntil(LEAVE_S, function() return driveOf(leader):getState() == "charging" end)
    self:check(took and took < 5, "the leader doesn't wait for a stranger's ship (%.1f s)", took or -1)
    self:flyUntil(LEAVE_S, function() return driveOf(leader):isActive() end)
    self:step()
    local own = FlightProfileHelper.driveOpenCap(leader.profile) * leader.profile.maxSpeed
    self:check((driveOf(leader):getPace() or 0) >= 0.999 * own and not driveOf(slow):getWing(),
        "nor flies at its speed")
    self:endWing(wing)
end

---Two ships of other owners on their places, one with the leader's drive and one with twice that, and no ship the
---leader waits for: they leave with it all the same.
function WingDriveTest:runStrangersAlong()
    local wing = self:wing(700e3, 0, nil, LEADER)
    local leader, same, twice = wing.leader, wing.ships[1], wing.ships[2]
    local profile = {}
    for k, v in pairs(twice.profile) do profile[k] = v end
    profile.driveSpeed, profile.driveDoubleS = 2 * profile.driveSpeed, profile.driveDoubleS / 2
    twice.entity:get(ConstructComponents.FlightProfile):setProfile(profile)
    leader.entity:add(Economy.Ownership(leader.entity.id))
    for _, ship in ipairs(wing.ships) do ship.entity:add(Economy.Ownership(ship.entity.id)) end
    self:check(self:flyUntil(LEAVE_S, function() return driveOf(leader):isActive() end), "a leader beside strangers leaves")
    self:flyUntil(1, function() return false end)
    self:check(driveOf(same):isActive() and driveOf(same):getWing(), "a stranger with the same drive leaves with it (%s)",
        driveOf(same):getState())
    self:check(driveOf(twice):isActive() and driveOf(twice):getWing(), "one with twice the drive too (%s)",
        driveOf(twice):getState())
    self:flyUntil(10, function() return false end)
    self:check(math.max(offSlot(wing, same), offSlot(wing, twice)) < OFF_SLOT_M, "they keep their places (%.0f and %.0f m off)",
        offSlot(wing, same), offSlot(wing, twice))
    self:endWing(wing)
end

---The leader switches its drive off at full speed, as a player does.
function WingDriveTest:runDroppedOut()
    local wing = self:wing(900e3)
    local leader, fast, slow = wing.leader, wing.ships[1], wing.ships[2]
    self:flyUntil(LEAVE_S, function() return driveOf(leader):isActive() end)
    self:flyUntil(DROPPED_AFTER_S, function() return false end)
    local speed = leader.rb:getSpeed()
    local offFast, offSlow = offSlot(wing, fast), offSlot(wing, slow)
    leader.entity:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Disengage)
    self:check(self:flyUntil(DROPPED_S, function()
        return driveOf(leader):getState() == "idle" and driveOf(fast):getState() == "idle"
            and driveOf(slow):getState() == "idle"
    end), "the wing drops out when its leader's drive is switched off")
    Log.Info("NavigationWingDriveTest: dropped out at %.0f km/s, %.0f and %.0f m off before it, %.0f and %.0f m after",
        speed / units(1000), offFast, offSlow, offSlot(wing, fast), offSlot(wing, slow))
    self:check(math.max(offSlot(wing, fast), offSlot(wing, slow)) < 2 * OFF_SLOT_M, "its ships drop out on their slots")
    self:endWing(wing)
end

---A small ship at rest with a huge one, then two at once, dropping out of the drive beside it.
function WingDriveTest:runNudged()
    local function spawn(x, kind, radius)
        return FlightScene.spawnShip(self.world, Position(units(800e3 + x), 0, 0),
            { profile = FlightProfileRegistry:get(kind), radius = radius and units(radius) })
    end
    for count = 1, 2 do
        local small = spawn(0, FAST)
        local ships = { small }
        for i = 1, count do
            local huge = spawn(i == 1 and BESIDE_M or BESIDE_M + 3 * HUGE_M, Enums.FlightProfile.Capital, HUGE_M)
            driveOf(huge):setState("active")
            huge.entity:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Disengage)
            ships[#ships + 1] = huge
        end
        self.world:update(STEP)
        local fastest = 0
        self:flyUntil(1, function()
            fastest = math.max(fastest, small.rb:getSpeed())
            return false
        end)
        local top = FlightProfileRegistry:get(FAST).maxSpeed
        self:check(fastest > 0, "a ship is nudged by %d arrivals beside it", count)
        self:check(fastest < NUDGED * top, "and no more than nudged (%.0f m/s, its top speed is %.0f m/s)",
            fastest / units(1), top / units(1))
        Log.Info("NavigationWingDriveTest: %d huge ships drop out beside a small one: it is given %.1f m/s",
            count, fastest / units(1))
        FlightScene.despawn(self.world, ships)
    end
    local fighter, corvette, battleship = JumpShockwaveSystem:jolt(units(15)), JumpShockwaveSystem:jolt(units(100)),
        JumpShockwaveSystem:jolt(units(HUGE_M))
    self:check(fighter < corvette and corvette < battleship and battleship < 1,
        "a larger ship's arrival jolts the camera more (%.2f, %.2f, %.2f)", fighter, corvette, battleship)
end

function WingDriveTest:onInit()
    self.passed, self.failed = 0, 0
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    self:runTogether()
    self:runAstray()
    self:runKnockedOut()
    self:runPursuer()
    self:runChangeSides()
    self:runGuarded()
    self:runStranger()
    self:runStrangersAlong()
    self:runDroppedOut()
    self:runNudged()
    Nav.detach()
    Log.Info("NavigationWingDriveTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return WingDriveTest

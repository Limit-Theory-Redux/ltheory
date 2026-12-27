-- Checks that a ship far from the camera (virtual, `DormantShipSystem`) flies as one in the scene does, and that going
-- from the one to the other on the way changes neither its speed nor its arrival. Stepped by hand in a bare physics
-- world, freighters between two stations, one interplanetary leg:
--   1. two ships set off together, one of them in the scene all the way, the other virtual at once, from the middle of
--      the way on, for a part of it, or to and fro every few seconds: they stay within seconds of flight of each other,
--      and both arrive at the estimated time;
--      the same holds for one on its way to a port;
--   2. a leader and its escort that come back into the scene under way fly on together;
--   3. a ship that flies to a cargo ship as an escort does, again whenever it is there, stays with it, though the cargo
--      ship goes virtual whenever it is far off, and is near it as it arrives;
--   4. a hit on a virtual ship takes charge from its drive, which is still missing when the ship comes back, less what
--      the drive has made good;
--   5. a follower that goes virtual under its drive keeps up with its leader, also in the long steps of sped-up time,
--      and reports one arrival, beside its leader;
--   6. a virtual ship that starts far behind its leader catches up with it on the way, in such steps too.
-- Logs each flight and each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Presence/FarFlightTest
-- Design: doc/script/presence.md ("How a virtual ship flies")

local Application           = require("States.Application")
local Nav                   = require("Modules.Navigation")
local ConstructComponents   = require("Modules.Constructs.Components")
local Docking               = require("Modules.Docking.Components").Docking
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local GravityWellSystem     = require("Modules.Physics.Systems.GravityWellSystem")
local DormantShipSystem     = require("Modules.Presence.Systems.DormantShipSystem")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightScene           = require("States.App.Tests.Support.FlightScene")
local JumpEvents            = require("Shared.Helpers.JumpEvents")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")

---@class PresenceFarFlightTest: Application
local FarFlightTest = Subclass("PresenceFarFlightTest", Application)

local STEP = 1 / 60
local PROFILE, RADIUS_M = Enums.FlightProfile.Freighter, 25
-- The leg between the stations, about five astronomical units, and their radius, in metres.
local LEG_M, STATION_M = 7.56e11, 1000
-- How far from the first station's centre the ships start, and how far across from each other, in metres.
local START_M, ACROSS_M = 1500, 400
-- The most a ship may be apart from the one beside it while that one's drive runs, in seconds of its flight.
local APART_S = 5
-- An arrival is within this share of its estimate.
local AS_ESTIMATED = 0.1
-- An escort stays this near its leader, in metres.
local WITH_M = 3000
-- How near a cargo ship its escort is as that one arrives, in metres.
local GUARDS_M = 50e3
-- The charge a hit takes from a virtual ship's drive, and how long after it the ship comes back (seconds).
local HIT_S, HIT_BACK_S = 4, 1
-- How far behind its leader a follower goes virtual, and how near it is as it arrives, in metres.
local BEHIND_M, BESIDE_M = 3000, 2000
-- A step of sped-up time (seconds), and how far behind its leader a ship starts that has to catch up, in metres.
local LONG_STEP, FAR_BEHIND_M = 0.25, 1e6
-- Bounds that turn a flight or a plan that never ends into a failure (seconds, real seconds).
local FLIGHT_S, PLAN_WAIT_S = 400, 30

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function FarFlightTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("FarFlightTest: FAILED: " .. what, ...)
    end
    return ok
end

---One step of the simulation, in the order a frame runs it.
---@param seconds number|nil How long it is; `STEP` with none
function FarFlightTest:step(seconds)
    self.stepS = seconds or STEP
    Nav.update(self.stepS)
    TravelDriveSystem:update(self.stepS, self.world:getSolverSubsteps())
    ShipFlightSystem:update()
    self.world:update(self.stepS)
    DormantShipSystem:onPreSim(self.event)
end

---Updates with no time passing until an order's plan has come back; no ship moves.
---@param order Entity
function FarFlightTest:awaitPlan(order)
    local start = InstantTime.Now()
    repeat
        Nav.update(0)
    until Nav.status(order) ~= Enums.NavOrderStatus.Planning
        or InstantTime.Now():durationSince(start) > PLAN_WAIT_S * 1000
end

---A freighter beside the first station, pointing down the leg.
---@param acrossM number
---@return { entity: Entity, rb: RigidBody }
function FarFlightTest:spawn(acrossM)
    local ship = FlightScene.spawnShip(self.world, Position(units(acrossM), 0, units(START_M)),
        { profile = FlightProfileRegistry:get(PROFILE), radius = units(RADIUS_M) })
    ship.rb:setRot(Quat.FromLook(Vec3f(0, 0, 1), Vec3f(0, 1, 0)))
    DormantShipSystem:allow(ship.entity)
    return ship
end

---Where a ship is, in the scene or not.
---@param ship { rb: RigidBody }
---@return Position
local function at(ship) return ship.rb:getPos() end

---@return number metres
local function apart(a, b) return at(a):distance(at(b)) / units(1) end

---@param ship { entity: Entity }
---@param far boolean
local function setFar(ship, far)
    if far == DormantShipSystem:isDormant(ship.entity) then return end
    if far then DormantShipSystem:sleep(ship.entity) else DormantShipSystem:wake(ship.entity) end
end

---@param ship { entity: Entity }
---@param target Entity
---@return Entity order
function FarFlightTest:send(ship, target)
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = target })
    self:awaitPlan(order)
    return order
end

function FarFlightTest:despawn(...)
    for _, ship in ipairs({ ... }) do setFar(ship, false) end
    FlightScene.despawn(self.world, { ... })
    self.world:update(STEP)
end

---Logs, for a ship that has come back into the scene, its drive then and when its plan came. The flight here
---runs far faster than real time, so a plan that takes milliseconds is seconds of flight.
---@param name string
---@param woke { at: number, clock: InstantTime, state: string, mult: number }
---@param drive TravelDriveComponent
---@param seconds number Since they set off
local function logWake(name, woke, drive, seconds)
    Log.Info("FarFlightTest: %s: back after %.1f s with its drive %s x%.4g; its plan came %.1f s of flight "
        .. "(%.0f ms) later, the drive then %s x%.4g", name, woke.at, woke.state, woke.mult, seconds - woke.at,
        InstantTime.Now():durationSince(woke.clock), drive:getState(), drive:getCurrentMult())
end

---Two ships side by side to the other station, one in the scene all the way.
---@param name string
---@param isFar fun(seconds: number): boolean Whether the other is virtual so long after they set off
---@param docks boolean|nil Whether the other is on its way to a port of the station
function FarFlightTest:flyBeside(name, isFar, docks)
    local flown, other = self:spawn(0), self:spawn(ACROSS_M)
    if docks then other.entity:add(Docking(self.to.entity.id, 1)) end
    local estimated = Nav.estimate(flown.entity, self.to.entity).time
    local orders = { self:send(flown, self.to.entity), self:send(other, self.to.entity) }
    local drive = flown.entity:get(ConstructComponents.TravelDrive)
    local arrived, seconds, most, mostAt, was = {}, 0, 0, 0, at(flown):distance(at(self.to))
    local otherDrive, woke = other.entity:get(ConstructComponents.TravelDrive), nil
    while not (arrived[1] and arrived[2]) and seconds < FLIGHT_S do
        local wasFar = DormantShipSystem:isDormant(other.entity)
        setFar(other, not arrived[2] and isFar(seconds))
        if wasFar and not DormantShipSystem:isDormant(other.entity) then
            woke = { at = seconds, clock = InstantTime.Now(), state = otherDrive:getState(),
                mult = otherDrive:getCurrentMult() }
        end
        self:step()
        seconds = seconds + STEP
        if woke and Nav.status(orders[2]) ~= Enums.NavOrderStatus.Planning then
            logWake(name, woke, otherDrive, seconds)
            woke = nil
        end
        for i, order in ipairs(orders) do
            if not arrived[i] and Nav.status(order) == Enums.NavOrderStatus.Done then arrived[i] = seconds end
        end
        local left = at(flown):distance(at(self.to))
        local speed = (was - left) / STEP
        was = left
        if drive:isActive() and speed > 0 then
            local off = math.abs(at(other):distance(at(self.to)) - left) / speed
            if off > most then most, mostAt = off, seconds end
        end
    end
    Log.Info("FarFlightTest: %s: in the scene %.1f s, the other %.1f s (estimated %.1f s), apart at most "
        .. "%.1f s of flight, %.0f s after they set off", name, arrived[1] or -1, arrived[2] or -1, estimated, most, mostAt)
    if self:check(arrived[1] and arrived[2], "%s: both arrive", name) then
        self:check(most <= APART_S, "%s: they stay within seconds of flight of each other (%.1f s apart after %.0f s)",
            name, most, mostAt)
        for i, who in ipairs({ "the one in the scene", "the other" }) do
            self:check(math.abs(arrived[i] - estimated) <= AS_ESTIMATED * estimated,
                "%s: %s arrives as estimated (%.1f s against %.1f s)", name, who, arrived[i], estimated)
        end
    end
    for _, order in ipairs(orders) do Nav.cancelAndRelease(order) end
    self:step()
    self:despawn(flown, other)
end

---A leader and an escort on its slot, virtual from the start, come back into the scene under way.
function FarFlightTest:flyWing()
    local leader, escort = self:spawn(0), self:spawn(ACROSS_M)
    self.world:update(STEP)
    local slot = Nav.slotPoint(leader.entity, { x = units(ACROSS_M), y = 0, z = -units(ACROSS_M) })
    escort.rb:setPos(Position(slot.x, slot.y, slot.z))
    self.world:update(STEP)
    local order = self:send(leader, self.to.entity)
    local follow = Nav.order(escort.entity, Nav.Orders.Follow { target = leader.entity,
        offset = Vec3d(ACROSS_M, 0, -ACROSS_M) })
    setFar(leader, true)
    setFar(escort, true)
    local seconds, far, near = 0, 0, 0
    while Nav.status(order) ~= Enums.NavOrderStatus.Done and seconds < FLIGHT_S do
        if seconds >= 60 then
            setFar(leader, false)
            setFar(escort, false)
        end
        self:step()
        seconds = seconds + STEP
        local off = apart(leader, escort)
        if seconds < 60 then far = math.max(far, off) else near = math.max(near, off) end
    end
    Log.Info("FarFlightTest: a wing: %.1f s, the escort at most %.0f m from its leader while virtual, %.0f m after",
        seconds, far, near)
    self:check(Nav.status(order) == Enums.NavOrderStatus.Done, "the leader of a wing that comes back under way arrives")
    self:check(far <= WITH_M, "a virtual escort stays with its leader (%.0f m)", far)
    self:check(near <= WITH_M, "and flies on with it in the scene (%.0f m)", near)
    Nav.cancelAndRelease(order)
    Nav.cancelAndRelease(follow)
    self:step()
    self:despawn(leader, escort)
end

---A ship escorts a cargo ship as a player does: it flies to it, again whenever it is there. The cargo ship is virtual
---when it is far from it, as it would be from the player's camera.
function FarFlightTest:flyEscort()
    local cargo, guard = self:spawn(0), self:spawn(ACROSS_M)
    local order = self:send(cargo, self.to.entity)
    local chase = self:send(guard, cargo.entity)
    local seconds, most, switches = 0, 0, 0
    while Nav.status(order) ~= Enums.NavOrderStatus.Done and seconds < FLIGHT_S do
        local off, wasFar = apart(cargo, guard) * units(1), DormantShipSystem:isDormant(cargo.entity)
        setFar(cargo, off > (wasFar and DormantShipSystem.wakeRange or DormantShipSystem.sleepRange))
        if DormantShipSystem:isDormant(cargo.entity) ~= wasFar then switches = switches + 1 end
        if chase:get(Nav.Components.OrderStatus):hasEnded() then
            Nav.release(chase)
            chase = Nav.order(guard.entity, Nav.Orders.MoveTo { target = cargo.entity })
        end
        self:step()
        seconds = seconds + STEP
        most = math.max(most, apart(cargo, guard))
    end
    local arrivedOff, waited = apart(cargo, guard), 0
    while apart(cargo, guard) > GUARDS_M and waited < FLIGHT_S do
        self:step()
        waited = waited + STEP
    end
    Log.Info("FarFlightTest: an escort: the cargo ship arrives after %.1f s, %d switches; its escort is then %.0f km off "
        .. "(at most %.0f km on the way) and within %.0f km %.1f s later", seconds, switches, arrivedOff / 1000,
        most / 1000, GUARDS_M / 1000, waited)
    self:check(Nav.status(order) == Enums.NavOrderStatus.Done, "the escorted cargo ship arrives")
    self:check(arrivedOff <= GUARDS_M, "its escort is with it as it arrives (%.0f km off)", arrivedOff / 1000)
    Nav.cancelAndRelease(order)
    Nav.cancelAndRelease(chase)
    self:step()
    self:despawn(cargo, guard)
end

---A virtual ship is hit under its drive and comes back a moment later.
---@param name string
---@param farAt number How long after it sets out it goes virtual (seconds)
function FarFlightTest:flyHit(name, farAt)
    local ship = self:spawn(0)
    local order = self:send(ship, self.to.entity)
    local drive, seconds = ship.entity:get(ConstructComponents.TravelDrive), 0
    local function fly(untilS)
        while seconds < untilS do
            setFar(ship, seconds >= farAt)
            self:step()
            seconds = seconds + STEP
        end
    end
    fly(farAt + 40)
    self:check(drive:isActive(), "%s: the drive of a virtual ship under way runs (%s)", name, drive:getState())
    drive:setStrength(1)
    TravelDriveSystem:onHit(ship.entity, HIT_S / Config.game.travelDrive.chargeRequired, 0, false)
    fly(farAt + 40 + HIT_BACK_S)
    setFar(ship, false)
    local missing = drive:getLostCharge()
    Log.Info("FarFlightTest: %s: hit for %.1f s of charge, back %.1f s later with its drive %s, %.2f s missing", name,
        HIT_S, HIT_BACK_S, drive:getState(), missing)
    -- (what it makes good counts from its last decision before the hit, a fraction of a second)
    self:check(drive:isActive() and missing <= HIT_S - HIT_BACK_S + STEP and missing >= HIT_S - HIT_BACK_S - 0.5,
        "%s: the charge is missing as it comes back (%.2f s)", name, missing)
    Nav.cancelAndRelease(order)
    self:step()
    self:despawn(ship)
end

---A follower some way behind its leader goes virtual with it, both under their drives.
---@param farStep number How long a step is from then on (seconds)
function FarFlightTest:flyFollower(farStep)
    local leader, follower = self:spawn(0), self:spawn(ACROSS_M)
    local slot = Nav.slotPoint(leader.entity, { x = 0, y = 0, z = -units(BEHIND_M) })
    follower.rb:setPos(Position(slot.x, slot.y, slot.z))
    self.world:update(STEP)
    local arrivals = { [leader.entity.id] = {}, [follower.entity.id] = {} }
    local unsubscribe = JumpEvents:subscribe(function(kind, ship)
        local list = kind == JumpEvents.Arrive and arrivals[ship.id]
        if list then list[#list + 1] = apart(leader, follower) end
    end)
    local order = self:send(leader, self.to.entity)
    local follow = Nav.order(follower.entity, Nav.Orders.Follow { target = leader.entity,
        offset = Vec3d(0, 0, -BEHIND_M) })
    local drives = { leader.entity:get(ConstructComponents.TravelDrive),
        follower.entity:get(ConstructComponents.TravelDrive) }
    local seconds, far, off, most = 0, false, 0, 0
    while Nav.status(order) ~= Enums.NavOrderStatus.Done and seconds < FLIGHT_S do
        if not far and drives[1]:isActive() and drives[2]:isActive() and drives[1]:getCurrentMult() > 100 then
            far, off = true, apart(leader, follower)
            setFar(leader, true)
            setFar(follower, true)
        end
        local stepS = far and farStep or STEP
        self:step(stepS)
        seconds = seconds + stepS
        if far then most = math.max(most, apart(leader, follower)) end
    end
    for _ = 1, 5 / farStep do self:step(farStep) end
    unsubscribe()
    local own, its = arrivals[leader.entity.id], arrivals[follower.entity.id]
    Log.Info("FarFlightTest: a follower, in steps of %.3f s: virtual %.0f m behind, then %.0f m at most; the leader "
        .. "arrives after %.1f s; %d arrivals of the leader, %d of the follower, the first %.0f m from it", farStep,
        off, most, seconds, #own, #its, its[1] or -1)
    self:check(far and off > BESIDE_M, "a follower goes virtual behind its leader, both under way (%.0f m)",
        off)
    self:check(most <= off + BESIDE_M, "it keeps up with its leader (%.0f m at most)", most)
    self:check(#its == 1 and its[1] <= BESIDE_M, "it reports one arrival, beside its leader (%d, %.0f m off)", #its,
        its[1] or -1)
    self:check(#own == 1, "its leader reports one arrival (%d)", #own)
    Nav.cancelAndRelease(order)
    Nav.cancelAndRelease(follow)
    self:step()
    self:despawn(leader, follower)
end

---A virtual ship far behind its leader catches up with it, in long steps.
function FarFlightTest:catchUp()
    local leader, follower = self:spawn(0), self:spawn(ACROSS_M)
    follower.rb:setPos(Position(units(FAR_BEHIND_M), 0, units(START_M)))
    self.world:update(STEP)
    local order = self:send(leader, self.to.entity)
    local follow = Nav.order(follower.entity, Nav.Orders.Follow { target = leader.entity,
        offset = Vec3d(0, 0, -BEHIND_M) })
    setFar(leader, true)
    setFar(follower, true)
    local seconds, caught, after = 0, nil, 0
    while Nav.status(order) ~= Enums.NavOrderStatus.Done and seconds < FLIGHT_S do
        self:step(LONG_STEP)
        seconds = seconds + LONG_STEP
        local off = apart(leader, follower)
        if not caught and off <= BESIDE_M then caught = seconds end
        if caught then after = math.max(after, off) end
    end
    Log.Info("FarFlightTest: catching up from %.0f km behind, in steps of %.3f s: beside its leader after %.1f of "
        .. "%.1f s, %.0f m off at most from then on", FAR_BEHIND_M / 1000, LONG_STEP, caught or -1, seconds, after)
    self:check(caught ~= nil and caught < seconds / 3 and after <= BESIDE_M,
        "a virtual ship catches up with its leader and stays with it (after %.1f s, then %.0f m)", caught or -1, after)
    Nav.cancelAndRelease(order)
    Nav.cancelAndRelease(follow)
    self:step()
    self:despawn(leader, follower)
end

function FarFlightTest:onInit()
    self.passed, self.failed = 0, 0
    self.stepS = STEP
    self.event = { deltaTime = function() return self.stepS end }
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    DormantShipSystem:attach(self.world, nil)
    -- The test says who is virtual; with no camera the system would have every ship be.
    DormantShipSystem.untilCheck = math.huge
    self.from = FlightScene.spawnStation(self.world, Position(0, 0, 0), units(STATION_M))
    self.to = FlightScene.spawnStation(self.world, Position(0, 0, units(LEG_M)), units(STATION_M))

    self:flyBeside("virtual at once", function() return true end)
    self:flyBeside("virtual from the middle on", function(seconds) return seconds >= 80 end)
    self:flyBeside("virtual for a part", function(seconds) return seconds >= 40 and seconds < 70 end)
    local function toAndFro(seconds) return seconds >= 20 and seconds % 20 < 10 end
    self:flyBeside("to and fro", toAndFro)
    self:flyBeside("to and fro, to a port", toAndFro, true)
    self:flyWing()
    self:flyEscort()
    self:flyHit("hit, virtual at once", 0)
    self:flyHit("hit, virtual on the way", 40)
    self:flyFollower(STEP)
    self:flyFollower(LONG_STEP)
    self:catchUp()

    DormantShipSystem.untilCheck = 0
    DormantShipSystem:clear()
    FlightScene.despawn(self.world, { self.from, self.to })
    GravityWellSystem:refreshStations()
    Nav.detach()
    Log.Info("FarFlightTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return FarFlightTest

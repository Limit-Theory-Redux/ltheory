-- Checks the arrival facing of a MoveTo order (`arriveFacing`): the nose at the end of the order when
-- the ship comes from in front of, beside and behind its target, with each form of the facing, with
-- shared targets and without a facing; and the specs that are refused.
-- The simulation is stepped by hand with `Nav.update`. Logs each failed check and ends with a failure
-- exit code.

local Application         = require("States.Application")
local Registry            = require("Core.ECS.Registry")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local DockingComponents   = require("Modules.Docking.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem   = require("Modules.Constructs.Systems.TravelDriveSystem")
local Nav                 = require("Modules.Navigation")
local NavigationComponents = require("Modules.Navigation.Components")
local ArrivalFacing       = require("Shared.Helpers.ArrivalFacing")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local FlightScene         = require("States.App.Tests.Support.FlightScene")
local NavConfig           = require("Config.Navigation.NavConfig")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

---@class NavigationArrivalFacingTest: Application
local ArrivalFacingTest = Subclass("NavigationArrivalFacingTest", Application)

local Status = Enums.NavOrderStatus

local STEP = 1 / 60
-- A bound that turns a flight that never ends into a failure.
local MAX_FLIGHT_S = 300

-- Metres: a station's radius, and the speed (a second) a braking ship may regain.
local STATION_M, REGAINED_M = 3000, 10
-- Seconds at its top speed: the way to its approach point on which the ship's braking is watched. It
-- begins after the corner onto the last leg (`NavConfig.approachGateS`), out of which the ship picks up speed.
local BRAKING_S = 5 / 3
-- Station radii from the centre to the stop in front of a port.
local PORT_RADII = 1.6
-- In station radii: how far from its place a ship may stop.
local PORT_REACH = 0.1
-- Seconds: the longest flight to a stop whose direction points back at the ship. It takes about 40.
local REVERSED_S = 60

---@return gameunit
local function metres(n) return ScaleConfig:toGameUnits(n, "starSystem") end

-- Game units: the target's distance along x from the origin, and its radius.
local BODY_AT     = 100
local BODY_RADIUS = 10
-- Ship starts round the target. A station's approach point is ahead of its nose, which is -z.
local FRONT  = { BODY_AT, 0, -100 }
local SIDE   = { 0, 0, 0 }
local BEHIND = { BODY_AT, 10, 100 }

function ArrivalFacingTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("NavigationArrivalFacingTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---@param marker table A component class
---@param at number[]|nil
---@return { entity: Entity, rb: RigidBody }
function ArrivalFacingTest:body(marker, at)
    at = at or { BODY_AT, 0, 0 }
    local body = FlightScene.spawnBody(self.world, Position(at[1], at[2], at[3]), BODY_RADIUS)
    if marker then body.entity:add(marker()) end
    self.world:update(STEP)
    return body
end

---@param at number[]
---@return { entity: Entity, rb: RigidBody }
function ArrivalFacingTest:ship(at)
    local ship = FlightScene.spawnShip(self.world, Position(at[1], at[2], at[3]))
    self.world:update(STEP)
    return ship
end

function ArrivalFacingTest:despawn(things)
    FlightScene.despawn(self.world, things)
    self.world:update(STEP)
end

function ArrivalFacingTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
end

---Flies the orders until all have ended.
---@param orders Entity[]
---@return boolean done Whether every order is done
---@return number seconds How long they flew
function ArrivalFacingTest:fly(orders)
    local steps = 0
    for _ = 1, math.floor(MAX_FLIGHT_S / STEP) do
        local ended = true
        for _, order in ipairs(orders) do
            local status = Nav.status(order)
            ended = ended and (status == Status.Done or status == Status.Failed)
        end
        if ended then break end
        self:step()
        steps = steps + 1
    end
    Log.Info("NavigationArrivalFacingTest: flown %.0f s", steps * STEP)
    local done = true
    for _, order in ipairs(orders) do done = done and Nav.status(order) == Status.Done end
    return done, steps * STEP
end

---@return number degrees The angle between the ship's nose and the direction (dx, dy, dz)
local function noseAngle(ship, dx, dy, dz)
    local nose = ship.rb:getRot():getForward()
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    local cos = (nose.x * dx + nose.y * dy + nose.z * dz) / length
    return math.deg(math.acos(math.max(-1, math.min(1, cos))))
end

---@return number degrees The angle between the ship's nose and the line to `entity`
local function angleTo(ship, entity)
    local from, to = ship.rb:getPos(), EntityPosition.Get(entity)
    return noseAngle(ship, to.x - from.x, to.y - from.y, to.z - from.z)
end

---@param name string
---@param angle number degrees
function ArrivalFacingTest:checkAligned(name, angle)
    Log.Info("NavigationArrivalFacingTest: %s nose off by %.2f degrees", name, angle)
    -- The turn stops at the tolerance; the margin covers the drift of the last step.
    self:check(angle <= 2 * ArrivalFacing.ALIGN_DEG, name .. ": the nose is on it", string.format("%.2f", angle))
end

---One ship flies to one target and ends with its nose on `lookAt` (the target when nil).
function ArrivalFacingTest:caseLookAt(name, marker, start, other)
    local body = self:body(marker)
    local third = other and self:body(nil, other)
    local ship = self:ship(start)
    local lookAt = third and third.entity or body.entity
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = body.entity, arriveFacing = { lookAt = lookAt } })
    self:check(self:fly({ order }), name .. ": the order is done")
    self:checkAligned(name, angleTo(ship, lookAt))
    Nav.release(order)
    self:despawn({ ship, body, third })
end

function ArrivalFacingTest:caseShared()
    local body = self:body(CelestialComponents.Asteroid)
    local ships = { self:ship(SIDE), self:ship({ 0, 0, 20 }) }
    local orders = {}
    for i, ship in ipairs(ships) do
        orders[i] = Nav.order(ship.entity,
            Nav.Orders.MoveTo { target = body.entity, arriveFacing = { lookAt = body.entity } })
    end
    self:check(self:fly(orders), "a shared asteroid: the orders are done")
    for i, ship in ipairs(ships) do
        self:checkAligned("a shared asteroid, ship " .. i, angleTo(ship, body.entity))
        Nav.release(orders[i])
    end
    self:despawn({ ships[1], ships[2], body })
end

function ArrivalFacingTest:caseDirection()
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = Position(BODY_AT, 0, 0), arriveFacing = { direction = Vec3d(0, 1, 1) },
    })
    self:check(self:fly({ order }), "a world direction: the order is done")
    self:checkAligned("a world direction", noseAngle(ship, 0, 1, 1))
    Nav.release(order)
    self:despawn({ ship })
end

---A station of real size, reached at speed: once the ship has begun to brake at the end it goes on
---braking to the end of the order, without coming back to its stop.
function ArrivalFacingTest:caseBrakesOnce()
    local radius = metres(STATION_M)
    local body = FlightScene.spawnBody(self.world, Position(0, 0, 0), radius)
    body.entity:add(ConstructComponents.SpaceStation())
    local ship = self:ship({ 6 * radius, 0, 0 })
    local order = Nav.order(ship.entity,
        Nav.Orders.MoveTo { target = body.entity, arriveFacing = { lookAt = body.entity } })
    -- The station's approach point: ahead of its nose, which is -z.
    local goal = Position(0, 0, -NavConfig.approachRadii.station * radius)
    local watched = BRAKING_S * ConstructComponents.FlightProfile.ProfileOf(ship.entity).maxSpeed
    local slowest, regained = math.huge, 0
    for _ = 1, math.floor(MAX_FLIGHT_S / STEP) do
        if Nav.status(order) == Status.Done then break end
        self:step()
        if ship.rb:getPos():distance(goal) < watched then
            local speed = ship.rb:getVelocity():length()
            slowest = math.min(slowest, speed)
            regained = math.max(regained, speed - slowest)
        end
    end
    self:check(Nav.status(order) == Status.Done, "braking: the order is done")
    self:check(slowest < math.huge, "braking: the ship came to its stop")
    self:check(regained <= metres(REGAINED_M), "braking: the ship does not speed up again",
        string.format("%.1f m/s", regained / metres(1)))
    self:checkAligned("braking", angleTo(ship, body.entity))
    Nav.release(order)
    self:despawn({ ship, body })
end

---A stop in front of a docking port on the station's right, nose to the station: the ship comes onto
---the port's axis by itself, so it has nothing left to turn where it stops.
---@param start number[] In station radii from its centre
function ArrivalFacingTest:casePort(name, start)
    local radius = metres(STATION_M)
    local body = FlightScene.spawnBody(self.world, Position(0, 0, 0), radius)
    body.entity:add(ConstructComponents.SpaceStation())
    local ship = self:ship({ start[1] * radius, start[2] * radius, start[3] * radius })
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = body.entity,
        approach = { kind = Enums.ApproachKind.Point, offsetRadii = { right = PORT_RADII, up = 0, forward = 0 } },
        arriveFacing = { relativeDirection = Vec3d(-1, 0, 0) },
    })
    local turned, steps = false, 0
    for _ = 1, math.floor(MAX_FLIGHT_S / STEP) do
        if Nav.status(order) == Status.Done then break end
        self:step()
        steps = steps + 1
        local flight = order:get(NavigationComponents.OrderFlight)
        if flight and flight.turnRevision and not turned then
            turned = true
            Log.Info("NavigationArrivalFacingTest: %s turns where it stopped, nose off by %.1f degrees", name,
                noseAngle(ship, -1, 0, 0))
        end
    end
    Log.Info("NavigationArrivalFacingTest: %s flown %.0f s", name, steps * STEP)
    self:check(Nav.status(order) == Status.Done, name .. ": the order is done")
    self:check(not turned, name .. ": nothing is left to turn at the stop")
    self:checkAligned(name, noseAngle(ship, -1, 0, 0))
    Nav.release(order)
    self:despawn({ ship, body })
end

---A stop whose direction points back at the ship: it stops and turns round there, without a detour.
function ArrivalFacingTest:caseReversed()
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = Position(BODY_AT, 0, 0), arriveFacing = { direction = Vec3d(-1, 0, 0) },
    })
    local done, seconds = self:fly({ order })
    self:check(done, "a direction back at the ship: the order is done")
    self:check(seconds <= REVERSED_S, "a direction back at the ship: it does not linger",
        string.format("%.0f s", seconds))
    self:checkAligned("a direction back at the ship", noseAngle(ship, -1, 0, 0))
    Nav.release(order)
    self:despawn({ ship })
end

---The autopilot at a station: it stops where a ship waits outside the free port nearest the ship,
---nose into the port; with every port held it stops at the asteroid's stand-off.
---@param held boolean Whether another ship holds every port
---@param bay DockingPort|nil The station's only port, in place of the default ring
function ArrivalFacingTest:caseAutopilot(name, held, bay)
    local radius = metres(STATION_M)
    local body = FlightScene.spawnBody(self.world, Position(0, 0, 0), radius)
    body.entity:add(ConstructComponents.SpaceStation())
    local ports = DockingComponents.DockingPorts()
    body.entity:add(ports)
    if bay then ports.ports = { bay } end
    -- The second of the default ring's ports is out along the station's right.
    local port = ports:getPort(bay and 1 or 2)
    local mouth, wait = port.offsetRadii, port.approachRadii
    local ship = self:ship({ 6 * radius, 0, radius })
    if held then
        for index, other in ipairs(ports:getPorts()) do
            local holder = self:ship({ 0, index * radius, 6 * radius })
            holder.entity:add(DockingComponents.Docking(body.entity.id, index))
            other.occupant = holder.entity.id
        end
    end
    ship.entity:add(ConstructComponents.AutoPilot())
    AutoPilotSystem:engage(ship.entity, body.entity)
    local order = ship.entity:get(ConstructComponents.AutoPilot):getOrder()
    for _ = 1, math.floor(MAX_FLIGHT_S / STEP) do
        if Nav.status(order) == Status.Done then break end
        self:step()
    end
    self:check(Nav.status(order) == Status.Done, name .. ": the order is done")
    local at, rot = ship.rb:getPos(), body.rb:getRot()
    if held then
        local standOff = NavConfig.approachRadii.asteroid * radius
        local distance = at:distance(body.rb:getPos())
        -- A stand-off counts as reached within `arrivalShare` of the gap between the hulls.
        local reach = NavConfig.arrivalShare * (standOff - radius)
        self:check(math.abs(distance - standOff) <= reach, name .. ": it stops at the stand-off",
            string.format("%.2f radii", distance / radius))
        self:checkAligned(name, angleTo(ship, body.entity))
    else
        local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
        local function inWorld(r, u, f)
            return right.x * r + up.x * u + forward.x * f,
                right.y * r + up.y * u + forward.y * f,
                right.z * r + up.z * u + forward.z * f
        end
        local x, y, z = inWorld(wait.right, wait.up, wait.forward)
        local place = Position(x * radius, y * radius, z * radius)
        self:check(at:distance(place) <= PORT_REACH * radius, name .. ": it stops outside the port",
            string.format("%.2f radii away", at:distance(place) / radius))
        self:checkAligned(name, noseAngle(ship,
            inWorld(mouth.right - wait.right, mouth.up - wait.up, mouth.forward - wait.forward)))
    end
    Nav.release(order)
    self:despawn({ ship, body })
end

---The target's own axes: its forward after a quarter turn about up.
function ArrivalFacingTest:caseRelative()
    local body = self:body(ConstructComponents.SpaceStation)
    body.rb:setRot(Quat.FromAxisAngle(Vec3f(0, 1, 0), math.pi / 2))
    self.world:update(STEP)
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = body.entity, arriveFacing = { relativeDirection = Vec3d(0, 0, -1) },
    })
    self:check(self:fly({ order }), "a relative direction: the order is done")
    local forward = body.rb:getRot():getForward()
    self:checkAligned("a relative direction", noseAngle(ship, -forward.x, -forward.y, -forward.z))
    Nav.release(order)
    self:despawn({ ship, body })
end

---@return number degrees The angle between the ship's up and the part of (dx, dy, dz) across its nose
local function upAngle(ship, dx, dy, dz)
    local rot = ship.rb:getRot()
    local nose, up = rot:getForward(), rot:getUp()
    local along = dx * nose.x + dy * nose.y + dz * nose.z
    local x, y, z = dx - along * nose.x, dy - along * nose.y, dz - along * nose.z
    local cos = (up.x * x + up.y * y + up.z * z) / math.sqrt(x * x + y * y + z * z)
    return math.deg(math.acos(math.max(-1, math.min(1, cos))))
end

---@param name string
---@param angle number degrees
function ArrivalFacingTest:checkRolled(name, angle)
    Log.Info("NavigationArrivalFacingTest: %s up off by %.2f degrees", name, angle)
    self:check(angle <= 2 * ArrivalFacing.ALIGN_DEG, name .. ": the up is on it", string.format("%.2f", angle))
end

---A facing with an up also turns the ship about its nose, in world axes and in the target's.
function ArrivalFacingTest:caseRoll()
    local body = self:body(ConstructComponents.SpaceStation)
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = body.entity, arriveFacing = { lookAt = body.entity, up = Vec3d(0, -1, 0) },
    })
    self:check(self:fly({ order }), "an upside-down up: the order is done")
    self:checkAligned("an upside-down up", angleTo(ship, body.entity))
    self:checkRolled("an upside-down up", upAngle(ship, 0, -1, 0))
    Nav.release(order)
    self:despawn({ ship, body })

    -- The target rolled a quarter turn about its forward: its up is no longer the world's.
    body = self:body(ConstructComponents.SpaceStation)
    body.rb:setRot(Quat.FromAxisAngle(Vec3f(0, 0, 1), math.pi / 2))
    self.world:update(STEP)
    ship = self:ship(SIDE)
    order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = body.entity, arriveFacing = { relativeDirection = Vec3d(0, 0, 1), up = Vec3d(0, 1, 0) },
    })
    self:check(self:fly({ order }), "a relative up: the order is done")
    local rot = body.rb:getRot()
    local forward, up = rot:getForward(), rot:getUp()
    self:checkAligned("a relative up", noseAngle(ship, forward.x, forward.y, forward.z))
    self:checkRolled("a relative up", upAngle(ship, up.x, up.y, up.z))
    Nav.release(order)
    self:despawn({ ship, body })

    -- An up along the direction has no roll angle: the order still ends.
    ship = self:ship(SIDE)
    order = Nav.order(ship.entity, Nav.Orders.MoveTo {
        target = Position(BODY_AT, 0, 0), arriveFacing = { direction = Vec3d(0, 1, 0), up = Vec3d(0, 1, 0) },
    })
    self:check(self:fly({ order }), "an up along the nose: the order is done")
    self:checkAligned("an up along the nose", noseAngle(ship, 0, 1, 0))
    Nav.release(order)
    self:despawn({ ship })
end

---Without a facing the ship is left as it arrives.
function ArrivalFacingTest:caseUnset()
    local body = self:body(ConstructComponents.SpaceStation)
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = body.entity })
    self:check(self:fly({ order }), "no facing: the order is done")
    Log.Info("NavigationArrivalFacingTest: no facing: nose off the station by %.2f degrees", angleTo(ship, body.entity))
    Nav.release(order)
    self:despawn({ ship, body })
end

---A faced target that is gone leaves the order to end as it arrives.
function ArrivalFacingTest:caseGone()
    local body = self:body(CelestialComponents.Asteroid)
    local third = self:body(nil, { 0, 50, 0 })
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity,
        Nav.Orders.MoveTo { target = body.entity, arriveFacing = { lookAt = third.entity } })
    self:step()
    self:despawn({ third })
    self:check(self:fly({ order }), "a faced target that is gone: the order is done")
    Nav.release(order)
    self:despawn({ ship, body })
end

---A retarget takes the new target's facing, or none.
function ArrivalFacingTest:caseRetarget()
    local first = self:body(CelestialComponents.Asteroid)
    local second = self:body(CelestialComponents.Asteroid, { BODY_AT, 0, 80 })
    local ship = self:ship(SIDE)
    local order = Nav.order(ship.entity,
        Nav.Orders.MoveTo { target = first.entity, arriveFacing = { lookAt = first.entity } })
    self:step()
    Nav.retarget(order, second.entity, nil, { lookAt = second.entity })
    self:check(self:fly({ order }), "a retarget: the order is done")
    self:checkAligned("a retarget", angleTo(ship, second.entity))
    Nav.release(order)
    self:despawn({ ship, first, second })
end

function ArrivalFacingTest:caseRefused()
    local ship = self:ship(SIDE)
    local function refused(what, facing)
        local ok = pcall(function()
            Nav.order(ship.entity, Nav.Orders.MoveTo { target = Position(BODY_AT, 0, 0), arriveFacing = facing })
        end)
        self:check(not ok, what .. " is refused")
    end
    refused("a facing with no form", {})
    refused("a facing with two forms", { direction = Vec3d(1, 0, 0), lookAt = Position(0, 0, 0) })
    refused("a direction of no length", { direction = Vec3d(0, 0, 0) })
    refused("an up of no length", { direction = Vec3d(1, 0, 0), up = Vec3d(0, 0, 0) })
    refused("a relative direction to a point target", { relativeDirection = Vec3d(0, 0, 1) })
    self:despawn({ ship })
end

function ArrivalFacingTest:onInit()
    self.passed, self.failed = 0, 0

    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)

    local station, asteroid = ConstructComponents.SpaceStation, CelestialComponents.Asteroid
    self:caseLookAt("a station from in front", station, FRONT)
    self:caseLookAt("a station from the side", station, SIDE)
    self:caseLookAt("a station from behind", station, BEHIND)
    self:caseLookAt("an asteroid", asteroid, SIDE)
    self:caseLookAt("another object than the target", asteroid, SIDE, { BODY_AT, 80, 0 })
    self:caseShared()
    self:caseBrakesOnce()
    self:casePort("a port ahead", { 8, 0, 0 })
    self:casePort("a port from the side", { PORT_RADII, 0, -8 })
    self:casePort("a port from the far side", { -8, 0, 2 })
    self:casePort("a port from far off", { 3, 0, -40 })
    self:casePort("a port from close by", { 2, 0, -1 })
    self:caseReversed()
    self:caseAutopilot("the autopilot at a station", false)
    self:caseAutopilot("the autopilot at a full station", true)
    -- A bay on the flank of a long hull: its way out does not point away from the station's centre.
    self:caseAutopilot("the autopilot at a side bay", false, {
        offsetRadii = { right = 0.5, up = 0, forward = 0.8 },
        approachRadii = { right = 1.1, up = 0, forward = 0.8 },
    })
    self:caseRoll()
    self:caseDirection()
    self:caseRelative()
    self:caseUnset()
    self:caseGone()
    self:caseRetarget()
    self:caseRefused()

    Nav.detach()
    Log.Info("NavigationArrivalFacingTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ArrivalFacingTest

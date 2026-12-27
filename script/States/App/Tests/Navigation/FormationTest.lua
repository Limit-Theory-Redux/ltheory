-- Checks how ships that fly together keep out of each other's way:
--   * ships ordered to one station take places apart from each other, fly to them without touching,
--     and keep them while the others arrive or leave;
--   * a ship ordered later takes a free place and moves no one;
--   * a lone ship holds the centre; a change of target or a suspension gives the place up;
--   * a ship whose body left the physics world and came back is steered again.
-- The simulation is stepped by hand with `Nav.update`. Logs each failed check and ends with a failure
-- exit code.

local Application       = require("States.Application")
local Registry          = require("Core.ECS.Registry")
local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
local ShipFlightSystem  = require("Modules.Constructs.Systems.ShipFlightSystem")
local Nav               = require("Modules.Navigation")
local NavConfig         = require("Config.Navigation.NavConfig")
local ApproachPlaces    = require("Shared.Helpers.ApproachPlaces")
local PlanFlight        = require("Shared.Helpers.PlanFlight")
local FlightScene       = require("States.App.Tests.Support.FlightScene")
local ScaleConfig       = require("Config.Gen.UniverseScaleConfig")

---@class NavigationFormationTest: Application
local FormationTest = Subclass("NavigationFormationTest", Application)

local Status     = Enums.NavOrderStatus
local Components = Nav.Components

local STEP = 1 / 60
local SCALE = require("States.App.Tests.Support.FlightScale").factor()
-- A safety limit that turns a flight that never ends into a failure.
local MAX_FLIGHT_S = 240
-- Simulated seconds the ships fly before one is added or changed.
local UNDER_WAY_S = 2
-- Game units: a station far enough ahead for a flight, and short enough to fly without the drive.
local STATION_DISTANCE, STATION_RADIUS = 40 * SCALE, 10 * SCALE
-- Where the ships start, about one side of the station, in ship radii beside its line.
local STARTS = { { -12, 3 }, { -4, -5 }, { 4, 5 }, { 12, -3 } }
local ROUNDING = 1e-6
-- Where the follower's slot lies behind its leader, in ship radii.
local FOLLOWER_SLOT_RADII = 12
-- Ship radii a follower is moved aside from its slot: near enough that it goes on holding it.
local DISPLACED_RADII = 4

function FormationTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        -- Warn, not Error: Error raises, and a run should list every failed check.
        Log.Warn("NavigationFormationTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

function FormationTest:step()
    Nav.update(STEP)
    TravelDriveSystem:update(STEP)
    ShipFlightSystem:update()
    self.world:update(STEP)
end

---@param done fun(): boolean
---@param seconds number
---@param eachStep fun()|nil
---@return boolean reached
function FormationTest:flyUntil(done, seconds, eachStep)
    for _ = 1, math.floor(seconds / STEP) do
        if done() then return true end
        self:step()
        if eachStep then eachStep() end
    end
    return done()
end

---@param beside number[] Ship radii across and up from the line to the station
function FormationTest:ship(beside)
    local r = Config.game.shipHulls.scale[Enums.ShipHulls.Solo]
    local ship = FlightScene.spawnShip(self.world, Position(beside[1] * r, beside[2] * r, 0))
    self.world:update(STEP)
    ship.radius = PlanFlight.radiusOf(ship.entity)
    return ship
end

function FormationTest:station(x)
    local station = FlightScene.spawnBody(self.world, Position(x, 0, STATION_DISTANCE), STATION_RADIUS)
    self.world:update(STEP)
    return station
end

---@return ApproachPlace|nil
local function placeOf(order)
    return order:get(Components.OrderFlight).place
end

---Game units between two places of one target.
local function apart(a, b)
    local ax, ay, az = ApproachPlaces.offset(a)
    local bx, by, bz = ApproachPlaces.offset(b)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
end

function FormationTest:checkApart(orders, ships, name)
    for i = 1, #orders do
        local a = placeOf(orders[i])
        self:check(a ~= nil, name .. "each ship has a place")
        for j = i + 1, #orders do
            local b = placeOf(orders[j])
            if a and b then
                local least = NavConfig.approachSpread * math.max(ships[i].radius, ships[j].radius)
                self:check(apart(a, b) >= least * (1 - ROUNDING), name .. "the places are apart",
                    string.format("%.4f, at least %.4f", apart(a, b), least))
            end
        end
    end
end

function FormationTest:finish(orders, things)
    for _, order in ipairs(orders) do
        Nav.cancelAndRelease(order)
    end
    for _, thing in ipairs(things) do
        self.world:removeRigidBody(thing.rb)
        Registry:destroyEntity(thing.entity)
    end
    self.world:update(STEP)
end

---Ships ordered together: places apart, no contact on the way, each ends at its own, and none
---changes when another arrives or leaves.
function FormationTest:caseTogether()
    local name = "ships ordered together: "
    local station = self:station(0)
    local ships, orders = {}, {}
    for i, beside in ipairs(STARTS) do
        ships[i] = self:ship(beside)
        orders[i] = Nav.order(ships[i].entity, Nav.Orders.MoveTo { target = station.entity })
    end
    Nav.update(0)
    self:checkApart(orders, ships, name)
    local places = {}
    for i, order in ipairs(orders) do places[i] = placeOf(order) end

    -- One leaves under way.
    self:flyUntil(function() return false end, UNDER_WAY_S)
    Nav.cancel(orders[1])

    local moved, closest = false, math.huge
    local reached = self:flyUntil(function()
        for i = 2, #orders do
            if Nav.status(orders[i]) ~= Status.Done then return false end
        end
        return true
    end, MAX_FLIGHT_S, function()
        for i = 2, #orders do
            if Nav.status(orders[i]) ~= Status.Done and placeOf(orders[i]) ~= places[i] then moved = true end
            for j = i + 1, #ships do
                local gap = ships[i].rb:getPos():distance(ships[j].rb:getPos()) - ships[i].radius - ships[j].radius
                closest = math.min(closest, gap)
            end
        end
    end)
    self:check(reached, name .. "the ships arrive")
    self:check(not moved, name .. "a place stays while the order runs")
    self:check(closest > 0, name .. "the ships don't touch", string.format("gap %.4f", closest))
    self:finish(orders, { station, unpack(ships) })
end

---A ship ordered when others are under way takes a free place, and theirs stay.
function FormationTest:caseJoiner()
    local name = "a ship ordered later: "
    local station = self:station(0)
    local ships, orders = {}, {}
    local function add(i)
        ships[i] = self:ship(STARTS[i])
        orders[i] = Nav.order(ships[i].entity, Nav.Orders.MoveTo { target = station.entity })
    end
    add(1)
    Nav.update(0)
    local first = placeOf(orders[1])
    self:check(first and first.x == 0 and first.y == 0 and first.z == 0,name .. "a lone ship holds the centre")
    self:flyUntil(function() return false end, UNDER_WAY_S)
    add(2)
    Nav.update(0)
    local second = placeOf(orders[2])
    self:flyUntil(function() return false end, UNDER_WAY_S)
    add(3)
    add(4)
    Nav.update(0)
    self:checkApart(orders, ships, name)
    self:check(placeOf(orders[1]) == first and placeOf(orders[2]) == second, name .. "the held places stay")
    self:finish(orders, { station, unpack(ships) })
end

---A ship that joins from another side takes a place across its own approach, not along it: along
---it, its stop could lie where it already is.
function FormationTest:caseJoinerFromTheSide()
    local name = "a ship joining from the side: "
    local at, target = Position(0, 0, 0), 1
    local members = { { id = 1, position = Position(0, 0, 100), step = 1 } }
    ApproachPlaces.assign(members, at, target)
    -- From a little to -x, so that it takes that side and leaves +x, toward the third, free.
    members[2] = { id = 2, position = Position(-1, 0, 100), step = 1 }
    ApproachPlaces.assign(members, at, target)
    members[3] = { id = 3, position = Position(100, 0, 0), step = 1 }
    ApproachPlaces.assign(members, at, target)
    local x, y, z = ApproachPlaces.offset(members[3].place)
    self:check(math.abs(x) <= ROUNDING, name .. "the place is across its approach",
        string.format("%.4f along it", x))
    for i = 1, 2 do
        local hx, hy, hz = ApproachPlaces.offset(members[i].place)
        local gap = math.sqrt((x - hx) ^ 2 + (y - hy) ^ 2 + (z - hz) ^ 2)
        self:check(gap >= 1 - ROUNDING, name .. "the places are apart", string.format("%.4f", gap))
    end
end

---Ships of unlike sizes keep the larger step between them, ordered together or joining.
function FormationTest:caseUnlikeSizes()
    local name = "ships of unlike sizes: "
    local at, target = Position(0, 0, 0), 1
    local large, small = 20, 1
    local function check(members, stage)
        ApproachPlaces.assign(members, at, target)
        for i = 1, #members do
            for j = i + 1, #members do
                local a, b = members[i], members[j]
                local least = math.max(a.step, b.step)
                local gap = apart(a.place, b.place)
                self:check(gap >= least * (1 - ROUNDING), name .. stage,
                    string.format("%.4f, at least %.4f", gap, least))
            end
        end
    end
    local members = {}
    for i = 1, 9 do
        members[i] = { id = i, position = Position((i - 1) % 3, math.floor((i - 1) / 3), 100),
            step = i == 5 and large or small }
    end
    check(members, "together")
    members[10] = { id = 10, position = Position(-1, 0, 100), step = small }
    check(members, "a small one joins")
    members[11] = { id = 11, position = Position(1, 0, 100), step = 2 * large }
    check(members, "a large one joins")
end

---A place belongs to a target and to a running order.
function FormationTest:caseGivenUp()
    local name = "a change: "
    local near, other = self:station(0), self:station(STATION_DISTANCE)
    local ship = self:ship(STARTS[1])
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = near.entity })
    Nav.update(0)
    local place = placeOf(order)
    self:check(place and place.target == near.entity.id, name .. "the place is by the target")

    Nav.retarget(order, other.entity)
    Nav.update(0)
    local next = placeOf(order)
    self:check(next and next.target == other.entity.id, name .. "a new target gives a new place")

    local first = Nav.order(ship.entity, Nav.Orders.Hold { priority = Enums.NavOrderPriority.Urgent })
    Nav.update(0)
    self:check(Nav.status(order) == Status.Suspended and placeOf(order) == nil,
        name .. "a suspended order has no place")
    Nav.cancel(first)
    -- One update ends the Hold, the next gives the ship back.
    Nav.update(0)
    Nav.update(0)
    self:check(placeOf(order) ~= nil, name .. "a resumed order takes a place")

    Nav.retarget(order, Position(0, 0, STATION_DISTANCE))
    Nav.update(0)
    self:check(placeOf(order) == nil, name .. "a point has no places")
    self:finish({ first, order }, { near, other, ship })
end

---A ship whose body left the physics world and came back is steered again, from the new body.
function FormationTest:caseBodyBack()
    local name = "a body taken out and put back: "
    local ship = self:ship({ 0, 0 })
    local order = Nav.order(ship.entity, Nav.Orders.MoveTo { target = Position(0, 0, STATION_DISTANCE) })
    self:flyUntil(function() return false end, UNDER_WAY_S)
    self.world:removeRigidBody(ship.rb)
    self.world:addRigidBody(ship.rb)
    self:step()
    self:check(ship.entity:get(Components.NavAgent) == nil, name .. "the old agent is dropped")
    local from = ship.rb:getPos()
    self:step()
    self:check(ship.entity:get(Components.NavAgent) ~= nil, name .. "a new agent takes over")
    self:flyUntil(function() return false end, UNDER_WAY_S)
    self:check(Nav.status(order) == Status.Active and ship.rb:getPos().z > from.z, name .. "the ship flies on")
    self:finish({ order }, { ship })
end

---A follower holding its slot, whose body left the physics world and came back, holds it again: the
---new agent is given the Follow behaviour.
function FormationTest:caseFollowerBodyBack()
    local name = "a follower's body taken out and put back: "
    local leader = self:ship({ 0, 0 })
    local r = leader.radius
    local follower = FlightScene.spawnShip(self.world, Position(0, 0, FOLLOWER_SLOT_RADII * r))
    self.world:update(STEP)
    local behind = -FOLLOWER_SLOT_RADII * r / ScaleConfig:toGameUnits(1)
    local order = Nav.order(follower.entity,
        Nav.Orders.Follow { target = leader.entity, offset = Vec3d(0, 0, behind) })
    self:flyUntil(function() return false end, UNDER_WAY_S)
    local flight = order:get(Components.OrderFlight)
    self:check(flight.tracking, name .. "it holds its slot")

    self.world:removeRigidBody(follower.rb)
    self.world:addRigidBody(follower.rb)
    self:step()
    self:step()
    local slot = Position(0, 0, FOLLOWER_SLOT_RADII * r)
    follower.rb:setPos(Position(DISPLACED_RADII * r, 0, FOLLOWER_SLOT_RADII * r))
    local back = self:flyUntil(function() return follower.rb:getPos():distance(slot) < r end, MAX_FLIGHT_S)
    self:check(back, name .. "it flies back to its slot",
        string.format("%.4f off", follower.rb:getPos():distance(slot)))
    self:finish({ order }, { leader, follower })
end

---A follower whose leader's body leaves the physics world stops tracking it, and tracks it again
---when the body is back, also when it left and came back between two steps.
function FormationTest:caseLeaderBodyGone()
    local name = "a leader's body taken out: "
    local leader = self:ship({ 0, 0 })
    local r = leader.radius
    local follower = FlightScene.spawnShip(self.world, Position(0, 0, FOLLOWER_SLOT_RADII * r))
    self.world:update(STEP)
    local behind = -FOLLOWER_SLOT_RADII * r / ScaleConfig:toGameUnits(1)
    local order = Nav.order(follower.entity,
        Nav.Orders.Follow { target = leader.entity, offset = Vec3d(0, 0, behind) })
    self:flyUntil(function() return false end, UNDER_WAY_S)
    local flight = order:get(Components.OrderFlight)
    local function tracking() return flight.tracking end
    self:check(tracking(), name .. "it holds its slot")

    self.world:removeRigidBody(leader.rb)
    self:flyUntil(function() return false end, UNDER_WAY_S)
    self:check(not tracking(), name .. "it lets go")
    self.world:addRigidBody(leader.rb)
    self:check(self:flyUntil(tracking, MAX_FLIGHT_S), name .. "it tracks the leader again")

    self.world:removeRigidBody(leader.rb)
    self.world:addRigidBody(leader.rb)
    self:step()
    self:check(follower.entity:get(Components.NavAgent) == nil, name .. "swapped: the old agent is dropped")
    self:check(self:flyUntil(function()
        return follower.entity:get(Components.NavAgent) ~= nil and tracking()
    end, MAX_FLIGHT_S), name .. "swapped: it tracks the new body")
    self:finish({ order }, { leader, follower })
end

---A point that rides on a body is flown to as a fixed one while the body is out of the physics world.
function FormationTest:caseFrameBodyGone()
    local name = "a frame's body taken out: "
    local frame = self:station(STATION_DISTANCE)
    local ship = self:ship(STARTS[1])
    local order = Nav.order(ship.entity,
        Nav.Orders.MoveTo { target = Position(0, 0, STATION_DISTANCE), frame = frame.entity })
    self:flyUntil(function() return false end, UNDER_WAY_S)
    self.world:removeRigidBody(frame.rb)
    local from = ship.rb:getPos()
    self:flyUntil(function() return false end, UNDER_WAY_S)
    self:check(Nav.status(order) == Status.Active and ship.rb:getPos().z > from.z, name .. "the ship flies on")
    self.world:addRigidBody(frame.rb)
    self:finish({ order }, { frame, ship })
end

function FormationTest:onInit()
    self.passed, self.failed = 0, 0

    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)

    self:caseTogether()
    self:caseJoiner()
    self:caseJoinerFromTheSide()
    self:caseUnlikeSizes()
    self:caseGivenUp()
    self:caseBodyBack()
    self:caseFollowerBodyBack()
    self:caseLeaderBodyGone()
    self:caseFrameBodyGone()

    Log.Info("NavigationFormationTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return FormationTest

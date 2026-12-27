local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local ControlOwnerSystem  = require("Modules.Constructs.Systems.ControlOwnerSystem")
local Components          = require("Modules.Navigation.Components")
local DamageEvents        = require("Shared.Helpers.DamageEvents")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")

-- Design: doc/script/formations.md ("Under the travel drive")

-- Seconds a leader that flies by orders waits for its wing to be in place before its drive charges, and, with
-- its own charge full, for the others' to fill.
local PLACE_WAIT_S, CHARGE_WAIT_S = 15, 3
-- A ship the leader doesn't wait for comes along when its charge is full this many seconds after the leader's jump: it
-- hears a step later that the wing charges.
local LATE_S = 0.25
-- A ship is in place within this share of its slot's distance from the leader.
local IN_PLACE = 0.6
-- A ship hit in the last seconds is not waited for, and a leader hit then waits for nobody to be in place.
local UNDER_FIRE_S = 4
-- Ships that escort a wingman, and theirs, are of its wing, this many deep.
local DEEP = 3
-- A leader that hasn't asked for its drive for so long starts its waiting afresh (seconds).
local ASKED_S = 2

---Lets a leader and the ships that follow it use the travel drive as one: they charge together, leave
---together, fly at the speed of the slowest and stop together. A ship is of the wing while it keeps its slot
---by a Routine Follow, whether a formation gave it that order or anything else; one that pursues (a Follow of
---a higher priority) is not.
---Only ships that fly for the leader's owner hold it back (`EscortHire`): it waits for them, and flies as fast as
---the slowest of them. A stranger's ship comes along as long as it can.
---The leader's drive is the wing's: `TravelDriveSystem` flies the others at its velocity, each held on its slot
---(`TravelDriveComponent`'s wing), and lets go of them with it. Called by `NavOrderSystem` after it has
---written the ships' input.
---@class WingDrive
local WingDrive = {}

---@class WingRecord
---@field leader Entity
---@field members table<integer, Entity> The ships whose drives run with the leader's
---@field waited number Seconds waited for the wing to be in place
---@field asked number Seconds since the leader last asked for its drive
---@field full number Seconds the leader's charge has been full
---@field speed number The most speed the wing's drive gives (game units a second)
---@field doubleS number The least time that speed takes to double

---@class WingFollower
---@field ship Entity
---@field head OrderHead The order it follows by
---@field leader Entity The ship it keeps its slot by: the wing's leader, or one of its wing

---@type table<integer, WingRecord> Leader id -> its wing under the drive
local wings = {}
---@type table<integer, number> Ship id -> seconds until it no longer counts as under fire
local underFire = {}

DamageEvents:subscribe(function(victim, _, _, _, heat)
    local ship = not heat and DamageEvents:rootOf(victim)
    if ship then underFire[ship.id] = UNDER_FIRE_S end
end)

---@param ship Entity
---@return TravelDriveComponent|nil drive
---@return ControlInputComponent|nil input
local function driveOf(ship)
    return ship:get(ConstructComponents.TravelDrive), ship:get(ConstructComponents.ControlInput)
end

---The ship the Follow order at the head of `head`'s ship keeps a slot by, when that is one of a wing.
---@param head OrderHead
---@return Entity|nil leader
local function leaderOf(head)
    local follow = head.order:get(Components.FollowOrder)
    if not follow or not head.order:get(Components.OrderFlight).tracking
        or head.order:get(Components.NavOrder):getPriority() ~= Enums.NavOrderPriority.Routine then return nil end
    return Registry:alive(follow:getLeaderEntityId())
end

---@param ship Entity
---@return Position
local function placeOf(ship)
    return ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
end

---@param follower WingFollower
---@return boolean
local function inPlace(follower)
    local slot = follower.head.goal.targetPos
    return placeOf(follower.ship):distance(slot) <= IN_PLACE * slot:distance(placeOf(follower.leader))
end

---Whether a ship may hold the wing's leader back.
---@param record WingRecord
---@param ship Entity
---@return boolean
local function holds(record, ship)
    return require("Modules.Economy.Managers.EscortHire").fliesFor(ship, record.leader)
end

---What a ship's own drive can do.
---@param ship Entity
---@return number speed, number doubleS
local function driveSpeedOf(ship)
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    return FlightProfileHelper.driveOpenCap(profile) * profile.maxSpeed, profile.driveDoubleS
end

---Whether a ship can fly along: the ship it keeps its slot by does, and the wing is no faster than it, unless the
---wing flies at its pace.
---@param record WingRecord
---@param follower WingFollower
---@return boolean
local function comesAlong(record, follower)
    if follower.leader.id ~= record.leader.id and not record.members[follower.leader.id] then return false end
    if holds(record, follower.ship) then return true end
    local speed, doubleS = driveSpeedOf(follower.ship)
    return speed >= record.speed and doubleS <= record.doubleS
end

---Works out what the wing's drive gives: what its leader's can, held to the slowest ship that holds it back.
---@param record WingRecord
---@param drive TravelDriveComponent The leader's
local function pace(record, drive)
    local speed, doubleS = driveSpeedOf(record.leader)
    local held = false
    for _, ship in pairs(record.members) do
        if Registry:hasEntity(ship) and holds(record, ship) then
            local its, double = driveSpeedOf(ship)
            speed, doubleS, held = math.min(speed, its), math.max(doubleS, double), true
        end
    end
    record.speed, record.doubleS = speed, doubleS
    if held then drive:setPace(speed, doubleS) else drive:setPace(nil, nil) end
end

---Holds the drive a leader asks for while ships it can wait for are not in place yet.
---@param record WingRecord
---@param input ControlInputComponent
---@param followers WingFollower[]
---@param dt number
local function waitForPlaces(record, input, followers, dt)
    record.asked = 0
    local ready = record.waited >= PLACE_WAIT_S or underFire[record.leader.id] ~= nil
    for _, f in ipairs(followers) do
        if not ready and not underFire[f.ship.id] and holds(record, f.ship) and not inPlace(f) then
            record.waited = record.waited + dt
            input:setDriveRequest(Enums.TravelDriveRequest.None)
            return
        end
    end
    record.waited = 0
end

---Has a follower's drive run with the leader's.
---@param record WingRecord
---@param ship Entity
---@param own TravelDriveComponent
local function takeIn(record, ship, own)
    own:setWing({ lead = record.leader, x = 0, y = 0, z = 0 })
    record.members[ship.id] = ship
end

---Takes the followers into the wing's drive while it charges, and holds the leader's jump until those it waits for
---are full. A leader that flies by orders also holds it for those that have fallen out of place since: the drive would
---carry them straight to their slots, through each other when they have changed sides.
---@param record WingRecord
---@param drive TravelDriveComponent The leader's
---@param followers WingFollower[]
---@param dt number
local function charge(record, drive, followers, dt)
    local full = drive:getChargeProgress() >= 1
    record.full = full and record.full + dt or 0
    local wait, astray = false, false
    local ordered = ControlOwnerSystem:ownerOf(record.leader) == Enums.ControlOwner.Orders
        and not underFire[record.leader.id]
    -- Those that set the wing's pace come first: whether the others can keep up depends on it.
    for _, first in ipairs({ true, false }) do
        for _, f in ipairs(followers) do
            local ship = f.ship
            local own, input = driveOf(ship)
            if holds(record, ship) == first and own and input then
                if not full and not own:getWing() and own:getState() == "idle" and comesAlong(record, f) then
                    takeIn(record, ship, own)
                    input:setDriveRequest(Enums.TravelDriveRequest.Engage)
                end
                if first and record.members[ship.id] and not underFire[ship.id] then
                    wait = wait or own:getChargeProgress() < 1
                    astray = astray or ordered and not inPlace(f)
                end
            end
        end
        if first then pace(record, drive) end
    end
    drive:setHeld(wait and record.full < CHARGE_WAIT_S or astray and record.full < PLACE_WAIT_S)
end

---Takes followers whose own drives run beside their leader's into the wing's: ships that come back into the scene
---under way (`DormantShipSystem`), and one that has caught up.
---@param record WingRecord
---@param followers WingFollower[]
local function joinRunning(record, followers)
    for _, f in ipairs(followers) do
        local own, input = driveOf(f.ship)
        if own and input and own:isActive() and not own:getWing() and comesAlong(record, f) then
            takeIn(record, f.ship, own)
            -- (its order has just let go of a drive that was its own)
            input:setDriveRequest(Enums.TravelDriveRequest.None)
        end
    end
end

---Takes a ship out of its wing's drive. One still charging gives that up: the wing has left without it.
---@param record WingRecord
---@param id integer
local function release(record, id)
    local ship = record.members[id]
    record.members[id] = nil
    local drive, input
    if Registry:hasEntity(ship) then drive, input = driveOf(ship) end
    if not drive then return end
    drive:setWing(nil)
    if input and drive:getState() == "charging" and ControlOwnerSystem:ownerOf(ship) == Enums.ControlOwner.Orders then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
end

---Moves one wing on. Returns whether it goes on.
---@param record WingRecord
---@param followers WingFollower[]
---@param dt number
---@return boolean
local function tend(record, followers, dt)
    local drive, input = driveOf(record.leader)
    if not drive or not input then return false end
    local state = drive:getState()
    record.asked = record.asked + dt
    if state == "idle" and input:getDriveRequest() == Enums.TravelDriveRequest.Engage
        and ControlOwnerSystem:ownerOf(record.leader) == Enums.ControlOwner.Orders then
        waitForPlaces(record, input, followers, dt)
    end
    pace(record, drive)
    if state == "charging" then charge(record, drive, followers, dt) else drive:setHeld(false) end
    if state == "active" then joinRunning(record, followers) end

    local running = state == "charging" or state == "active"
    local following = {}
    for _, f in ipairs(followers) do following[f.ship.id] = f end
    for id, ship in pairs(record.members) do
        local follower = following[id]
        local own = follower and comesAlong(record, follower) and driveOf(ship)
        -- (One that has just been told to charge is idle until its drive hears of it.)
        local with = own and (own:getState() == state or own:getState() == "idle" and state == "charging"
            and ship:get(ConstructComponents.ControlInput):getDriveRequest() == Enums.TravelDriveRequest.Engage
            or own:getState() == "charging" and state == "active"
            and own:getChargeTime() + LATE_S >= Config.game.travelDrive.chargeRequired)
        if not running or not with then
            release(record, id)
        else
            local wing, slot, at = own:getWing(), follower.head.goal.targetPos, placeOf(ship)
            wing.x, wing.y, wing.z = slot.x - at.x, slot.y - at.y, slot.z - at.z
        end
    end
    if running then pace(record, drive) else drive:setPace(nil, nil) end
    return running or next(record.members) ~= nil or record.asked < ASKED_S
end

---Whether two ships fly under one wing's drive.
---@param a Entity
---@param b Entity
---@return boolean
function WingDrive.together(a, b)
    local driveA, driveB = driveOf(a), driveOf(b)
    local wingA, wingB = driveA and driveA:getWing(), driveB and driveB:getWing()
    return (wingA and wingA.lead.id or a.id) == (wingB and wingB.lead.id or b.id)
end

-- Ship id -> the ship it keeps its slot by, of this update (reused).
---@type table<integer, Entity>
local leaders = {}

---The leader of the wing a ship is of that keeps its slot by `leader`: an escort of a wingman is of its ward's wing.
---@param ship Entity
---@param leader Entity
---@return Entity
local function wingLeaderOf(ship, leader)
    local top = leader
    for _ = 1, DEEP do
        local above = leaders[top.id]
        if not above or above.id == ship.id then break end
        top = above
    end
    return top
end

---Whether a leader has a wing under the drive, or is about to: it asks for its drive, charges it, or flies on it
---beside a follower on its own.
---@param leader Entity
---@param ship Entity The follower
---@return boolean
local function underWay(leader, ship)
    if wings[leader.id] then return true end
    local drive, input = driveOf(leader)
    if not drive or not input then return false end
    local own = driveOf(ship)
    return drive:isActive() and own ~= nil and own:isActive() or drive:getState() == "charging"
        or input:getDriveRequest() == Enums.TravelDriveRequest.Engage
end

---@param heads OrderHead[] The orders the ships fly
---@param dt number Seconds
function WingDrive.update(heads, dt)
    for id, left in pairs(underFire) do underFire[id] = left > dt and left - dt or nil end
    for id in pairs(leaders) do leaders[id] = nil end
    for _, head in ipairs(heads) do leaders[head.ship.id] = head.goal and leaderOf(head) or nil end
    local followers = {}
    for _, head in ipairs(heads) do
        local ship, leader = head.ship, leaders[head.ship.id]
        local top = leader and wingLeaderOf(ship, leader)
        if top and underWay(top, ship) then
            wings[top.id] = wings[top.id] or { leader = top, members = {}, waited = 0, asked = 0, full = 0,
                speed = math.huge, doubleS = 0 }
            followers[top.id] = followers[top.id] or {}
            table.insert(followers[top.id], { ship = ship, head = head, leader = leader })
        end
    end
    for id, record in pairs(wings) do
        if not Registry:hasEntity(record.leader) or not tend(record, followers[id] or {}, dt) then
            for member in pairs(record.members) do release(record, member) end
            wings[id] = nil
        end
    end
end

return WingDrive

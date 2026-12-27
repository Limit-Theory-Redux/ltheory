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
-- A ship is in place within this share of its slot's distance from the leader.
local IN_PLACE = 0.6
-- A ship hit in the last seconds is not waited for, and a leader hit then waits for nobody to be in place.
local UNDER_FIRE_S = 4
-- A leader that hasn't asked for its drive for so long starts its waiting afresh (seconds).
local ASKED_S = 2

---Lets a leader and the ships that follow it use the travel drive as one: they charge together, leave
---together, fly at the speed of the slowest and stop together. A ship is of the wing while it keeps its slot
---by a Routine Follow, whether a formation gave it that order or anything else; one that pursues (a Follow of
---a higher priority) is not.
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

---@param record WingRecord
---@param ship Entity
---@param head OrderHead
---@return boolean
local function inPlace(record, ship, head)
    local reach = head.goal.targetPos:distance(placeOf(record.leader))
    return placeOf(ship):distance(head.goal.targetPos) <= IN_PLACE * reach
end

---Holds the drive a leader asks for while ships it can wait for are not in place yet.
---@param record WingRecord
---@param input ControlInputComponent
---@param heads OrderHead[] Its followers'
---@param dt number
local function waitForPlaces(record, input, heads, dt)
    record.asked = 0
    local ready = record.waited >= PLACE_WAIT_S or underFire[record.leader.id] ~= nil
    for _, head in ipairs(heads) do
        if not ready and not underFire[head.ship.id] and not inPlace(record, head.ship, head) then
            record.waited = record.waited + dt
            input:setDriveRequest(Enums.TravelDriveRequest.None)
            return
        end
    end
    record.waited = 0
end

---Takes the followers into the wing's drive while it charges, and holds the leader's jump until all are full.
---A leader that flies by orders also holds it for ships that have fallen out of place since: the drive would
---carry them straight to their slots, through each other when they have changed sides.
---@param record WingRecord
---@param drive TravelDriveComponent The leader's
---@param heads OrderHead[] Its followers'
---@param dt number
local function charge(record, drive, heads, dt)
    local full = drive:getChargeProgress() >= 1
    record.full = full and record.full + dt or 0
    local wait, astray = false, false
    local ordered = ControlOwnerSystem:ownerOf(record.leader) == Enums.ControlOwner.Orders
        and not underFire[record.leader.id]
    for _, head in ipairs(heads) do
        local ship = head.ship
        local own, input = driveOf(ship)
        if own and input and not own:getWing() and own:getState() == "idle" and not full then
            own:setWing({ lead = record.leader, x = 0, y = 0, z = 0 })
            input:setDriveRequest(Enums.TravelDriveRequest.Engage)
            record.members[ship.id] = ship
        end
        if record.members[ship.id] and not underFire[ship.id] and own then
            if own:getChargeProgress() < 1 then wait = true end
            if ordered and not inPlace(record, ship, head) then astray = true end
        end
    end
    drive:setHeld(wait and record.full < CHARGE_WAIT_S or astray and record.full < PLACE_WAIT_S)
end

---Takes followers whose own drives run beside their leader's into the wing's: ships that come back into the scene
---under way (`DormantShipSystem`), and one that has caught up.
---@param record WingRecord
---@param heads OrderHead[] Its followers'
local function joinRunning(record, heads)
    for _, head in ipairs(heads) do
        local own, input = driveOf(head.ship)
        if own and input and own:isActive() and not own:getWing() then
            own:setWing({ lead = record.leader, x = 0, y = 0, z = 0 })
            -- (its order has just let go of a drive that was its own)
            input:setDriveRequest(Enums.TravelDriveRequest.None)
            record.members[head.ship.id] = head.ship
        end
    end
end

---What the wing's slowest ship can do, for the leader's drive.
---@param record WingRecord
---@param drive TravelDriveComponent The leader's
local function pace(record, drive)
    local speed, doubleS = math.huge, 0
    for _, ship in pairs(record.members) do
        local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
        speed = math.min(speed, FlightProfileHelper.driveOpenCap(profile) * profile.maxSpeed)
        doubleS = math.max(doubleS, profile.driveDoubleS)
    end
    drive:setPace(speed, doubleS)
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
---@param heads OrderHead[] Its followers'
---@param dt number
---@return boolean
local function tend(record, heads, dt)
    local drive, input = driveOf(record.leader)
    if not drive or not input then return false end
    local state = drive:getState()
    record.asked = record.asked + dt
    if state == "idle" and input:getDriveRequest() == Enums.TravelDriveRequest.Engage
        and ControlOwnerSystem:ownerOf(record.leader) == Enums.ControlOwner.Orders then
        waitForPlaces(record, input, heads, dt)
    end
    if state == "charging" then charge(record, drive, heads, dt) else drive:setHeld(false) end
    if state == "active" then joinRunning(record, heads) end

    local running = state == "charging" or state == "active"
    local following = {}
    for _, head in ipairs(heads) do following[head.ship.id] = head end
    for id, ship in pairs(record.members) do
        local head = following[id]
        local own = head and driveOf(ship)
        -- (One that has just been told to charge is idle until its drive hears of it.)
        local with = own and (own:getState() == state or own:getState() == "idle" and state == "charging"
            and ship:get(ConstructComponents.ControlInput):getDriveRequest() == Enums.TravelDriveRequest.Engage
            or own:getState() == "charging" and state == "active" and own:getChargeProgress() >= 1)
        if not running or not with then
            release(record, id)
        else
            local wing, slot, at = own:getWing(), head.goal.targetPos, placeOf(ship)
            wing.x, wing.y, wing.z = slot.x - at.x, slot.y - at.y, slot.z - at.z
        end
    end
    if running and next(record.members) then pace(record, drive) else drive:setPace(nil, nil) end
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

---@param heads OrderHead[] The orders the ships fly
---@param dt number Seconds
function WingDrive.update(heads, dt)
    for id, left in pairs(underFire) do underFire[id] = left > dt and left - dt or nil end
    local followers = {}
    for _, head in ipairs(heads) do
        local leader = head.goal and leaderOf(head)
        if leader and (wings[leader.id] or driveOf(leader)) then
            local drive, input = driveOf(leader)
            local own = driveOf(head.ship)
            local both = drive and own and drive:isActive() and own:isActive()
            if wings[leader.id] or drive and input
                and (both or drive:getState() == "charging" or input:getDriveRequest() == Enums.TravelDriveRequest.Engage) then
                wings[leader.id] = wings[leader.id] or { leader = leader, members = {}, waited = 0, asked = 0, full = 0 }
                followers[leader.id] = followers[leader.id] or {}
                table.insert(followers[leader.id], head)
            end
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

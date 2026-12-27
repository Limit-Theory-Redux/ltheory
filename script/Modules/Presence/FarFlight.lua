local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PresenceComponents = require("Modules.Presence.Components")
local FlightCourse = require("Shared.Helpers.FlightCourse")
local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")

-- Design: doc/script/presence.md ("How a virtual ship flies")

---How a virtual ship moves between its decisions (`DormantShipSystem`), as data on its `DormantComponent`. One of:
---
--- - a **course** (`FlightCourse`): the way to a goal at the speeds a flown ship has on it, taking on the goal's own
---   motion as it nears it;
--- - a **line** at an even velocity;
--- - **with a leader**: on its place beside it;
--- - at rest.
---
---A ship that leaves the scene goes on as it moved there, with its drive as it is, and one that comes back has the
---speed and the drive it has on its way (`leave`, `comeBack`).
---@class FarFlight
local FarFlight = {}

-- Two ships in a fight may each keep with the other: a chain of leaders is followed this far.
local LEADERS = 4
-- A course is worked out again when the way left is more than this many times what it has left, with a share of the
-- whole leg and some seconds of normal flight on top: the goal has moved off.
local STRAYED, STRAYED_SHARE, STRAYED_S = 2, 0.05, 5

---@param entity Entity|nil
---@return RigidBody|nil
local function bodyOf(entity)
    local component = entity and entity:get(PhysicsComponents.RigidBody)
    return component and component:getRigidBody()
end

---@param ship Entity
---@return number
local function topSpeedOf(ship) return ConstructComponents.FlightProfile.ProfileOf(ship).maxSpeed end

---Ends however the ship moves: it rests where it is until a decision has it move again.
---@param dormant DormantComponent
function FarFlight.rest(dormant)
    dormant.t0, dormant.tEnd, dormant.legEnded = nil, nil, false
    dormant.course, dormant.leader, dormant.leftScene = nil, nil, false
    dormant.closing = nil
end

---Has the ship move along a line from `p` at a velocity, for `seconds` (for good, with none).
---@param dormant DormantComponent
---@param p Position
---@param clock number
---@param seconds number|nil
function FarFlight.line(dormant, p, vx, vy, vz, clock, seconds)
    FarFlight.rest(dormant)
    dormant.lx, dormant.ly, dormant.lz = p.x, p.y, p.z
    dormant.vx, dormant.vy, dormant.vz = vx, vy, vz
    dormant.t0, dormant.tEnd = clock, seconds and clock + seconds or nil
    local at = dormant.position
    at.x, at.y, at.z = p.x, p.y, p.z
end

---@param leader Entity
---@return Position|nil
local function placeOf(leader)
    if not Registry:hasEntity(leader) then return nil end
    local virtual, body = leader:get(PresenceComponents.Dormant), bodyOf(leader)
    return virtual and virtual.position or body and body:getPos()
end

---Has the ship keep the place it has beside its leader now, wherever that goes and however fast.
---@param dormant DormantComponent
---@param leader Entity
---@param clock number
function FarFlight.keepWith(dormant, leader, clock)
    local at, p = placeOf(leader), dormant.position
    FarFlight.rest(dormant)
    if not at then return end
    dormant.leader, dormant.t0 = leader, clock
    dormant.ox, dormant.oy, dormant.oz = p.x - at.x, p.y - at.y, p.z - at.z
end

---Has a ship that keeps its place beside its leader close up to `gap` from it, at a speed over the leader's.
---@param dormant DormantComponent
---@param speed number
---@param gap number
function FarFlight.closeUp(dormant, speed, gap)
    dormant.closing, dormant.gap = speed, gap
end

---Moves the ship to where it is now (`position`), once an update, and notes when its way has ended (`legEnded`).
---@param dormant DormantComponent One that moves (`t0`)
---@param clock number
function FarFlight.advance(dormant, clock)
    if dormant.movedAt == clock then return end
    local since = clock - (dormant.movedAt or dormant.t0)
    dormant.movedAt = clock
    local pos, leader = dormant.position, dormant.leader
    if leader then
        -- (Its leader first, whichever comes first in the update: under the drive a frame is millions of kilometres.)
        local virtual = Registry:hasEntity(leader) and leader:get(PresenceComponents.Dormant)
        if virtual and virtual.t0 then FarFlight.advance(virtual, clock) end
        local at = placeOf(leader)
        if not at then
            dormant.legEnded = true
            return
        end
        local ox, oy, oz = dormant.ox, dormant.oy, dormant.oz
        local off = dormant.closing and math.sqrt(ox * ox + oy * oy + oz * oz) or 0
        if dormant.closing and off > dormant.gap then
            local k = math.max(dormant.gap, off - dormant.closing * since) / off
            ox, oy, oz = ox * k, oy * k, oz * k
            dormant.ox, dormant.oy, dormant.oz = ox, oy, oz
        end
        pos.x, pos.y, pos.z = at.x + ox, at.y + oy, at.z + oz
        return
    end
    local s, tEnd = clock - dormant.t0, dormant.tEnd
    if tEnd and clock >= tEnd then
        s = tEnd - dormant.t0
        dormant.legEnded = true
    end
    local x, y, z = dormant.lx + dormant.vx * s, dormant.ly + dormant.vy * s, dormant.lz + dormant.vz * s
    local course = dormant.course
    if course then
        local along, _, stretch = FlightCourse.place(course, dormant.t0 + s - dormant.courseAt, dormant.stretch)
        dormant.stretch = stretch
        local left = course.length - dormant.along
        local share = left > 0 and (along - dormant.along) / left or 1
        x = x + (dormant.gx + dormant.gvx * s - x) * share
        y = y + (dormant.gy + dormant.gvy * s - y) * share
        z = z + (dormant.gz + dormant.gvz * s - z) * share
    end
    pos.x, pos.y, pos.z = x, y, z
end

---One axis of the way a ship moves that is drawn from its start to its course's end: at the start `l` moving at `v`,
---at the end `g` moving at `gv`, `s` seconds in, `share` of the way there and that share growing at `rate`.
local function drawnTo(l, v, g, gv, s, share, rate)
    return v + (gv - v) * share + (g + gv * s - l - v * s) * rate
end

---How the ship moves now.
---@param dormant DormantComponent
---@param clock number
---@param behind integer|nil How many ships were followed to it
---@return number vx
---@return number vy
---@return number vz
function FarFlight.velocityOf(dormant, clock, behind)
    local leader, course = dormant.leader, dormant.course
    if leader then
        behind = (behind or 0) + 1
        if behind > LEADERS or not Registry:hasEntity(leader) then return 0, 0, 0 end
        local virtual, body = leader:get(PresenceComponents.Dormant), bodyOf(leader)
        if virtual then return FarFlight.velocityOf(virtual, clock, behind) end
        if not body then return 0, 0, 0 end
        local v = body:getVelocity()
        return v.x, v.y, v.z
    end
    if not dormant.t0 then return 0, 0, 0 end
    local vx, vy, vz = dormant.vx, dormant.vy, dormant.vz
    if not course then return vx, vy, vz end
    local along, speed = FlightCourse.place(course, clock - dormant.courseAt)
    local left, s = course.length - dormant.along, clock - dormant.t0
    local share = left > 0 and (along - dormant.along) / left or 1
    local rate = left > 0 and speed / left or 0
    return drawnTo(dormant.lx, vx, dormant.gx, dormant.gvx, s, share, rate),
        drawnTo(dormant.ly, vy, dormant.gy, dormant.gvy, s, share, rate),
        drawnTo(dormant.lz, vz, dormant.gz, dormant.gvz, s, share, rate)
end

---How fast the ship flies by itself now: less what the body it is near carries it at.
---@param dormant DormantComponent
---@param clock number
---@return number
function FarFlight.speedOf(dormant, clock)
    if dormant.course then return (select(2, FlightCourse.place(dormant.course, clock - dormant.courseAt))) end
    local vx, vy, vz = FarFlight.velocityOf(dormant, clock)
    if dormant.leftScene then vx, vy, vz = vx - dormant.cx, vy - dormant.cy, vz - dormant.cz end
    return (math.sqrt(vx * vx + vy * vy + vz * vz))
end

---@param drive TravelDriveComponent
---@param mult number
local function run(drive, mult)
    drive:setState("active")
    drive:setCurrentMult(math.max(1, mult))
    drive:setSettleTime(0)
end

---@param drive TravelDriveComponent
local function stop(drive)
    drive:setState("idle")
    drive:setCurrentMult(1)
    drive:setChargeTime(0)
    drive:setActiveTime(0)
    drive:setSettleTime(0)
end

---What hits have knocked out of the charge of a drive since it was last set: what a course counts on comes in without
---them, and its jump out waits for nothing.
---@param dormant DormantComponent
---@param drive TravelDriveComponent
---@return number seconds
local function knockedOut(dormant, drive)
    if drive:getState() ~= "charging" or not dormant.charged then return drive:getLostCharge() end
    return drive:getLostCharge() + math.max(0, dormant.charged - drive:getChargeTime())
end

---Sets the ship's drive to what it does on its way now: a virtual ship's isn't run. Set at each of its decisions, it
---charges or runs as hits find it. One that left the scene a moment ago has the drive it left with.
---@param ship Entity
---@param dormant DormantComponent
---@param clock number
---@return TravelDriveComponent|nil drive Nil for a ship without one
function FarFlight.setDrive(ship, dormant, clock)
    local drive = ship:get(ConstructComponents.TravelDrive)
    if not drive then return nil end
    local since, lost = clock - dormant.drivenAt, knockedOut(dormant, drive)
    dormant.drivenAt, dormant.charged = clock, nil
    local required, state = Config.game.travelDrive.chargeRequired, drive:getState()
    -- (its reactor makes good what hits knocked out of it)
    drive:setLostCharge(math.max(0, lost - since))
    if dormant.leftScene then
        if state == "charging" then
            drive:setChargeTime(math.min(required, drive:getChargeTime() + since))
        elseif state ~= "active" then
            stop(drive)
        end
        return drive
    end
    local top, speed = topSpeedOf(ship), FarFlight.speedOf(dormant, clock)
    local course, held, charged = dormant.course, 0, 0
    if course then
        local t = clock - dormant.courseAt
        state, held = FlightCourse.driveOf(course, t)
        charged = math.max(0, math.min(required, required - (course.driveAt - t)))
        -- What the drive gives runs ahead of a speed that rises, and behind one that falls.
        speed = speed * (1 + FlightCourse.slopeAt(course, t) / Config.game.travelDrive.drag)
    else
        state = dormant.t0 and speed > TravelDriveMath.HANDOVER_MULT * top and "active" or "idle"
    end
    if state == "active" then
        run(drive, speed / top)
        drive:setActiveTime(held)
        -- (one that has only just jumped out has had less time for that)
        if course then drive:setLostCharge(math.min(required, math.max(0, lost - math.min(since, held)))) end
        return drive
    end
    stop(drive)
    drive:setLostCharge(0)
    if state == "charging" then
        lost = math.min(lost, charged)
        dormant.charged = charged - lost
        drive:setState("charging")
        drive:setChargeTime(dormant.charged)
        drive:setLostCharge(lost)
    end
    return drive
end

---A ship leaves the scene: it goes on as it moved there until its first decision.
---@param dormant DormantComponent
---@param body RigidBody
---@param well GravityWellComponent|nil
---@param clock number
function FarFlight.leave(dormant, body, well, clock)
    local v = body:getVelocity()
    FarFlight.line(dormant, dormant.position, v.x, v.y, v.z, clock)
    dormant.leftScene = true
    dormant.cx, dormant.cy, dormant.cz = 0, 0, 0
    if well then dormant.cx, dormant.cy, dormant.cz = well:getCarriedVelocity() end
end

---The estimate's course of a virtual ship's flight to `target`. It flies straight through the bodies in its way, so
---a leg can start or end inside one: the estimate is then taken from over it (`NavEstimate.outside`).
---@param ship Entity
---@param target Entity|Position
---@param startSpeed number|nil The ship's, when its drive runs
---@return FlightCourse|nil
local function estimatedCourse(ship, target, startSpeed)
    local NavEstimate = require("Shared.Helpers.NavEstimate")
    local request = require("Shared.Helpers.EstimateRequest").build(ship, { target })
    local start, goals, Goal = request.start, request.goals, NavEstimate.Goal
    local x, y, z = Goal.X + 1, Goal.Y + 1, Goal.Z + 1
    start[1], start[2], start[3] = NavEstimate.outside(request, start[1], start[2], start[3])
    goals[x], goals[y], goals[z] = NavEstimate.outside(request, goals[x], goals[y], goals[z])
    if startSpeed then
        -- (a drive that runs is used to the end, however near that is)
        request.ship.startSpeed, goals[Goal.DriveMinLength + 1] = startSpeed, 0
    end
    return NavEstimate.course(request, request.ship, start, goals)
end

local estimateFailed = false

---The course of a virtual ship's flight of `length` to `target`, or one at `minSpeed` when there is no estimate (a
---target that is gone, or an estimate that failed, which is logged once with its reason).
---@param ship Entity
---@param target Entity|Position
---@param length gameunit
---@param startSpeed number|nil
---@param minSpeed number
---@return FlightCourse
function FarFlight.courseTo(ship, target, length, startSpeed, minSpeed)
    local ok, course = pcall(estimatedCourse, ship, target, startSpeed)
    if not ok and not estimateFailed then
        estimateFailed = true
        Log.Warn("[DormantShips] a virtual leg's estimate failed (legs fly at minSpeed): %s", tostring(course))
    end
    if ok and course and course.seconds > 0 then return course end
    return FlightCourse.of({ length = length, distance = length, seconds = length / minSpeed, maxSpeed = minSpeed,
        driven = false })
end

---Whether the ship is on its way to where the course `key` leads, so that a new one goes on from its speed.
---@param dormant DormantComponent
---@param key string|integer
---@return boolean
function FarFlight.underWay(dormant, key)
    return dormant.leftScene == true or (dormant.course ~= nil and dormant.courseKey == key)
end

---Has the ship begin a course of `length` to `target`: from the speed it has toward it and with its drive as it is, or
---from rest when it was on its way elsewhere.
---@param ship Entity
---@param dormant DormantComponent
---@param key string|integer What the course is for
---@param target Entity|Position
---@param length gameunit
---@param heading Vec3f The direction of the goal
---@param slower number How many times as long it takes as in fair weather
---@param carrier Entity|nil The station the ship is near, whose motion it has
---@param clock number
---@param minSpeed number
function FarFlight.begin(ship, dormant, key, target, length, heading, slower, carrier, clock, minSpeed)
    if not FarFlight.underWay(dormant, key) then FarFlight.rest(dormant) end
    local drive, startSpeed = FarFlight.setDrive(ship, dormant, clock), nil
    if drive and drive:getState() == "active" then
        startSpeed = FarFlight.speedOf(dormant, clock)
        if dormant.leftScene then
            startSpeed = math.max(0, (dormant.vx - dormant.cx) * heading.x + (dormant.vy - dormant.cy) * heading.y
                + (dormant.vz - dormant.cz) * heading.z)
        end
    end
    if not dormant.leftScene and not dormant.course then
        local v = carrier and bodyOf(carrier):getVelocity()
        dormant.cx, dormant.cy, dormant.cz = v and v.x or 0, v and v.y or 0, v and v.z or 0
    elseif dormant.course then
        dormant.cx, dormant.cy, dormant.cz = dormant.vx, dormant.vy, dormant.vz
    end
    local course = FarFlight.courseTo(ship, target, length, startSpeed, minSpeed)
    if slower ~= 1 then FlightCourse.retime(course, course.seconds * slower) end
    FarFlight.rest(dormant)
    dormant.course, dormant.courseAt, dormant.courseKey, dormant.courseLength = course, clock, key, length
    dormant.stretch = 1
    -- The course waits for the charge that is still missing.
    if drive and drive:getState() == "charging" then
        drive:setLostCharge(0)
        dormant.charged = nil
    end
end

---Whether the ship needs a new course: it has none for `key`, its course is over, or its goal has moved off.
---@param dormant DormantComponent
---@param key string|integer
---@param left gameunit The way left to the goal
---@param topSpeed number
---@param clock number
---@return boolean
function FarFlight.needsCourse(dormant, key, left, topSpeed, clock)
    local course = dormant.course
    if not course or dormant.courseKey ~= key or dormant.legEnded then return true end
    local whole, along = dormant.courseLength, FlightCourse.place(course, clock - dormant.courseAt)
    local ahead = course.length > 0 and 1 - along / course.length or 0
    return left > STRAYED * whole * ahead + math.max(STRAYED_SHARE * whole, STRAYED_S * topSpeed)
end

---Points the ship's course at the place its goal is now, and is going.
---@param dormant DormantComponent
---@param gx number Where the course ends
---@param gy number
---@param gz number
---@param motion Vec3f|nil The goal's velocity
---@param clock number
function FarFlight.aim(dormant, gx, gy, gz, motion, clock)
    local course, p = dormant.course, dormant.position
    local along = FlightCourse.place(course, clock - dormant.courseAt)
    local share = course.length > 0 and along / course.length or 1
    local mx, my, mz = 0, 0, 0
    if motion then mx, my, mz = motion.x, motion.y, motion.z end
    dormant.lx, dormant.ly, dormant.lz = p.x, p.y, p.z
    dormant.gx, dormant.gy, dormant.gz = gx, gy, gz
    dormant.gvx, dormant.gvy, dormant.gvz = mx, my, mz
    -- The motion of what it set out from gives way to that of its goal.
    dormant.vx = dormant.cx + (mx - dormant.cx) * share
    dormant.vy = dormant.cy + (my - dormant.cy) * share
    dormant.vz = dormant.cz + (mz - dormant.cz) * share
    dormant.along = along
    dormant.t0, dormant.tEnd = clock, dormant.courseAt + course.seconds
    dormant.legEnded = false
end

---How fast the ship is on the whole of its course.
---@param dormant DormantComponent
---@return number
function FarFlight.meanSpeed(dormant)
    local course = dormant.course
    return course and course.seconds > 0 and dormant.courseLength / course.seconds or 0
end

---Whether the ship's drive runs on its course now.
---@param dormant DormantComponent
---@param clock number
---@return boolean
function FarFlight.drives(dormant, clock)
    return dormant.course ~= nil and FlightCourse.driveOf(dormant.course, clock - dormant.courseAt) == "active"
end

---A ship comes back into the scene: its place, its velocity and its drive are those of its way. One with no order
---has its drive idle, or it would fly off on it.
---@param ship Entity
---@param dormant DormantComponent
---@param clock number
---@param ordered boolean Whether it has an order
---@return Vec3f velocity
function FarFlight.comeBack(ship, dormant, clock, ordered)
    if dormant.t0 then FarFlight.advance(dormant, clock) end
    local drive = FarFlight.setDrive(ship, dormant, clock)
    if drive and not ordered then stop(drive) end
    local controls = ship:get(ConstructComponents.ControlInput)
    if controls and drive and drive:getState() == "active" then
        -- It keeps its speed until its order steers the drive.
        controls:setDriveSpeedCap(drive:getCurrentMult())
        controls:setDriveRequest(Enums.TravelDriveRequest.None)
    end
    return (Vec3f(FarFlight.velocityOf(dormant, clock)))
end

return FarFlight

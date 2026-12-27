local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local GateManager = require("Modules.Travel.Managers.GateManager")
local HullCut = require("Shared.Rendering.HullCut")
local EntityName = require("Shared.Helpers.EntityName")
local JumpEvents = require("Shared.Helpers.JumpEvents")

-- Design: doc/script/travel-and-weather.md

---Flies AI ships through the mouths of gates, where the player can see it: a ship on its way out glides into the
---wormhole nose first and sinks through its plane, one that arrives slides out of it. What is past the plane is not
---drawn (`HullCut`), so no ship sticks out behind the gate. The history and the ships' owners say who goes and who
---comes, when and where to; this moves the hull there for the seconds it takes, whatever its captain steers, and
---then lets go of it.
---
---`leave` takes a ship out and calls back once it is wholly through; `come` brings one that has just been put into
---the system out of the mouth, to the place it was put. Neither does anything for a gate too far from the eye to
---see, a ship too large for the mouth, or in a run without a camera: the ship is simply gone, or there. A wormhole a
---ship holds open by itself (`OwnWormhole`) is gone through as a gate is, under the travel drive: its gas gathers
---round the ship on its way in, and it leaps through. Ships that go through together take different lanes through the
---mouth and follow each other in each. Runs at PostSim, after the physics moved the hulls; a handful of ships at a
---time.
---@class GatePassageSystem
---@overload fun(self: GatePassageSystem): GatePassageSystem class internal
---@overload fun(): GatePassageSystem class external
local GatePassageSystem = Class("GatePassageSystem", function(self)
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---@class GatePassage
---@field ship Entity
---@field gate GatePassageDoor
---@field way string "leave", "come", or "wreck": destroyed on its way
---@field wreckedAt number|nil When it was
---@field isHidden boolean|nil Whether it still waits behind the plane, where nothing can meet it
---@field ids integer[] The entities its hull is drawn as (itself, its turrets and moving parts)
---@field half number Half its length (game units)
---@field frame GatePassageFrame
---@field x number Its lane: how far off the mouth's middle, along the gate's right axis (game units)
---@field y number and along its up axis
---@field speed number How fast it crosses the plane (game units a second)
---@field at number Seconds since it began (below 0 it still waits, out of sight behind the plane)
---@field glide number Seconds between the open space and the lane
---@field from { x: number, y: number, z: number } The place in open space, in the gate's frame
---@field fromV { x: number, y: number, z: number } Its velocity there
---@field turn Quat Its heading there
---@field cut HullCutPlane
---@field isCut boolean
---@field wanted fun(): boolean Whether it still is to leave
---@field through fun() Called each step once it is through, until it is gone

---What ships go through: a gate, or a wormhole a ship holds open.
---@alias GatePassageDoor Entity|OwnWormhole

---@class GatePassageFrame
---@field mouth Position
---@field radius number
---@field r Vec3f The gate's right axis
---@field u Vec3f Its up axis
---@field f Vec3f Its forward axis, into the system

-- The gate is watched when its mouth's radius is at least this share of its distance from the eye.
local SEEN = 1 / 60
-- A ship fits through the mouth when it is within this share of its radius, turned any way round its axis.
local FITS = 0.85
-- One wider than this (half its width, in mouth radii) takes the whole mouth. The others' lanes: the middle, and six
-- round it so far off.
local WIDE, LANE = 0.25, 0.52
-- How fast it crosses the plane: so many of its lengths a second, and at least so many mouth radii.
local LENGTHS, RADII = 0.55, 0.3
-- The least and the most seconds of the glide, and the times the straight way at the speed at its ends takes that it
-- is stretched to at most: past that it would overshoot.
local GLIDE_LEAST, GLIDE_MOST, GLIDE_STRETCH = 1.6, 9, 2.4
-- A ship turns in only from in front of the mouth: at least so far off (mouth radii, beyond its own half length), no
-- farther off the axis than this many mouth radii and this share of the way to the mouth, and no faster than so many
-- mouth radii a second.
local AHEAD, ASIDE, CONE, FASTEST = 0.5, 0.4, 0.6, 4
-- A ship that found no way in for so long goes as it would unseen.
local PATIENCE_S = 60
-- Through a wormhole of its own: at least so many of its radii a second, and no more seconds from bow to stern than
-- this.
local LEAP_RADII, LEAP_S = 0.9, 6
-- When on the glide the ship bursts out of the gas its drive gathered round it (the share of the glide), and how long
-- before the plane that gas begins to go (seconds).
local LEAPS_AT, LETS_GO_S = 0.62, 0.25
-- One that is through is taken on at once. When nobody takes it for so long (the history has no room for it now) it
-- comes back out, and for so long after goes as it would unseen: none is left behind the plane.
local TAKEN_S, REFUSED_S = 6, 120
-- The most seconds a wreck takes to drift clear.
local WRECK_S = 30
-- Seconds the wormhole takes to stand open for a ship that comes, and between two ships through one gate.
local OPENS_S, APART_S = 1.4, 0.4
-- The line of gas along the cut, in the ship's lengths.
local LINE = 0.012
-- How fast one that is destroyed on its way drifts back out (the share of its speed).
local WRECK_DRIFT = 0.35
-- How hard its engines burn on the way through.
local THRUST = 0.55

local velocity, still = Vec3f(0, 0, 0), Vec3f(0, 0, 0)

---@param door GatePassageDoor|nil
---@return boolean
local function isOwn(door)
    return door ~= nil and door.standsOpen ~= nil
end

function GatePassageSystem:clear()
    HullCut.clear()
    ---@type table<integer, GatePassage> By ship's entity id
    self.passages = {}
    ---@type table<integer, { last: number, lanes: number[] }> When each gate's lanes are free again, by gate entity id
    self.busy = {}
    ---@type table<integer, { since: number, asked: number }> Since when a ship looks for a way in, by its entity id
    self.waiting = {}
    ---@type table<integer, number> Until when each ship nobody took goes as it would unseen, by entity id
    self.refused = {}
    self.time = 0
end

---Whether a ship is on its way through a gate.
---@param ship Entity
---@return boolean
function GatePassageSystem:isPassing(ship)
    return self.passages[ship.id] ~= nil
end

---Shows what is past the plane of a ship on its way in as well, as far as it is seen through the mouth: the player's
---own, whose bow is in the tunnel while its stern is still out. The tunnel is drawn beyond it (`LaneScene.past`).
---@param ship Entity
function GatePassageSystem:showInside(ship)
    local passage = self.passages[ship.id]
    if not passage or passage.cut.inside then return end
    passage.cut.inside = passage.frame.radius
    local lane = isOwn(passage.gate) and passage.gate.lane
    if lane then lane.past = 4 * passage.half end
end

---How far a ship has gone through (0..1); 0 for one that is on no way through.
---@param ship Entity
---@return number
function GatePassageSystem:goneOf(ship)
    local passage = self.passages[ship.id]
    return passage and passage.cut.gone or 0
end

---Whether a ship is still on its way out.
---@param ship Entity
---@return boolean
function GatePassageSystem:isComing(ship)
    local passage = self.passages[ship.id]
    return passage ~= nil and passage.way == "come"
end

---The place a ship that comes out of a gate is brought to; nil for any other.
---@param ship Entity
---@return Position|nil
function GatePassageSystem:comesTo(ship)
    local passage = self.passages[ship.id]
    if not passage or passage.way ~= "come" then return nil end
    local m, r, u, f, p = passage.frame.mouth, passage.frame.r, passage.frame.u, passage.frame.f, passage.from
    return Position(m.x + r.x * p.x + u.x * p.y + f.x * p.z, m.y + r.y * p.x + u.y * p.y + f.y * p.z,
        m.z + r.z * p.x + u.z * p.y + f.z * p.z)
end

---@param ship Entity
---@return RigidBody|nil
local function bodyOf(ship)
    local component = ship:get(Physics.RigidBody)
    return component and component:getRigidBody() or nil
end

---Whether the eye is near enough to the gate to see ships go through it.
---@param frame GatePassageFrame
---@return boolean
local function isSeen(frame)
    if not CameraManager:getActiveCameraEntity() then return false end
    local eye, m = CameraManager:getEye(), frame.mouth
    if not eye then return false end
    local d = (m.x - eye.x) ^ 2 + (m.y - eye.y) ^ 2 + (m.z - eye.z) ^ 2
    return frame.radius * frame.radius >= SEEN * SEEN * d
end

---Whether ships can go through it.
---@param door GatePassageDoor|nil
---@return boolean
local function isDoor(door)
    if isOwn(door) then return door:standsOpen() end
    return GateManager:isGate(door)
end

---Whether it is still there.
---@param door GatePassageDoor
---@return boolean
local function isThere(door)
    if isOwn(door) then return door:standsOpen() end
    return Registry:hasEntity(door)
end

---@param gate GatePassageDoor
---@return GatePassageFrame
local function frameOf(gate)
    if isOwn(gate) then return gate.frame end
    local mouth, radius, f, r = GateManager:frameOf(gate)
    local u = Vec3f(f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x)
    return { mouth = mouth, radius = radius, f = f, r = r, u = u }
end

---A place in the gate's frame: off its axis, and in front of the mouth.
---@param frame GatePassageFrame
---@param p Position
local function toFrame(frame, p)
    local m, r, u, f = frame.mouth, frame.r, frame.u, frame.f
    local dx, dy, dz = p.x - m.x, p.y - m.y, p.z - m.z
    return { x = dx * r.x + dy * r.y + dz * r.z, y = dx * u.x + dy * u.y + dz * u.z,
        z = dx * f.x + dy * f.y + dz * f.z }
end

---@param frame GatePassageFrame
---@param v Vec3f
local function turnToFrame(frame, v)
    local r, u, f = frame.r, frame.u, frame.f
    return { x = v.x * r.x + v.y * r.y + v.z * r.z, y = v.x * u.x + v.y * u.y + v.z * u.z,
        z = v.x * f.x + v.y * f.y + v.z * f.z }
end

---The entities a ship is drawn as: itself and the parts it carries.
---@param ship Entity
---@return integer[]
local function drawnAs(ship)
    local ids = {}
    local function take(entity)
        if entity:get(Rendering.Render) then ids[#ids + 1] = entity.id end
        local children = entity:get(CoreComponents.Children)
        if children then
            for child in children:iterChildren() do
                if Registry:hasEntity(child) then take(child) end
            end
        end
    end
    take(ship)
    return ids
end

---Half a ship's length and width (game units), or nil for one that isn't drawn.
---@param ship Entity
---@param body RigidBody
---@return number|nil half
---@return number width To its corners
---@return number side To its sides
local function sizeOf(ship, body)
    local render = ship:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    if not meshes or not meshes[1] then return nil, 0, 0 end
    local box, scale = meshes[1].mesh:getBound(), body:getScale()
    local across = math.max(-box.lowerx, box.upperx)
    local up = math.max(-box.lowery, box.uppery)
    return math.max(-box.lowerz, box.upperz) * scale, math.sqrt(across * across + up * up) * scale,
        across * scale
end

---Half a ship's length, and how far it reaches from its axis, to its corners and to its sides (game units); nil for
---one that isn't drawn.
---@param ship Entity
---@return number|nil half
---@return number width
---@return number side
function GatePassageSystem:sizeOf(ship)
    local body = Registry:hasEntity(ship) and bodyOf(ship)
    if not body then return nil, 0, 0 end
    return sizeOf(ship, body)
end

---The lane a ship takes through the gate, the one that is free first; a wide ship takes all of them.
---@param gate Entity
---@param isWide boolean
---@return integer lane 1 the middle
---@return number free When it is free
function GatePassageSystem:laneOf(gate, isWide)
    local busy = self.busy[gate.id]
    if not busy then
        busy = { last = -math.huge, lanes = {} }
        for i = 1, 7 do busy.lanes[i] = -math.huge end
        self.busy[gate.id] = busy
    end
    local best, free = 1, busy.lanes[1]
    for i, at in ipairs(busy.lanes) do
        if isWide then free = math.max(free, at) elseif at < free then best, free = i, at end
    end
    return best, math.max(free, busy.last + APART_S)
end

---What a passage of `ship` through `gate` starts with; nil when there is nothing to see of it, or no room for it.
---@param ship Entity
---@param gate GatePassageDoor|nil
---@return GatePassage|nil passage
---@return RigidBody|nil body
---@return boolean isWide
function GatePassageSystem:begin(ship, gate)
    if not isDoor(gate) or not Registry:hasEntity(ship) then return nil, nil, false end
    -- One asleep is far off, and out of the physics world.
    if require("Modules.Presence").DormantShips:isDormant(ship) then return nil, nil, false end
    ---@cast gate GatePassageDoor
    local frame = frameOf(gate)
    if not isSeen(frame) then return nil, nil, false end
    local body = bodyOf(ship)
    local half, width = nil, 0
    if body then half, width = sizeOf(ship, body) end
    if not half or width > FITS * frame.radius then return nil, nil, false end
    local speed = math.max(LENGTHS * 2 * half, RADII * frame.radius)
    if isOwn(gate) then speed = math.max(2.2 * half / LEAP_S, LEAP_RADII * frame.radius) end
    local cut = { at = frame.mouth, normal = frame.f, width = LINE * 2 * half, gone = 0 }
    return { ship = ship, gate = gate, frame = frame, half = half, speed = speed, ids = drawnAs(ship), isCut = false,
        cut = cut }, body, width > WIDE * frame.radius
end

---Takes a lane for the passage: the seconds it crosses the plane in, from `at`.
---@param passage GatePassage
---@param lane integer
---@param isWide boolean
---@param at number
function GatePassageSystem:take(passage, lane, isWide, at)
    local a = (lane - 2) / 6 * math.pi * 2
    local off = lane > 1 and LANE * passage.frame.radius or 0
    passage.x, passage.y = math.cos(a) * off, math.sin(a) * off
    local busy, free = self.busy[passage.gate.id], at + 2.2 * passage.half / passage.speed
    busy.last = at
    for i = 1, #busy.lanes do
        if isWide or i == lane then busy.lanes[i] = free end
    end
    self.passages[passage.ship.id] = passage
end

---The seconds of the glide between a place in open space and the mouth.
---@param from { x: number, y: number, z: number }
---@param v { x: number, y: number, z: number }
---@param x number
---@param y number
---@param z number
---@param speed number
---@return number
local function glideFor(from, v, x, y, z, speed)
    local way = math.sqrt((from.x - x) ^ 2 + (from.y - y) ^ 2 + (from.z - z) ^ 2)
    local own = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    local seconds = Math.Clamp(2 * way / (own + speed), GLIDE_LEAST, GLIDE_MOST)
    return math.max(math.min(seconds, GLIDE_STRETCH * way / math.max(own, speed)), 0.05)
end

---The travel drive of a ship that goes through a wormhole of its own: it charges on the way in, so that the ship bursts
---out of its gas and into the opening, and lets go as the bow meets the plane.
---@param passage GatePassage
function GatePassageSystem:drive(passage)
    if passage.way ~= "leave" or not isOwn(passage.gate) then return end
    local ship, at = passage.ship, passage.at
    local drive = ship:get(Constructs.TravelDrive)
    if not drive then return end
    local TravelSheathSystem = require("Modules.Constructs.Systems.TravelSheathSystem")
    if not passage.leaps then
        if drive:getState() ~= "idle" then return end
        passage.leaps = "charges"
        drive:setState("charging")
        drive:setChargeTime(math.max(0, Config.game.travelDrive.chargeRequired - LEAPS_AT * passage.glide))
        local body = bodyOf(ship)
        JumpEvents:report(JumpEvents.Spool, ship, body:getPos(), body:getRot():getForward())
    elseif passage.leaps == "charges" and at > passage.glide - LETS_GO_S then
        passage.leaps = "through"
        drive:setState("idle")
        local gas = TravelSheathSystem.sheaths[ship.id]
        if gas and not gas.charging then gas.out = 0 else TravelSheathSystem:forget(ship.id) end
    end
    -- This flies it, not its drive.
    drive:setCurrentMult(1)
end

---Flies a ship out through `gate`: from where it is into the wormhole and through it. `through` is called each step
---once it is wholly past the plane, until the ship is gone. Once `wanted` says no it stops, or comes back out when it
---had begun to sink in.
---@param ship Entity
---@param gate GatePassageDoor|nil
---@param wanted fun(): boolean
---@param through fun()
---@return boolean flies True while it is on its way
---@return boolean waits True when it is not lined up with the mouth yet, or the mouth is busy: ask again
function GatePassageSystem:leave(ship, gate, wanted, through)
    if self.passages[ship.id] then return true, false end
    local passage, body, isWide = self:begin(ship, gate)
    if not passage or not body then return false, false end
    ---@cast gate GatePassageDoor
    local frame = passage.frame
    local from, v = toFrame(frame, body:getPos()), turnToFrame(frame, body:getVelocity())
    local radius, half = frame.radius, passage.half
    local refused = self.refused[ship.id]
    if refused and self.time < refused then return false, false end
    self.refused[ship.id] = nil
    local waits = self.waiting[ship.id]
    if not waits or self.time - waits.asked > PATIENCE_S / 2 then
        waits = { since = self.time, asked = self.time }
        self.waiting[ship.id] = waits
    end
    waits.asked = self.time
    if self.time - waits.since > PATIENCE_S then
        self.waiting[ship.id] = nil
        Log.Warn("[GatePassage] %s found no way in for %d s and goes on unseen (%.1f radii off, %.1f aside)",
            EntityName.within(ship, tostring(ship)), PATIENCE_S, from.z / radius,
            math.sqrt(from.x * from.x + from.y * from.y) / radius)
        return false, false
    end
    local aside, own = math.sqrt(from.x * from.x + from.y * from.y), math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    if from.z < half + AHEAD * radius or aside > ASIDE * radius + CONE * (from.z - half) or own > FASTEST * radius then
        return false, true
    end
    local lane, free = self:laneOf(gate, isWide)
    passage.way, passage.at, passage.from, passage.fromV = "leave", 0, from, v
    passage.turn, passage.wanted, passage.through = body:getRot(), wanted, through
    passage.glide = glideFor(from, v, 0, 0, 1.1 * half, passage.speed)
    if self.time + passage.glide < free then return false, true end
    self.waiting[ship.id] = nil
    self:take(passage, lane, isWide, self.time + passage.glide)
    return true, false
end

---Brings a ship that was just put into the system out of `gate`, to the place it was put (or `to`), where it is let go
---at `v`.
---@param ship Entity
---@param gate GatePassageDoor|nil
---@param to Position|nil
---@param v Vec3f|nil
---@return boolean comes False when it stays where it is
function GatePassageSystem:come(ship, gate, to, v)
    local passage, body, isWide = self:begin(ship, gate)
    if not passage or not body then return false end
    ---@cast gate GatePassageDoor
    self:sendOut(passage, isWide, toFrame(passage.frame, to or body:getPos()),
        v and turnToFrame(passage.frame, v) or { x = 0, y = 0, z = 0 }, OPENS_S)
    -- It fades in nowhere: it comes out of the wormhole.
    for _, id in ipairs(passage.ids) do
        local entity = Registry:alive(id)
        local render = entity and entity:get(Rendering.Render)
        if render then render:appearAtOnce() end
    end
    self:place(passage, body)
    return true
end

---Starts a passage out of the mouth, once a lane is free and at least `after` seconds on.
---@param passage GatePassage
---@param isWide boolean
---@param to { x: number, y: number, z: number } In the gate's frame
---@param v { x: number, y: number, z: number }
---@param after number
function GatePassageSystem:sendOut(passage, isWide, to, v, after)
    local lane, free = self:laneOf(passage.gate, isWide)
    local at = math.max(self.time + after, free)
    -- Never let go of before its stern is out.
    to.z = math.max(to.z, 1.3 * passage.half)
    passage.way, passage.at, passage.from, passage.fromV = "come", self.time - at, to, v
    self:take(passage, lane, isWide, at)
    passage.glide = glideFor(to, v, passage.x, passage.y, 1.1 * passage.half, passage.speed)
    passage.turn = Quat.FromLookUp(passage.frame.f, passage.frame.u)
end

---Where on its glide between open space (`t` 0) and the lane (1) a passage is, in the gate's frame, and how fast.
---A cubic through both, with the velocities it has at either end.
---@param passage GatePassage
---@param t number
---@param sign number 1 toward the mouth, -1 away from it
local function glideAt(passage, t, sign)
    local a, va, T = passage.from, passage.fromV, passage.glide
    local z1, v1 = 1.1 * passage.half, -passage.speed * sign
    local t2, t3 = t * t, t * t * t
    local h0, h1, g0, g1 = 2 * t3 - 3 * t2 + 1, 3 * t2 - 2 * t3, (t3 - 2 * t2 + t) * T * sign, (t3 - t2) * T * sign
    local d0, d1, e0, e1 = 6 * (t2 - t) / T * sign, 6 * (t - t2) / T * sign, 3 * t2 - 4 * t + 1, 3 * t2 - 2 * t
    return a.x * h0 + passage.x * h1 + va.x * g0, a.y * h0 + passage.y * h1 + va.y * g0,
        a.z * h0 + z1 * h1 + va.z * g0 + v1 * g1,
        a.x * d0 + passage.x * d1 + va.x * e0, a.y * d0 + passage.y * d1 + va.y * e0,
        a.z * d0 + z1 * d1 + va.z * e0 + v1 * e1
end

---Puts the ship where its passage has it now.
---@param passage GatePassage
---@param body RigidBody
---@return boolean done Whether it is over
function GatePassageSystem:place(passage, body)
    local frame, half, speed, at = passage.frame, passage.half, passage.speed, passage.at
    self:hide(passage, body, at < 0)
    local reach = 1.1 * half
    local cross = 2 * reach / speed
    local leaves = passage.way == "leave"
    local x, y, z, vx, vy, vz = passage.x, passage.y, 0, 0, 0, leaves and -speed or speed
    local turned, done = 1, false
    if leaves and at < passage.glide then
        local t = at / passage.glide
        x, y, z, vx, vy, vz = glideAt(passage, t, 1)
        turned = Math.SmoothStep3(math.min(1, t * 1.25))
    elseif leaves then
        z = math.max(reach - speed * (at - passage.glide), -reach)
        done = z <= -reach
    elseif at < cross then
        z = -reach + speed * math.max(at, 0)
    else
        local t = math.min(1, (at - cross) / passage.glide)
        x, y, z, vx, vy, vz = glideAt(passage, 1 - t, -1)
        done = t >= 1
    end
    if done and leaves or at < 0 then vx, vy, vz = 0, 0, 0 end
    local m, r, u, f = frame.mouth, frame.r, frame.u, frame.f
    body:setPos(Position(m.x + r.x * x + u.x * y + f.x * z, m.y + r.y * x + u.y * y + f.y * z,
        m.z + r.z * x + u.z * y + f.z * z))
    if leaves then
        local inward = Quat.FromLookUp(Vec3f(-f.x, -f.y, -f.z), u)
        body:setRot(turned < 1 and passage.turn:slerp(inward, turned) or inward)
    else
        body:setRot(passage.turn)
    end
    velocity.x = r.x * vx + u.x * vy + f.x * vz
    velocity.y = r.y * vx + u.y * vy + f.y * vz
    velocity.z = r.z * vx + u.z * vy + f.z * vz
    body:setVelocity(velocity, still)
    passage.cut.gone = Math.Clamp01(0.5 - 0.5 * z / reach)
    self:cut(passage, z < reach)
    return done
end

---Lets nothing meet a ship while it waits behind the plane: it isn't there yet.
---@param passage GatePassage
---@param body RigidBody
---@param isHidden boolean
function GatePassageSystem:hide(passage, body, isHidden)
    if (passage.isHidden or false) == isHidden then return end
    passage.isHidden = isHidden
    body:setCollidable(not isHidden)
end

---A ship that was destroyed on its way: nothing steers it any more and it goes nowhere. It drifts back out of the
---mouth, where its wreck stays, cut as long as part of it is past the plane.
---@param passage GatePassage
---@param body RigidBody
function GatePassageSystem:wreck(passage, body)
    local frame, reach = passage.frame, 1.1 * passage.half
    if passage.way ~= "wreck" then
        passage.way, passage.wreckedAt = "wreck", self.time
        self:hide(passage, body, false)
        local f, v = frame.f, WRECK_DRIFT * passage.speed
        velocity.x, velocity.y, velocity.z = f.x * v, f.y * v, f.z * v
        body:setVelocity(velocity, still)
    end
    local z = toFrame(frame, body:getPos()).z
    self:cut(passage, z < reach)
    if z >= reach or self.time - passage.wreckedAt > WRECK_S then self:finish(passage) end
end

---Takes the drones a ship has out aboard as it sinks in: beside it they would fly past the mouth, and be left behind.
---@param ship Entity
local function takeDronesIn(ship)
    local Drones = require("Modules.Drones")
    local bay = ship:get(Drones.Components.DroneBay)
    if bay and #bay.out > 0 then Drones.DroneSystem:recallAll(bay) end
end

---Cuts the ship's hull at the mouth's plane, or draws it whole again.
---@param passage GatePassage
---@param isCut boolean
function GatePassageSystem:cut(passage, isCut)
    if passage.isCut == isCut then return end
    passage.isCut = isCut
    if isCut and passage.way == "leave" then takeDronesIn(passage.ship) end
    if isCut then HullCut.set(passage.ids, passage.cut) else HullCut.lift(passage.ids) end
end

---Lets go of a ship.
---@param passage GatePassage
function GatePassageSystem:finish(passage)
    self:cut(passage, false)
    local body = passage.isHidden and Registry:hasEntity(passage.ship) and bodyOf(passage.ship)
    if body then self:hide(passage, body, false) end
    self.passages[passage.ship.id] = nil
    if passage.leaps and Registry:hasEntity(passage.ship) then
        local drive = passage.ship:get(Constructs.TravelDrive)
        if drive and passage.leaps == "charges" then
            drive:setState("idle")
            JumpEvents:report(JumpEvents.Abort, passage.ship, passage.frame.mouth, passage.frame.f)
        end
    end
end

---Brings a ship that is past the plane back out again, to a place in front of the mouth.
---@param passage GatePassage
function GatePassageSystem:sendBack(passage)
    self:sendOut(passage, false, { x = passage.x, y = passage.y, z = 2 * passage.frame.radius + passage.half },
        { x = 0, y = 0, z = 0 }, 0)
end

---Moves a passage on by `dt` seconds.
---@param passage GatePassage
---@param dt number
function GatePassageSystem:step(passage, dt)
    local ship = passage.ship
    local body = Registry:hasEntity(ship) and isThere(passage.gate) and bodyOf(ship)
    if not body then return self:finish(passage) end
    local health = ship:get(CoreComponents.Health)
    if health and health:isDestroyed() then return self:wreck(passage, body) end
    passage.at = passage.at + dt
    -- When it is wholly past the plane.
    local through = passage.glide + 2.2 * passage.half / passage.speed
    if passage.way == "leave" and passage.at > through + TAKEN_S then
        self.refused[ship.id] = self.time + REFUSED_S
        return self:sendBack(passage)
    end
    if passage.way == "leave" and not passage.wanted() then
        if not passage.isCut then return self:finish(passage) end
        -- It has begun to sink in: through, and back out.
        if passage.at >= through then return self:sendBack(passage) end
    end
    local input = ship:get(Constructs.ControlInput)
    if input then input:setThrustForward(passage.at < 0 and 0 or THRUST) end
    self:drive(passage)
    if not self:place(passage, body) then return end
    if passage.way == "come" then return self:finish(passage) end
    passage.through()
end

---@param e EventData
function GatePassageSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.time = self.time + dt
    for _, passage in pairs(self.passages) do self:step(passage, dt) end
end

---Whether a ship is half through `door`, or about to be: too late to turn away.
---@param door GatePassageDoor
---@return boolean
function GatePassageSystem:isInUse(door)
    for _, passage in pairs(self.passages) do
        if passage.gate == door and (passage.isCut or passage.at > 0.5 * passage.glide) then return true end
    end
    return false
end

---Whether a ship is on its way through `door`, or waits behind it to come out.
---@param door GatePassageDoor
---@return boolean
function GatePassageSystem:isAwaited(door)
    for _, passage in pairs(self.passages) do
        if passage.gate == door then return true end
    end
    return false
end

---The gate nearest to the eye that ships go through now, or nil.
---@return Entity|nil
function GatePassageSystem:gateInUse()
    if not next(self.passages) then return nil end
    local eye, best, nearest = CameraManager:getEye(), nil, math.huge
    for _, passage in pairs(self.passages) do
        local m = passage.frame.mouth
        local d = (m.x - eye.x) ^ 2 + (m.y - eye.y) ^ 2 + (m.z - eye.z) ^ 2
        if d < nearest and not isOwn(passage.gate) and Registry:hasEntity(passage.gate) then
            best, nearest = passage.gate, d
        end
    end
    return best
end

return GatePassageSystem()

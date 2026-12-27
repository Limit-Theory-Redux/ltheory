local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local Presence = require("Modules.Presence.Components")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---The traces travel drives leave in space (`Config.game.travelDrive.traces`): along the way a ship
---flies under its drive, from where the drive engaged to where it dropped out, the space it cut
---through glows faintly for minutes, slowly dissolving. A trace is a path: a record (not an entity)
---in a ring of at most `max` (the oldest give way), straight stretches between the points where the
---ship's way bent (`bendDeg`), its newest end following the ship while it is under way. Every
---place on it is as old as the moment the ship was there, and gone `lifeS` later. Anything may ask
---where drives were used near a point (`near`): intel that a ship passed there, and its ends where
---it jumped and arrived. TravelSheathSystem draws the ones in view as gas.
---
---A virtual ship's jumps leave paths too, from where it set off to where it arrived.
---@class DriveTraceSystem
---@overload fun(self: DriveTraceSystem): DriveTraceSystem class internal
---@overload fun(): DriveTraceSystem class external
local DriveTraceSystem = Class("DriveTraceSystem", function(self)
    ---@type DriveTrace[] Oldest first
    self.traces = {}
    ---@type table<integer, DriveTrace> Ship id -> its path while it is under way
    self.open = {}
    -- Seconds simulated so far: what the points' `at` are read off.
    self.time = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    JumpEvents:subscribe(function(kind, ship, pos, _, virtual)
        if kind == JumpEvents.Depart or kind == JumpEvents.Resume then
            self:openPath(ship, pos, virtual)
        elseif kind == JumpEvents.Arrive then
            self:closePath(ship, pos)
        end
    end)
end)

---A place a ship passed under its drive.
---@class DriveTracePoint
---@field x number (world)
---@field y number
---@field z number
---@field at number When it was there (`DriveTraceSystem.time`)
---@field along number How far along the path it is from where the drive engaged
---@field dx number The way the ship came to it (unit; 0, 0, 0 at the path's start)
---@field dy number
---@field dz number
---@field ux number A direction across that way, carried along the path from its start without a twist
---@field uy number
---@field uz number

---@class DriveTrace
---@field shipId integer
---@field virtual boolean
---@field radius number The ship's radius
---@field points DriveTracePoint[] Where its drive engaged, then where its way bent, oldest first
---@field bx number Where it dropped out, or where it is while under way
---@field by number
---@field bz number
---@field headAt number When it was there (`DriveTraceSystem.time`)
---@field ship Entity|nil The ship its newest end follows while it is under way

---Starts the path `ship` leaves under way, at `pos`.
---@param ship Entity
---@param pos Position
---@param virtual boolean
function DriveTraceSystem:openPath(ship, pos, virtual)
    self:closePath(ship, nil)
    local traces = self.traces
    if #traces >= Config.game.travelDrive.traces.max then self:evict() end
    local rbc = Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    local path = {
        shipId = ship.id, virtual = virtual, radius = rbc and rbc:getRadius() or 0,
        points = { { x = pos.x, y = pos.y, z = pos.z, at = self.time, along = 0,
            dx = 0, dy = 0, dz = 0, ux = 0, uy = 0, uz = 0 } },
        bx = pos.x, by = pos.y, bz = pos.z, headAt = self.time, ship = ship,
    }
    traces[#traces + 1] = path
    self.open[ship.id] = path
end

---Makes room in the ring: the oldest virtual ship's path goes first (they are many and far, and
---nobody sees them), else the oldest.
function DriveTraceSystem:evict()
    local traces = self.traces
    for i = 1, #traces do
        if traces[i].virtual and not traces[i].ship then
            table.remove(traces, i)
            return
        end
    end
    local oldest = table.remove(traces, 1)
    if oldest.ship then self.open[oldest.shipId] = nil end
end

---Whether the open path `t` still follows a drive that is on: a flown ship's drive active, a virtual
---ship's leg still a jump. A ship may stop without telling (it goes virtual or wakes mid-jump), so
---this is checked, not only heard from `JumpEvents`.
---@param t DriveTrace
---@return boolean
function DriveTraceSystem:stillUnderWay(t)
    local ship = t.ship
    if not Registry:hasEntity(ship) then return false end
    local dormant = ship:get(Presence.Dormant)
    if t.virtual then return dormant ~= nil and dormant.jumped == true end
    local drive = ship:get(Constructs.TravelDrive)
    return not dormant and drive ~= nil and drive:getState() == "active"
end

---Ends `ship`'s path at `pos` (where it is, if nil).
---@param ship Entity
---@param pos Position|nil
function DriveTraceSystem:closePath(ship, pos)
    local path = self.open[ship.id]
    if not path then return end
    if pos then self:extend(path, pos.x, pos.y, pos.z) end
    path.ship = nil
    self.open[ship.id] = nil
end

---The way from point `p` to (x, y, z): its unit direction, the direction across it the point's is
---carried over to (turned with the path, not twisted round it), and its length.
---@param p DriveTracePoint
---@param x number
---@param y number
---@param z number
---@return number ax, number ay, number az, number ux, number uy, number uz, number length
function DriveTraceSystem.stretch(p, x, y, z)
    local ax, ay, az = x - p.x, y - p.y, z - p.z
    local l = math.sqrt(ax * ax + ay * ay + az * az)
    if l <= 0 then return 0, 0, 1, 1, 0, 0, 0 end
    ax, ay, az = ax / l, ay / l, az / l
    local ux, uy, uz = p.ux, p.uy, p.uz
    local c = p.dx * ax + p.dy * ay + p.dz * az
    if ux * ux + uy * uy + uz * uz > 0 and c > -0.99 then
        -- The turn that takes the old way to the new one, about the axis b square to both.
        local bx, by, bz = p.dy * az - p.dz * ay, p.dz * ax - p.dx * az, p.dx * ay - p.dy * ax
        local ox, oy, oz = by * uz - bz * uy, bz * ux - bx * uz, bx * uy - by * ux
        local k = 1 / (1 + c)
        ux, uy, uz = ux + ox + (by * oz - bz * oy) * k, uy + oy + (bz * ox - bx * oz) * k,
            uz + oz + (bx * oy - by * ox) * k
    else
        -- The path's start (or a turn right back): any direction not along it.
        if math.abs(ay) < 0.9 then ux, uy, uz = 0, 1, 0 else ux, uy, uz = 1, 0, 0 end
    end
    -- Exactly square to the way, however many turns it has been through.
    c = ux * ax + uy * ay + uz * az
    ux, uy, uz = ux - ax * c, uy - ay * c, uz - az * c
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    return ax, ay, az, ux / ul, uy / ul, uz / ul, l
end

---Moves `path`'s newest end on to (x, y, z), now. Where the ship's way has bent since the path's last
---point, the old end becomes a point of it.
---@param path DriveTrace
---@param x number
---@param y number
---@param z number
function DriveTraceSystem:extend(path, x, y, z)
    local cfg = Config.game.travelDrive.traces
    local points = path.points
    local last = points[#points]
    local mx, my, mz = x - path.bx, y - path.by, z - path.bz
    local step = math.sqrt(mx * mx + my * my + mz * mz)
    local ax, ay, az, ux, uy, uz, l = DriveTraceSystem.stretch(last, path.bx, path.by, path.bz)
    -- A stretch shorter than the ship has no direction to speak of yet.
    if step > 0 and l > 2 * path.radius
        and (mx * ax + my * ay + mz * az) / step < math.cos(math.rad(cfg.bendDeg)) then
        if #points >= cfg.maxPoints then table.remove(points, 1) end
        points[#points + 1] = { x = path.bx, y = path.by, z = path.bz, at = path.headAt, along = last.along + l,
            dx = ax, dy = ay, dz = az, ux = ux, uy = uy, uz = uz }
    end
    path.bx, path.by, path.bz, path.headAt = x, y, z, self.time
end

---@param e EventData
function DriveTraceSystem:onPreSim(e)
    self.time = self.time + e:deltaTime()
    local gone = self.time - Config.game.travelDrive.traces.lifeS
    local traces = self.traces
    local kept = 0
    for i = 1, #traces do
        local t = traces[i]
        local ship = t.ship
        if ship then
            -- An open path's newest end follows its ship, while its drive is on.
            local rbc = self:stillUnderWay(t) and ship:get(Physics.RigidBody)
            local body = rbc and rbc:getRigidBody()
            if body then
                local p = body:getPos()
                self:extend(t, p.x, p.y, p.z)
            else
                self:closePath(ship, nil)
            end
        end
        -- Its first stretch goes once the later end of it is gone too.
        local points = t.points
        if points[2] and points[2].at < gone then table.remove(points, 1) end
        -- Kept in order (oldest first), the gone ones dropped.
        if t.ship or t.headAt > gone then
            kept = kept + 1
            traces[kept] = t
        end
    end
    for i = #traces, kept + 1, -1 do traces[i] = nil end
end

---Where `trace`'s newest end is now: its ship's place while it is under way (it is only updated
---before the simulation steps, and a frame under the drive is a long way), else where it was left.
---@param trace DriveTrace
---@return number x, number y, number z
function DriveTraceSystem.head(trace)
    local ship = trace.ship
    local rbc = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if body then
        local p = body:getPos()
        return p.x, p.y, p.z
    end
    return trace.bx, trace.by, trace.bz
end

---The offset from `pos` (world) to the place nearest it on the stretch from (ax, ay, az) to
---(bx, by, bz), and how far along the stretch that is (0..1).
---@param pos { x: number, y: number, z: number }
---@return number dx, number dy, number dz, number k
function DriveTraceSystem.nearest(pos, ax, ay, az, bx, by, bz)
    local dx, dy, dz = ax - pos.x, ay - pos.y, az - pos.z
    local ex, ey, ez = bx - ax, by - ay, bz - az
    local l2 = ex * ex + ey * ey + ez * ez
    local k = l2 > 0 and math.max(0, math.min(1, -(dx * ex + dy * ey + dz * ez) / l2)) or 0
    return dx + ex * k, dy + ey * k, dz + ez * k, k
end

---The traces passing within `range` of `pos` (world), oldest first.
---@param pos Position
---@param range number
---@return DriveTrace[]
function DriveTraceSystem:near(pos, range)
    local found, r2 = {}, range * range
    for _, t in ipairs(self.traces) do
        local points = t.points
        local hx, hy, hz = DriveTraceSystem.head(t)
        for i = 1, #points do
            local p, q = points[i], points[i + 1]
            local dx, dy, dz = DriveTraceSystem.nearest(pos, p.x, p.y, p.z, q and q.x or hx, q and q.y or hy,
                q and q.z or hz)
            if dx * dx + dy * dy + dz * dz <= r2 then
                found[#found + 1] = t
                break
            end
        end
    end
    return found
end

---Forgets every trace (a new scene).
function DriveTraceSystem:clear()
    self.traces, self.open = {}, {}
end

return DriveTraceSystem()

local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local Presence = require("Modules.Presence.Components")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---The traces travel drives leave in space (`Config.game.travelDrive.traces`): along the line a ship
---flies under its drive, from where the drive engaged to where it dropped out, the space it cut
---through glows faintly for minutes, slowly dissolving. A trace is a path: a record (not an entity)
---in a ring of at most `max` (the oldest give way), its newest end following the ship while it is
---under way, aged at PreSim and gone `lifeS` after the ship dropped out. Anything may ask where
---drives were used near a point and how long ago (`near`): intel that a ship passed there, and its
---ends where it jumped and arrived. TravelSheathSystem draws the ones in view as gas.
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
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    JumpEvents:subscribe(function(kind, ship, pos, _, virtual)
        if kind == JumpEvents.Depart then
            self:openPath(ship, pos, virtual)
        elseif kind == JumpEvents.Arrive then
            self:closePath(ship, pos)
        end
    end)
end)

---@class DriveTrace
---@field shipId integer
---@field virtual boolean
---@field radius number The ship's radius
---@field x number Where its drive engaged (world)
---@field y number
---@field z number
---@field bx number Where it dropped out, or where it is while under way
---@field by number
---@field bz number
---@field ageA number Seconds since its first end was left
---@field age number Seconds since its newest end was (0 while under way)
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
        x = pos.x, y = pos.y, z = pos.z, bx = pos.x, by = pos.y, bz = pos.z, age = 0, ageA = 0,
        ship = ship,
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
    if pos then path.bx, path.by, path.bz = pos.x, pos.y, pos.z end
    path.ship = nil
    self.open[ship.id] = nil
end

---@param e EventData
function DriveTraceSystem:onPreSim(e)
    local dt = e:deltaTime()
    local lifeS = Config.game.travelDrive.traces.lifeS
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
                t.bx, t.by, t.bz = p.x, p.y, p.z
            else
                self:closePath(ship, nil)
            end
        else
            t.age = t.age + dt
        end
        t.ageA = t.ageA + dt
        -- Kept in order (oldest first), the gone ones dropped.
        if t.age < lifeS then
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

---The point of `trace` nearest `pos` (world), as a share of the way from its first end (0) to its
---newest (1), and the offset from `pos` to it.
---@param trace DriveTrace
---@param pos { x: number, y: number, z: number }
---@return number k, number dx, number dy, number dz
function DriveTraceSystem.nearest(trace, pos)
    local dx, dy, dz = trace.x - pos.x, trace.y - pos.y, trace.z - pos.z
    local bx, by, bz = DriveTraceSystem.head(trace)
    local ex, ey, ez = bx - trace.x, by - trace.y, bz - trace.z
    local l2 = ex * ex + ey * ey + ez * ez
    local k = l2 > 0 and math.max(0, math.min(1, -(dx * ex + dy * ey + dz * ez) / l2)) or 0
    return k, dx + ex * k, dy + ey * k, dz + ez * k
end

---The traces passing within `range` of `pos` (world), oldest first.
---@param pos Position
---@param range number
---@return DriveTrace[]
function DriveTraceSystem:near(pos, range)
    local found, r2 = {}, range * range
    for _, t in ipairs(self.traces) do
        local _, dx, dy, dz = DriveTraceSystem.nearest(t, pos)
        if dx * dx + dy * dy + dz * dz <= r2 then found[#found + 1] = t end
    end
    return found
end

---Forgets every trace (a new scene).
function DriveTraceSystem:clear()
    self.traces, self.open = {}, {}
end

return DriveTraceSystem()

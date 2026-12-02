local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---The traces travel drives leave in space (`Config.game.travelDrive.traces`): where a ship jumped
---out or dropped out the drive's gas hangs on, and along the line it flew between it leaves a faint
---thread of it (a `path`, its far end following the ship while it is under way), all slowly
---dissolving. They are records in a ring of at most `max` (the oldest give way, none is an entity),
---aged at PreSim and gone after `lifeS` (a path once its newest end is). Anything may ask where
---drives were used near a point and how long ago (`near`): intel that a ship jumped or passed
---there. TravelSheathSystem draws the ones in view as gas.
---
---A virtual ship's jumps leave traces too (it has no hull to draw them round, so they are only
---data).
---@class DriveTraceSystem
---@overload fun(self: DriveTraceSystem): DriveTraceSystem class internal
---@overload fun(): DriveTraceSystem class external
local DriveTraceSystem = Class("DriveTraceSystem", function(self)
    ---@type DriveTrace[] Oldest first
    self.traces = {}
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    JumpEvents:subscribe(function(kind, ship, pos, dir, virtual)
        if kind == JumpEvents.Depart then
            self:leave(kind, ship, pos, dir, virtual)
            self:openPath(ship, pos, virtual)
        elseif kind == JumpEvents.Arrive then
            self:closePath(ship, pos)
            self:leave(kind, ship, pos, dir, virtual)
        end
    end)
end)

---@class DriveTrace
---@field kind JumpEventKind|"path" "depart" or "arrive" (a point), or "path" (a line)
---@field shipId integer
---@field virtual boolean
---@field x number World position
---@field y number
---@field z number
---@field fx number The way the ship flew (unit)
---@field fy number
---@field fz number
---@field ux number|nil The ship's up then (a flown ship's)
---@field uy number|nil
---@field uz number|nil
---@field radius number The ship's radius
---@field scale number|nil Its mesh's scale (a flown ship's)
---@field mesh Mesh|nil Its hull mesh (a flown ship's): what the trace is drawn round
---@field age number Seconds since it was left (a path's: since its newest end was)
---@field bx number|nil A path's newest end (its first is `x`, `y`, `z`)
---@field by number|nil
---@field bz number|nil
---@field ageA number|nil Seconds since a path's first end was left
---@field ship Entity|nil The ship a path's newest end follows while it is under way

---Leaves a trace of `ship`'s drive at `pos`.
---@param kind JumpEventKind
---@param ship Entity
---@param pos Position
---@param dir Vec3f
---@param virtual boolean
function DriveTraceSystem:leave(kind, ship, pos, dir, virtual)
    local cfg = Config.game.travelDrive.traces
    local traces = self.traces
    if #traces >= cfg.max then table.remove(traces, 1) end
    local trace = {
        kind = kind, shipId = ship.id, virtual = virtual,
        x = pos.x, y = pos.y, z = pos.z, fx = dir.x, fy = dir.y, fz = dir.z,
        radius = 0, age = 0,
    }
    local rbc = Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    if rbc then
        trace.radius = rbc:getRadius()
        local body = rbc:getRigidBody()
        if body and not virtual then
            local p, rot = body:getPos(), body:getRot()
            local u = rot:getUp()
            local f = rot:getForward()
            -- Drawn round the hull's mesh: the body's own frame and its mesh.
            trace.x, trace.y, trace.z = p.x, p.y, p.z
            trace.fx, trace.fy, trace.fz = f.x, f.y, f.z
            trace.ux, trace.uy, trace.uz = u.x, u.y, u.z
            trace.scale = rbc:getScale()
            local render = ship:get(Rendering.Render)
            local meshes = render and render:getMeshes()
            trace.mesh = meshes and meshes[1] and meshes[1].mesh or nil
        end
    end
    traces[#traces + 1] = trace
end

---Starts the path `ship` leaves under way, at `pos`.
---@param ship Entity
---@param pos Position
---@param virtual boolean
function DriveTraceSystem:openPath(ship, pos, virtual)
    self:closePath(ship, nil)
    local cfg = Config.game.travelDrive.traces
    local traces = self.traces
    if #traces >= cfg.max then table.remove(traces, 1) end
    local rbc = Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    local path = {
        kind = "path", shipId = ship.id, virtual = virtual, radius = rbc and rbc:getRadius() or 0,
        x = pos.x, y = pos.y, z = pos.z, bx = pos.x, by = pos.y, bz = pos.z, age = 0, ageA = 0,
        ship = ship,
    }
    traces[#traces + 1] = path
    self.open = self.open or {}
    self.open[ship.id] = path
end

---Ends `ship`'s path at `pos` (where it is, if nil).
---@param ship Entity
---@param pos Position|nil
function DriveTraceSystem:closePath(ship, pos)
    local path = self.open and self.open[ship.id]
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
            -- An open path's newest end follows its flown ship.
            local rbc = Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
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
        if t.ageA then t.ageA = t.ageA + dt end
        -- Kept in order (oldest first), the gone ones dropped.
        if t.age < lifeS then
            kept = kept + 1
            traces[kept] = t
        end
    end
    for i = #traces, kept + 1, -1 do traces[i] = nil end
end

---How far along its life `trace` is (0 new .. 1 gone).
---@param trace DriveTrace
---@return number
function DriveTraceSystem:fade(trace)
    return math.min(1, trace.age / Config.game.travelDrive.traces.lifeS)
end

---The traces within `range` of `pos` (world), oldest first.
---@param pos Position
---@param range number
---@return DriveTrace[]
function DriveTraceSystem:near(pos, range)
    local found, r2 = {}, range * range
    for _, t in ipairs(self.traces) do
        local dx, dy, dz = t.x - pos.x, t.y - pos.y, t.z - pos.z
        if t.bx then
            -- A path: from its nearest point.
            local ex, ey, ez = t.bx - t.x, t.by - t.y, t.bz - t.z
            local l2 = ex * ex + ey * ey + ez * ez
            local k = l2 > 0 and math.max(0, math.min(1, -(dx * ex + dy * ey + dz * ez) / l2)) or 0
            dx, dy, dz = dx + ex * k, dy + ey * k, dz + ez * k
        end
        if dx * dx + dy * dy + dz * dz <= r2 then found[#found + 1] = t end
    end
    return found
end

---Forgets every trace (a new scene).
function DriveTraceSystem:clear()
    self.traces, self.open = {}, {}
end

return DriveTraceSystem()

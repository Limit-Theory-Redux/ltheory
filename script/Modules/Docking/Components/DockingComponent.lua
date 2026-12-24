local Component = require("Core.ECS.Component")

---A ship's docking at a station, from its request until it has left the port: which port, which
---phase (`Enums.DockingPhase`), and the glide in or out. `DockingSystem` adds, runs and removes it.
---@class DockingComponent: Component
---@field station integer Entity id of the station
---@field port integer|nil Index of the port in the station's `DockingPortsComponent` (nil while it waits
---for one at a station with traffic control)
---@field phase DockingPhase
---@field order Entity|nil The navigation order that flies the ship to the approach point
---@field progress number 0 to 1 through the glide in or out
---@field duration number Seconds the glide takes, `turnS` included
---@field turnS number|nil Seconds of it, at its end, the ship turns round in its port
---@field from table|nil Where the glide starts: `{ right, up, forward }` in game units along the station's axes
---@field fromRot Quat|nil The ship's orientation, relative to the station's, where the glide starts
---@field evictedFor integer|nil The ship it was sent out of its port for (`DockingSystem:evictFor`)
---@field radiusM number|nil The ship's radius, metres, when it asked (which ports take it)
---@field slot integer|nil Its holding slot at a station with traffic control, while it waits there
---@field arrived boolean|nil At its holding slot (traffic control): waiting for a berth and the lane
---@field waitSince number|nil Simulated time it asked to dock (traffic control: its turn)
---@field wantsOut boolean|nil Asked to leave, waiting for the lane (traffic control)
---@field wantsOutSince number|nil Simulated time it asked to leave
---@field cave table|nil A path port's glide: { pts, s, t, v, q, total, entering } (`DockingSystem:caveGlide`)
---@field elapsed number|nil Seconds into the path glide (below zero while a clamp lets go)
---@field cursor integer|nil The glide's sample last reached
---@field dockedAt number|nil Simulated time it came to rest in its port
---@field transferUntil number|nil Sim-clock time (`SimClock`) the station's drones move cargo till, at a
---large berth (`DockingSystem:startTransfer`)
---@field loading boolean|nil Whether that cargo goes into the ship (else out of it)
---@overload fun(self: DockingComponent, station: integer, port: integer): DockingComponent subclass internal
---@overload fun(station: integer, port: integer): DockingComponent subclass external
local DockingComponent = Subclass("DockingComponent", Component, function(self, station, port)
    self:setComponentName("Docking")

    self.station = station
    self.port = port
    self.phase = Enums.DockingPhase.Approaching
    self.order = nil
    self.progress = 0
    self.duration = 0
end)

---@return integer stationId
function DockingComponent:getStation()
    return self.station
end

---@return integer portIndex
function DockingComponent:getPort()
    return self.port
end

---@return DockingPhase
function DockingComponent:getPhase()
    return self.phase
end

---@param phase DockingPhase
function DockingComponent:setPhase(phase)
    self.phase = phase
    self.progress = 0
end

return DockingComponent

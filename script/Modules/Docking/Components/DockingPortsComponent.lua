local Component = require("Core.ECS.Component")

---@class DockingPort
---@field offsetRadii ApproachOffset Where a docked ship sits, in station radii along the station's axes
---@field approachRadii ApproachOffset Where a ship waits before it glides in, outside the port (a path
---port's: where its glide leaves the holding level, down its line in)
---@field occupant integer|nil The entity id of the ship that holds the port, from its reservation on
---@field pathRadii ApproachOffset[]|nil A path port's way in, in station radii: from its gate (the end of
---the straight line in from `approachRadii`) through a cave's mouth and tunnel to the berth's last turn.
---Its ship glides a smooth curve through them, faces back along the last leg docked, and leaves by them
---(`DockingSystem`)
---@field exitRadii ApproachOffset|nil A path port's exit: where a launch leaves its line, past the
---holding level
---@field maxShipRadiusM number|nil The largest ship (its radius, metres) the port takes; any when nil
---@field clamp table|nil A path port's clamp: its moving part (`StationPartComponent`) and the angle it
---stands open at
---@field guideIndex integer|nil Into the traffic's guide lights: the first along its path (a cave's)

---@class DockingTraffic
---@field lane integer|nil The ship gliding at the station: one glide at a time
---@field slots table<integer, integer> Holding slot -> the ship waiting there
---@field holdRadii ApproachOffset The holding ring's centre, in station radii
---@field acrossA ApproachOffset A unit direction across the ring's axis
---@field acrossB ApproachOffset The other, square to it
---@field ringRadii number The first ring's radius, in station radii (more rings outward)
---@field spacingRadii number How far apart its slots are, in station radii
---@field guides table[] The cave's guide lights: { at: ApproachOffset, along: number (station radii) }

---The docking ports of a station: places around its hull, each held by one ship at a time from
---when the ship asks to dock until it has left. `DockingSystem` assigns them.
---A station with `traffic` (an asteroid base) has traffic control: ships wait at holding slots outside
---it for a berth that takes them and for its lane, and glide in and out one at a time.
---@class DockingPortsComponent: Component
---@field ports DockingPort[]
---@field traffic DockingTraffic|nil
---@overload fun(self: DockingPortsComponent, count: integer|nil, portRadii: number|nil, approachRadii: number|nil): DockingPortsComponent subclass internal
---@overload fun(count: integer|nil, portRadii: number|nil, approachRadii: number|nil): DockingPortsComponent subclass external
local DockingPortsComponent = Subclass("DockingPortsComponent", Component, function(self, count, portRadii, approachRadii)
    self:setComponentName("DockingPorts")

    self:init(count or 4, portRadii or 1.05, approachRadii or 1.6)
end)

---Spreads the ports evenly around the station's equator (its right-forward plane).
---@param count integer
---@param portRadii number The ports' distance from the centre, in station radii
---@param approachRadii number The approach points' distance from the centre, in station radii
function DockingPortsComponent:init(count, portRadii, approachRadii)
    self.ports = {}
    for i = 1, count do
        local angle = (i - 1) * 2 * math.pi / count
        local right, forward = math.sin(angle), math.cos(angle)
        self.ports[i] = {
            offsetRadii = { right = right * portRadii, up = 0, forward = forward * portRadii },
            approachRadii = { right = right * approachRadii, up = 0, forward = forward * approachRadii },
            occupant = nil,
        }
    end
end

---@return DockingPort[]
function DockingPortsComponent:getPorts()
    return self.ports
end

---@param index integer
---@return DockingPort|nil
function DockingPortsComponent:getPort(index)
    return self.ports[index]
end

return DockingPortsComponent

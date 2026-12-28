local Component = require("Core.ECS.Component")

---@class DockingPort
---@field offsetRadii ApproachOffset Where a docked ship sits, in station radii along the station's axes
---@field approachRadii ApproachOffset Where a ship waits before it glides in, straight out of the port (a path
---port's: where its glide leaves the holding level, down its line in)
---@field upRadii ApproachOffset|nil Where a docked ship's back points (unit), the station's up without one
---@field occupant integer|nil The entity id of the ship that holds the port, from its reservation on
---@field pathRadii ApproachOffset[]|nil A path port's way in, in station radii: from its gate (the end of
---the straight line in from `approachRadii`) through a cave's mouth and tunnel to the berth's last turn.
---Its ship glides a smooth curve through them, faces back along the last leg docked, and leaves by them
---(`DockingSystem`)
---@field exitRadii ApproachOffset|nil A path port's exit: where a launch leaves its line, past the
---holding level
---@field maxShipRadiusM number|nil The largest ship (its radius, metres) the port takes; any when nil
---@field outer boolean|nil It lies outside the cave of a station built into a rock
---@field clamp table|nil A path port's clamp: its moving part (`StationPartComponent`) and the angle it
---stands open at
---@field guideIndex integer|nil Into the traffic's guide lights: the first along its path (a cave's)
---@field berth DockingBerth|nil A large berth's: a ship of `DockingSystem.berthShipM` or more holds outside
---the station there, its stern to the hull along the berth's axis (`offsetRadii`, out to where the hull
---ends); it takes ships up to half its length (`maxShipRadiusM`)

---@class DockingBerth
---@field lengthM number How long a ship it takes
---@field beamM number How wide the way along its axis is that the station keeps clear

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
---@field form string|nil The form its station is built in (`HullStyleDefs`): its holograms' shape
---@field traffic DockingTraffic|nil
---@field closed boolean|nil Its ports take no ships for now: `getPorts` lists none
---@overload fun(self: DockingPortsComponent, count: integer|nil, portRadii: number|nil, approachRadii: number|nil): DockingPortsComponent subclass internal
---@overload fun(count: integer|nil, portRadii: number|nil, approachRadii: number|nil): DockingPortsComponent subclass external
local DockingPortsComponent = Subclass("DockingPortsComponent", Component, function(self, count, portRadii, approachRadii)
    self:setComponentName("DockingPorts")

    self:init(count or 4, portRadii or 1.05, approachRadii or 1.6)
    self:setBerths(1, 1)
end)

-- A station's large berths: along its up axis and its down axis, the longer above.
DockingPortsComponent.berths = {
    { up = 1, lengthM = 1100, beamM = 300 },
    { up = -1, lengthM = 700, beamM = 200 },
}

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

---Puts the large berths after the other ports (so those keep their numbers), each where the hull ends
---along its axis: `top` and `bottom` in station radii from the centre, up and down. Berths there before
---are replaced, their holders kept.
---@param top number
---@param bottom number
function DockingPortsComponent:setBerths(top, bottom)
    local first = #self.ports + 1
    for i, port in ipairs(self.ports) do
        if port.berth then first = i break end
    end
    for i, b in ipairs(DockingPortsComponent.berths) do
        local at = b.up > 0 and top or -bottom
        local old = self.ports[first + i - 1]
        self.ports[first + i - 1] = {
            offsetRadii = { right = 0, up = at, forward = 0 },
            approachRadii = { right = 0, up = at, forward = 0 },
            berth = { lengthM = b.lengthM, beamM = b.beamM },
            maxShipRadiusM = b.lengthM / 2,
            occupant = old and old.occupant or nil,
        }
    end
end

---Gives every large berth the same length and beam, in metres.
---@param lengthM number
---@param beamM number
function DockingPortsComponent:sizeBerths(lengthM, beamM)
    for _, port in ipairs(self.ports) do
        if port.berth then
            port.berth.lengthM, port.berth.beamM, port.maxShipRadiusM = lengthM, beamM, lengthM / 2
        end
    end
end

---Opens or closes all ports. A ship that holds one keeps it until it leaves.
---@param open boolean
function DockingPortsComponent:setOpen(open)
    self.closed = not open or nil
end

local NONE = {}

---The ports ships can use now: none while they are closed.
---@return DockingPort[]
function DockingPortsComponent:getPorts()
    return self.closed and NONE or self.ports
end

---Every port the hull has, open or closed.
---@return DockingPort[]
function DockingPortsComponent:getBuiltPorts()
    return self.ports
end

---@param index integer
---@return DockingPort|nil
function DockingPortsComponent:getPort(index)
    return self.ports[index]
end

return DockingPortsComponent

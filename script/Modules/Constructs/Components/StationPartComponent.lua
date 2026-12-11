local Component = require("Core.ECS.Component")

--- A moving part of a station (a habitat ring): drawn as an entity of its own, turned about the
--- station's own axes. Its rotation at time t is the station's turned by `sign` * rate * t + `phase`
--- about `axis`; the rate is the one that pulls `gravity` g at its rim (`radius`, in the station mesh's
--- units, times the station's scale), or a steady `rate`. `StationMotionSystem` places it.
---@class StationPartComponent: Component
---@field station Entity the station it belongs to
---@field pivot Vec3f where it turns about, in the station mesh's units
---@field axis Vec3f unit axis in the station's axes
---@field radius number its rim's distance from the axis, in the station mesh's units
---@field gravity number g at its rim
---@field sign number 1 or -1: which way it turns
---@field phase number radians at time 0
---@field rate number|nil radians a second, steady (a radar's), in place of the gravity's
---@overload fun(self: StationPartComponent, station: Entity, pivot: Vec3f, axis: Vec3f, radius: number, gravity: number, sign: number, phase: number, rate: number|nil): StationPartComponent subclass internal
---@overload fun(station: Entity, pivot: Vec3f, axis: Vec3f, radius: number, gravity: number, sign: number, phase: number, rate: number|nil): StationPartComponent subclass external
local StationPartComponent = Subclass("StationPartComponent", Component,
    function(self, station, pivot, axis, radius, gravity, sign, phase, rate)
        self:setComponentName("StationPart")
        self.station = station
        self.pivot = pivot
        self.axis = axis
        self.radius = radius
        self.gravity = gravity
        self.sign = sign
        self.phase = phase
        self.rate = rate
    end)

return StationPartComponent

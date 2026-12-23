local Component = require("Core.ECS.Component")

--- A moving part of a station (spinning habitat ring or rotating radar dish):
--- drawn as its own entity, turned about the station's local axes. Its rotation
--- at time t is the station's turned by `sign * rate * t + phase` about `axis`.
--- `StationMotionSystem` updates every active part in closed form.
---@class (exact) StationPartComponent: Component
---@field station Entity the station it belongs to
---@field pivot Vec3f pivot point in the station mesh's local units
---@field axis Vec3f unit rotation axis in the station's local frame
---@field sign number 1 or -1: rotation direction
---@field phase number initial phase in radians
---@field rate number angular velocity in radians per second
---@overload fun(self: StationPartComponent, station: Entity, pivot: Vec3f, axis: Vec3f, sign: number, phase: number, rate: number): StationPartComponent
---@overload fun(station: Entity, pivot: Vec3f, axis: Vec3f, sign: number, phase: number, rate: number): StationPartComponent
local StationPartComponent = Subclass("StationPartComponent", Component,
    function(self, station, pivot, axis, sign, phase, rate)
        self:setComponentName("StationPart")
        self.station = station
        self.pivot = pivot
        self.axis = axis
        self.sign = sign or 1
        self.phase = phase or 0
        self.rate = rate or 0.12
    end)

return StationPartComponent

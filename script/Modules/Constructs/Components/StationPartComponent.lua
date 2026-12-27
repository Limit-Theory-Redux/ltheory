local Component = require("Core.ECS.Component")

---How a part folds up with its owner.
---@class StationPartFold
---@field angle number radians from open to folded
---@field from number when it starts to open and is open, as shares of the time its owner takes to unfold
---@field to number

--- A moving part of a station (a habitat ring) or of a big ship (a crane, a boom, a drill): drawn as an
--- entity of its own, turned about its owner's own axes (`station` is the owner, a ship's too). Its
--- rotation at time t is the owner's turned by `sign` * rate * t + `phase` about `axis`; the rate is the
--- one that pulls `gravity` g at its rim (`radius`, in the owner mesh's units, times the owner's scale),
--- or a steady `rate`. A part with a `swing` swings to and fro that far either side of where it was
--- built, in place of turning; one with a `slide` runs that far either way along `axis`, slowing at its
--- ends. A part with a `when` moves only while its owner does that ("docked": in
--- a port; "mining": at a rock) and comes to rest when it stops. A building depot's parts follow it: one with a
--- `fold` is a rack, folded by that much and open where it was built, one with a `load` some of the crates that lie
--- there. `StationMotionSystem` places it.
---@class StationPartComponent: Component
---@field station Entity the station it belongs to
---@field pivot Vec3f where it turns about, in the station mesh's units
---@field axis Vec3f unit axis in the station's axes
---@field radius number its rim's distance from the axis, in the station mesh's units
---@field gravity number g at its rim
---@field sign number 1 or -1: which way it turns
---@field phase number radians at time 0
---@field rate number|nil radians a second, steady (a radar's), in place of the gravity's
---@field swing number|nil radians either side it swings to, in place of turning
---@field slide number|nil how far either way along `axis` it runs, in place of turning, in the owner mesh's units
---@field when string|nil "docked" or "mining": what its owner does while it moves
---@field fold StationPartFold|nil how it folds up with its owner, in place of turning
---@field load number|nil drawn while its owner's racks are filled more than this (0..1); it does not move
---@overload fun(self: StationPartComponent, station: Entity, pivot: Vec3f, axis: Vec3f, radius: number, gravity: number, sign: number, phase: number, rate: number|nil, swing: number|nil, when: string|nil, slide: number|nil, fold: StationPartFold|nil, load: number|nil): StationPartComponent subclass internal
---@overload fun(station: Entity, pivot: Vec3f, axis: Vec3f, radius: number, gravity: number, sign: number, phase: number, rate: number|nil, swing: number|nil, when: string|nil, slide: number|nil, fold: StationPartFold|nil, load: number|nil): StationPartComponent subclass external
local StationPartComponent = Subclass("StationPartComponent", Component,
    function(self, station, pivot, axis, radius, gravity, sign, phase, rate, swing, when, slide, fold, load)
        self:setComponentName("StationPart")
        self.station = station
        self.pivot = pivot
        self.axis = axis
        self.radius = radius
        self.gravity = gravity
        self.sign = sign
        self.phase = phase
        self.rate = rate
        self.swing = swing
        self.when = when
        self.slide = slide
        self.fold = fold
        self.load = load
    end)

return StationPartComponent

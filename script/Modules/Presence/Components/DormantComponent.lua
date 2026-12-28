local Component = require("Core.ECS.Component")

---Marks a ship as virtual (`DormantShipSystem`): out of the physics scene, the flight and weapon
---systems and the view while it is far from the camera, its order flown as data. It holds what the
---ship gives up meanwhile, to have it back when it comes back, where it is (kept relative to a
---station while it waits with no order, so it moves with it), and its leg: how it moves every frame between
---decisions (`FarFlight`).
---@class DormantComponent: Component
---@field stashed Component[] The flight components taken off the ship
---@field battery WeaponBattery|nil Its weapon battery, out of the weapons' run
---@field anchorId integer|nil The station it waits by
---@field offset Vec3d|nil Where it waits from the station's centre
---@field position Position Where it is
---@field hidden boolean|nil Its render was hidden (and is shown again when it comes back)
---@field showRange number|nil How far off it is drawn (`DormantShipSystem:showRangeOf`, by its size)
---@field speed number|nil Game units a second along its leg behind a leader
---@field jumped boolean|nil Its drive runs on its leg (`JumpEvents`): that ends with an arrival
---@field legKey string|nil The Follow leg `speed` is for
---@field alongLength number|nil The way left when that leg was last timed
---@field kindDef table|false|nil Its `ShipKindDefs` entry (false: none), for its fights' rate
---@field luck number|nil Its fire's factor in fights by rates (`DormantShipSystem:fight`), drawn once
---@field goal table|nil Its MoveTo leg's goal, as last worked out
---@field goalAge number|nil Seconds since `goal` was worked out
---@field body RigidBody|nil Its body (out of the physics world while it is virtual)
---@field t0 number|nil When its leg began, or was last aimed (the system's clock); nil: no leg, it rests
---@field tEnd number|nil When its leg ends (nil: it goes on until the next decision)
---@field legEnded boolean|nil Its leg has ended: it decides this frame
---@field lx number|nil Where it was at `t0` (`FarFlight`), x
---@field ly number|nil The same, y
---@field lz number|nil The same, z
---@field vx number|nil Its velocity on a line, or the motion that carries it on a course, x
---@field vy number|nil The same, y
---@field vz number|nil The same, z
---@field course FlightCourse|nil How fast it is where on its way to a goal
---@field courseAt number|nil When that began
---@field courseKey string|integer|nil The order, or the point of a patrol, it is for
---@field courseLength number|nil The way to the goal it was worked out for
---@field stretch integer|nil The course's stretch it is on
---@field along number|nil How far along the course it was at `t0`
---@field gx number|nil Where the course ended at `t0`, x
---@field gy number|nil The same, y
---@field gz number|nil The same, z
---@field gvx number|nil The goal's velocity, x
---@field gvy number|nil The same, y
---@field gvz number|nil The same, z
---@field cx number|nil The motion of what it set out from, x
---@field cy number|nil The same, y
---@field cz number|nil The same, z
---@field movedAt number|nil When its way was last moved on: a leader moves before those beside it, once a step
---@field leader Entity|nil The leader it keeps its place beside
---@field ox number|nil That place from the leader, x
---@field oy number|nil The same, y
---@field oz number|nil The same, z
---@field closing number|nil How fast it closes up to its leader (game units a second), to `gap` from it
---@field gap number|nil
---@field leftScene boolean|nil It still moves as it did in the scene: it has made no decision since
---@field drivenAt number|nil When its drive was last set to its way (`FarFlight.setDrive`)
---@field charged number|nil The charge a drive that charges was given then (seconds)
---@field decideDt number|nil Seconds since its last decision
---@field facing Vec3f|nil The heading its body was last turned to
---@overload fun(self: DormantComponent): DormantComponent subclass internal
---@overload fun(): DormantComponent subclass external
local DormantComponent = Subclass("DormantComponent", Component, function(self)
    self:setComponentName("Dormant")
    self.stashed = {}
    self.battery = nil
    self.anchorId = nil
    self.offset = nil
    self.position = nil
end)

return DormantComponent

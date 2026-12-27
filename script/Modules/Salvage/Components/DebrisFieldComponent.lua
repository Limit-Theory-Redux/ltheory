local Component = require("Core.ECS.Component")
local SimClock = require("Shared.Helpers.SimClock")

---The pieces a hull broke into, drifting apart from where it broke (`DebrisFieldSystem`): what it was
---(its mesh cut into pieces, `HullCutter`, its material and scale), where and how it moved when it
---broke, and each piece's way out and tumble. A piece's place is worked out from the time since the
---break, so a field can be taken down and built again (as its wreck leaves and comes back into view)
---exactly where it would be. The field's middle follows its wreck's virtual body once it has one.
---@class DebrisFieldComponent: Component
---@field pieces HullPiece[] The hull's pieces (the largest first)
---@field motions table[] Each piece's {vx, vy, vz (game units/s), ax, ay, az (spin axis), spin, kick (rad/s)}
---@field material Material The hull's
---@field scale number The hull's (game units per mesh unit)
---@field rotation Quat The hull's when it broke
---@field origin Position Where it broke
---@field velocity Vec3d How it moved then
---@field brokeAt number `SimClock`
---@field seed integer|nil What it was broken up by
---@field wreckId integer|nil Its wreck's entity id, once it has one
---@field shown number Share of the pieces still there (salvage takes the smallest first), 0..1
---@field chunks Entity[] The pieces built, while it is in view (the first the largest)
---@overload fun(self: DebrisFieldComponent, spec: table): DebrisFieldComponent subclass internal
---@overload fun(spec: table): DebrisFieldComponent subclass external
local DebrisFieldComponent = Subclass("DebrisFieldComponent", Component, function(self, spec)
    self:setComponentName("DebrisField")
    self.pieces = spec.pieces
    self.motions = spec.motions
    self.material = spec.material
    self.scale = spec.scale
    self.rotation = spec.rotation
    self.origin = spec.origin
    self.velocity = spec.velocity
    self.brokeAt = spec.brokeAt or SimClock:now()
    self.seed = spec.seed
    self.wreckId = nil
    self.shown = 1
    self.chunks = {}
end)

---@return number Seconds since it broke
function DebrisFieldComponent:getAge()
    return SimClock:now() - self.brokeAt
end

---@return boolean Whether its pieces are built
function DebrisFieldComponent:isBuilt()
    return #self.chunks > 0
end

return DebrisFieldComponent

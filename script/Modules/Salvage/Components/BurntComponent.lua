local Component = require("Core.ECS.Component")
local SimClock = require("Shared.Helpers.SimClock")

---A burnt-out hull (a wreck's hulk): the hull material chars it, its seams glowing with embers that
---cool from when it was lost.
---@class BurntComponent: Component
---@field since number When it burnt (`SimClock`)
---@overload fun(self: BurntComponent, since: number|nil): BurntComponent subclass internal
---@overload fun(since: number|nil): BurntComponent subclass external
local BurntComponent = Subclass("BurntComponent", Component, function(self, since)
    self:setComponentName("Burnt")
    self.since = since or SimClock:now()
end)

---@return number
function BurntComponent:getSince()
    return self.since
end

return BurntComponent

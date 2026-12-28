local Component = require("Core.ECS.Component")

---How a station's stores of its inputs stand (`ShortageSystem`), so it is known when it runs short of one.
---@class ShortageComponent: Component
---@field watch table<integer, ShortageWatch> By item id
---@overload fun(self: ShortageComponent): ShortageComponent subclass internal
---@overload fun(): ShortageComponent subclass external
local ShortageComponent = Subclass("ShortageComponent", Component, function(self)
    self:setComponentName("EconomyShortage")

    self.watch = {}
end)

---Whether the station is short of an item, and since when.
---@param itemId integer
---@return number|nil since Economy seconds
function ShortageComponent:shortSince(itemId)
    local seen = self.watch[itemId]
    return seen and seen.short and seen.since or nil
end

return ShortageComponent

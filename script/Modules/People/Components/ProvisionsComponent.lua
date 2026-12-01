local Component = require("Core.ECS.Component")

---A crewed post's stores of food and water (rations): what it holds, and whether it ran out. The crew
---eats from them as time passes and they are restocked when the post docks (`ProvisionsSystem`).
---@class ProvisionsComponent: Component
---@field stores number Rations held
---@field short boolean Whether the stores ran out (the crew goes hungry)
---@field hungerS number Seconds of rationing since the crew was last told it is hungry
---@overload fun(self: ProvisionsComponent, stores: number|nil): ProvisionsComponent subclass internal
---@overload fun(stores: number|nil): ProvisionsComponent subclass external
local ProvisionsComponent = Subclass("ProvisionsComponent", Component, function(self, stores)
    self:setComponentName("Provisions")

    self.stores = stores or 0
    self.short = false
    self.hungerS = 0
end)

---@return number
function ProvisionsComponent:getStores()
    return self.stores
end

---@param stores number
function ProvisionsComponent:setStores(stores)
    self.stores = math.max(0, stores)
end

---@return boolean
function ProvisionsComponent:isShort()
    return self.short
end

---@param short boolean
function ProvisionsComponent:setShort(short)
    self.short = short
end

return ProvisionsComponent

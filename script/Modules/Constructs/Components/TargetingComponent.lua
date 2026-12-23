local Component = require("Core.ECS.Component")

---@param self TargetingComponent
---@param range? number
local function initTargetingComponent(self, range)
    self:setComponentName("Targeting")
    self.target = nil
    self.range = range or math.huge
    self.autoAcquire = false
end

---@class (exact) TargetingComponent: Component
---@field target Entity|nil
---@field range number
---@field autoAcquire boolean
---@overload fun(range?: number): TargetingComponent
local TargetingComponent = Subclass("TargetingComponent", Component, initTargetingComponent)

function TargetingComponent:getTarget()
    return self.target
end

---@param target Entity|nil
function TargetingComponent:setTarget(target)
    self.target = target
end

function TargetingComponent:getRange()
    return self.range
end

---@param range number
function TargetingComponent:setRange(range)
    assert(range >= 0)
    self.range = range
end

function TargetingComponent:isAutoAcquireEnabled()
    return self.autoAcquire
end

---@param enabled boolean
function TargetingComponent:setAutoAcquireEnabled(enabled)
    self.autoAcquire = enabled == true
end

return TargetingComponent

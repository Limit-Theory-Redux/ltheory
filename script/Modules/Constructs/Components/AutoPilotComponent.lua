local Component = require("Core.ECS.Component")
local NameComponent = require("Modules.Core.Components.NameComponent")

---@class AutoPilotComponent: Component
---@overload fun(): AutoPilotComponent
--- What the player's autopilot flies: the order it issued to the ship (a MoveTo, or a Patrol through
--- a route), and the entity it was given as the target (for its name). Both are nil while the
--- autopilot is off.
local AutoPilotComponent = Subclass("AutoPilotComponent", Component, function(self)
    self:setComponentName("AutoPilot")

    self._order        = nil     -- Entity: the order (MoveTo or Patrol)
    self._targetEntity = nil     -- Entity: the target of the order, nil for a point
end)

---@return boolean
function AutoPilotComponent:isActive()         return self._order ~= nil end
---@return Entity|nil
function AutoPilotComponent:getOrder()         return self._order end
---@return Entity|nil
function AutoPilotComponent:getTargetEntity()  return self._targetEntity end

--- Keep the order of an engagement and its target.
---@param order Entity
---@param targetEntity Entity|nil Nil when the target is a point
function AutoPilotComponent:setEngagement(order, targetEntity)
    self._order, self._targetEntity = order, targetEntity
end

--- Let go of the engagement.
function AutoPilotComponent:endEngagement()
    self._order, self._targetEntity = nil, nil
end

--- The target's name for the HUD (its own name, or the entity's text without one)
---@return string
function AutoPilotComponent:getTargetName()
    if self._targetEntity then
        local name = self._targetEntity:get(NameComponent)
        return name and name:getName() or tostring(self._targetEntity)
    elseif self._order then
        return "Position"
    end
    return ""
end

return AutoPilotComponent

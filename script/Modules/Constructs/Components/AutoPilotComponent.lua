local Component = require("Core.ECS.Component")
local NameComponent = require("Modules.Core.Components.NameComponent")

---@class AutoPilotComponent: Component
---@overload fun(): AutoPilotComponent
--- What the player's autopilot flies: the order it issued to the ship (a MoveTo, or a Patrol through
--- a route), and the entity it was given as the target (for its name), or the place
--- (`AutoPilotPlaces`: a belt's rock, a wreck). All are nil while the autopilot is off.
local AutoPilotComponent = Subclass("AutoPilotComponent", Component, function(self)
    self:setComponentName("AutoPilot")

    self._order        = nil     -- Entity: the order (MoveTo or Patrol)
    self._targetEntity = nil     -- Entity: the target of the order, nil for a point
    ---@type AutoPilotPlace|nil
    self._place        = nil     -- What the order's point is beside, nil for any other target
    self._placeAt      = nil     -- Position: where the place was when the point was taken
end)

---@return boolean
function AutoPilotComponent:isActive()         return self._order ~= nil end
---@return Entity|nil
function AutoPilotComponent:getOrder()         return self._order end
---@return Entity|nil target The entity it flies to: a place's while it is one
function AutoPilotComponent:getTargetEntity()
    if self._place then return self._place.entity() end
    return self._targetEntity
end
---@return AutoPilotPlace|nil place
---@return Position|nil at Where it was when the order's point was taken
function AutoPilotComponent:getPlace()         return self._place, self._placeAt end

--- Keep the order of an engagement and its target.
---@param order Entity
---@param targetEntity Entity|nil Nil when the target is a point
function AutoPilotComponent:setEngagement(order, targetEntity)
    self._order, self._targetEntity = order, targetEntity
    self._place, self._placeAt = nil, nil
end

--- Keep the order of an engagement that flies to a point beside a place.
---@param order Entity
---@param place AutoPilotPlace
---@param at Position Where the place is as the point is taken
function AutoPilotComponent:setPlaceEngagement(order, place, at)
    self:setEngagement(order, nil)
    self._place, self._placeAt = place, at
end

--- Let go of the engagement.
function AutoPilotComponent:endEngagement()
    self._order, self._targetEntity = nil, nil
    self._place, self._placeAt = nil, nil
end

--- The target's name for the HUD (its own name, or the entity's text without one)
---@return string
function AutoPilotComponent:getTargetName()
    if self._place then
        return self._place.name
    elseif self._targetEntity then
        local name = self._targetEntity:get(NameComponent)
        return name and name:getName() or tostring(self._targetEntity)
    elseif self._order then
        return "Position"
    end
    return ""
end

return AutoPilotComponent

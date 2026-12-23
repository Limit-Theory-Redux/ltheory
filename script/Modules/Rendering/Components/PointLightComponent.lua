local Component = require("Core.ECS.Component")

---@class (exact) PointLightSource
---@field position? Position
---@field pos? Position
---@field enabled? boolean
---@field radius? number
---@field intensity? number
---@field color? ColorLike

---@param self PointLightComponent
---@param color ColorLike|nil
---@param radius number
---@param intensity number
---@param enabled boolean|nil
local function initPointLightComponent(self, color, radius, intensity, enabled)
    self:setComponentName("PointLight")
    self.color = color and Color.from(color) or Color(0, 0, 0, 1)
    self.radius = radius or 0
    self.intensity = intensity or 1
    self.enabled = enabled ~= false
    -- Optional bounded samples used by elongated effects such as beams. The
    -- normal single-source case remains driven by the owning entity transform.
    self.sources = nil
end

---@class (exact) PointLightComponent: Component
---@field color Color
---@field radius number
---@field intensity number
---@field enabled boolean
---@field sources PointLightSource[]|nil
local PointLightComponent = Subclass("PointLightComponent", Component, initPointLightComponent)

---@class (exact) PointLightComponent
---@overload fun(color: ColorLike|nil, radius: number, intensity: number, enabled?: boolean): PointLightComponent

---@param color ColorLike
function PointLightComponent:setColor(color)
    self.color = Color.from(color)
end

---@return Color
function PointLightComponent:getColor()
    return self.color
end

---@param radius number
function PointLightComponent:setRadius(radius)
    self.radius = radius
end

---@return number
function PointLightComponent:getRadius()
    return self.radius
end

---@param intensity number
function PointLightComponent:setIntensity(intensity)
    self.intensity = intensity
end

---@return number
function PointLightComponent:getIntensity()
    return self.intensity
end

---@param enabled boolean
function PointLightComponent:setEnabled(enabled)
    self.enabled = enabled == true
end

---@return boolean
function PointLightComponent:isEnabled()
    return self.enabled == true
end

---@param sources PointLightSource[]|nil
function PointLightComponent:setSources(sources)
    self.sources = sources
end

---@return PointLightSource[]|nil
function PointLightComponent:getSources()
    return self.sources
end

return PointLightComponent

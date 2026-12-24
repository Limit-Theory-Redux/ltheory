local Component = require("Core.ECS.Component")

---@class PointLightComponent: Component
---@overload fun(color: Color|Vec3f, radius: number, intensity: number, enabled?: boolean): PointLightComponent
local PointLightComponent = Subclass("PointLightComponent", Component, function(self, color, radius, intensity, enabled)
    self:setComponentName("PointLight")
    self.color = color or Vec3f()
    self.radius = radius or 0
    self.intensity = intensity or 1
    self.enabled = enabled ~= false
    -- Optional bounded samples used by elongated effects such as beams. The
    -- normal single-source case remains driven by the owning entity transform.
    self.sources = nil
    -- Whether it lights a surface up to a limit, however near it is (`setLimited`)
    self.limited = false
    -- How much of its light is left (`setDim`)
    self.dim = 1
end)

---@param color Color|Vec3f
function PointLightComponent:setColor(color)
    self.color = color
end

---@return Color|Vec3f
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

---A light with a limit never lights a surface brighter than a fire of a size would (`light/point.glsl`):
---for a flash in the open, whose place against a hull is chance. A lamp put at its distance from what
---it lights has none.
---@param limited boolean
function PointLightComponent:setLimited(limited)
    self.limited = limited == true
end

---@return boolean
function PointLightComponent:isLimited()
    return self.limited == true
end

---How much of its light is left as it fades, or is shared with others near it (0..1). On a light with a limit
---it counts after the limit, so what the light gives next to a hull fades too.
---@param dim number
function PointLightComponent:setDim(dim)
    self.dim = math.max(0, math.min(1, dim))
end

---@return number
function PointLightComponent:getDim()
    return self.dim or 1
end

---@param sources table[]|nil
function PointLightComponent:setSources(sources)
    self.sources = sources
end

---@return table[]|nil
function PointLightComponent:getSources()
    return self.sources
end

return PointLightComponent

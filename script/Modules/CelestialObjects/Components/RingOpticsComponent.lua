local Component = require("Core.ECS.Component")

---@class RingOpticsComponent: Component
---@overload fun(self: RingOpticsComponent, class: string, depth: number, albedo: number): RingOpticsComponent
---@overload fun(class: string, depth: number, albedo: number): RingOpticsComponent
--- How a planetary ring takes the light: its class (a ruleset's `asteroidRings.aspects.classes` key, e.g.
--- dense or faint), the normal optical depth of its densest bands, and its particles' share of the light
--- they scatter (single-scattering albedo).
local RingOpticsComponent = Subclass("RingOpticsComponent", Component, function(self, class, opticalDepth, albedo)
    self:setComponentName("CelestialRingOpticsComponent")
    self.class = class
    self.opticalDepth = opticalDepth
    self.albedo = albedo
end)

---@return string
function RingOpticsComponent:getClass() return self.class end

---@return number
function RingOpticsComponent:getOpticalDepth() return self.opticalDepth end

---@return number
function RingOpticsComponent:getAlbedo() return self.albedo end

return RingOpticsComponent

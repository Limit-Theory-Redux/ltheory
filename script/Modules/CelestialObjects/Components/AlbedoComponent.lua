local Component = require("Core.ECS.Component")

--- How much of its star's light a planet or a moon reflects.
---@class AlbedoComponent: Component
---@overload fun(self: AlbedoComponent, albedo: number): AlbedoComponent subclass internal
---@overload fun(albedo: number): AlbedoComponent subclass external
local AlbedoComponent = Subclass("AlbedoComponent", Component, function(self, albedo)
    self:setComponentName("CelestialAlbedoComponent")
    self.albedo = albedo
end)

---@return number albedo 0 to 1
function AlbedoComponent:getAlbedo()
    return self.albedo
end

return AlbedoComponent

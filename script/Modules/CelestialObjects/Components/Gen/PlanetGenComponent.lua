local Component = require("Core.ECS.Component")
local PlanetLook = require("Modules.CelestialObjects.PlanetLook")

---A planet's look, as its type's look rules drew it (`PlanetLook.draw`): what its surface is baked
---and its materials are written from.
---@class PlanetGenComponent: Component
---@overload fun(self: PlanetGenComponent, look: PlanetLookValues): PlanetGenComponent subclass internal
---@overload fun(look: PlanetLookValues): PlanetGenComponent subclass external
local PlanetGenComponent = Subclass("PlanetGenComponent", Component, function(self, look)
    self:setComponentName("CelestialPlanetGenComponent")
    ---@type PlanetLookValues
    self.look = look
end)

---@return PlanetLookValues
function PlanetGenComponent:getLook()
    return self.look
end

---How the planet reflects the star's light, roughly, as one colour (its planetshine,
---light/directional): its palette under its sea, ice and clouds.
---@return Vec3f
function PlanetGenComponent:getAlbedo()
    if not self.albedo then self.albedo = PlanetLook.albedo(self.look) end
    return self.albedo
end

return PlanetGenComponent

local Component = require("Core.ECS.Component")
local PlanetLook = require("Modules.CelestialObjects.PlanetLook")

---A moon's look, as its type's look rules drew it (`PlanetLook.draw`, `moons.bodies`): what its
---surface is baked and its materials are written from, as a planet's are.
---@class MoonGenComponent: Component
---@overload fun(self: MoonGenComponent, look: PlanetLookValues): MoonGenComponent subclass internal
---@overload fun(look: PlanetLookValues): MoonGenComponent subclass external
local MoonGenComponent = Subclass("MoonGenComponent", Component, function(self, look)
    self:setComponentName("CelestialMoonGenComponent")
    ---@type PlanetLookValues
    self.look = look
end)

---@return PlanetLookValues
function MoonGenComponent:getLook()
    return self.look
end

---How the moon reflects the star's light, roughly, as one colour (its planetshine,
---light/directional): its palette under its maria and haze.
---@return Vec3f
function MoonGenComponent:getAlbedo()
    if not self.albedo then self.albedo = PlanetLook.albedo(self.look) end
    return self.albedo
end

return MoonGenComponent

local Component = require("Core.ECS.Component")

---@class MoonGenComponent: Component
---@overload fun(self: MoonGenComponent, genOptions: MoonGenOptions): MoonGenComponent subclass internal
---@overload fun(genOptions: PlanetGenOptions): MoonGenComponent subclass external
local MoonGenComponent = Subclass("MoonGenComponent", Component, function(self, genOptions)
    self:setComponentName("CelestialMoonGenComponent")

    ---@class MoonGenOptions
    ---@field craterDensity number
    ---@field craterSharpness number
    ---@field mariaAmount number
    ---@field highlandColor Vec3f
    ---@field mariaColor Vec3f
    ---@field heightMult number
    ---@field enableAtmosphere boolean

    -- Surface
    self.craterDensity    = genOptions.craterDensity
    self.craterSharpness  = genOptions.craterSharpness
    self.mariaAmount      = genOptions.mariaAmount
    -- Colors
    self.highlandColor    = genOptions.highlandColor
    self.mariaColor       = genOptions.mariaColor

    -- Levels
    self.heightMult       = genOptions.heightMult
    -- Atmosphere
    self.enableAtmosphere = genOptions.enableAtmosphere
end)

---How the moon reflects the star's light, roughly, as one colour (its
---planetshine, light/directional): the mean of its highland and maria colours.
---@return Vec3f
function MoonGenComponent:getAlbedo()
    if self.albedo then return self.albedo end
    local h, m = self.highlandColor, self.mariaColor
    self.albedo = Vec3f(0.5 * (h.x + m.x), 0.5 * (h.y + m.y), 0.5 * (h.z + m.z))
    return self.albedo
end

return MoonGenComponent

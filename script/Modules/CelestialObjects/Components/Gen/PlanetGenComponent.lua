local Component = require("Core.ECS.Component")

---@class PlanetGenComponent: Component
---@overload fun(self: PlanetGenComponent, genOptions: PlanetGenOptions): PlanetGenComponent subclass internal
---@overload fun(genOptions: PlanetGenOptions): PlanetGenComponent subclass external
local PlanetGenComponent = Subclass("PlanetGenComponent", Component, function(self, genOptions)
    self:setComponentName("CelestialPlanetGenComponent")

    ---@class PlanetGenOptions
    ---@field surfaceFreq number
    ---@field surfacePower number
    ---@field surfaceCoef Vec4f
    ---@field color1 Vec3f
    ---@field color2 Vec3f
    ---@field color3 Vec3f
    ---@field color4 Vec3f
    ---@field oceanLevel number
    ---@field cloudLevel number
    ---@field atmoScale number

    -- Surface
    self.surfaceFreq  = genOptions.surfaceFreq
    self.surfacePower = genOptions.surfacePower
    self.surfaceCoef  = genOptions.surfaceCoef
    -- Colors
    self.color1       = genOptions.color1
    self.color2       = genOptions.color2
    self.color3       = genOptions.color3
    self.color4       = genOptions.color4
    -- Levels
    self.oceanLevel   = genOptions.oceanLevel
    self.cloudLevel   = genOptions.cloudLevel
    -- Atmosphere
    self.atmoScale    = genOptions.atmoScale
end)

-- The ocean's colour in the surface shader (material/planet: kOceanColor)
local OCEAN = Vec3f(0.01, 0.13, 0.20)

---How the planet reflects the star's light, roughly, as one colour (its
---planetshine, light/directional): its land colours as the surface shader maps
---them (1 - exp(-(4c)^2) of the mean of color1 and color2), half covered by
---ocean, and a third of it by white clouds.
---@return Vec3f
function PlanetGenComponent:getAlbedo()
    if self.albedo then return self.albedo end
    local function channel(a, b, ocean)
        local land = 2.0 * (a + b) -- 4 * the mean
        land = 1 - math.exp(-land * land)
        return 0.65 * (0.5 * land + 0.5 * ocean) + 0.35 * 0.8
    end
    local c1, c2 = self.color1, self.color2
    self.albedo = Vec3f(channel(c1.x, c2.x, OCEAN.x), channel(c1.y, c2.y, OCEAN.y), channel(c1.z, c2.z, OCEAN.z))
    return self.albedo
end

return PlanetGenComponent

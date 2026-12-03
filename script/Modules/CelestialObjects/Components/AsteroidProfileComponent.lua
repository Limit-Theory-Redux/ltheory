local Component = require("Core.ECS.Component")

--- What an asteroid belt or ring is made of: a field profile
--- (Config.gen.asteroidProfiles), as its ruleset's `profile` aspect picked it.
---@class AsteroidProfileComponent: Component
---@overload fun(self: AsteroidProfileComponent, profile: table): AsteroidProfileComponent subclass internal
---@overload fun(profile: table): AsteroidProfileComponent subclass external
local AsteroidProfileComponent = Subclass("AsteroidProfileComponent", Component, function(self, profile)
    self:setComponentName("CelestialAsteroidProfile")
    self.profile = profile
end)

---@return table profile
function AsteroidProfileComponent:getProfile()
    return self.profile
end

return AsteroidProfileComponent

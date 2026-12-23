local Component = require("Core.ECS.Component")

---@class (exact) SeedComponent: Component
---@field package seed GameSeed
---@overload fun(self: SeedComponent, seed: GameSeed): SeedComponent subclass internal
---@overload fun(seed: GameSeed): SeedComponent subclass external
local SeedComponent = Subclass("SeedComponent", Component, function(self, seed)
    self:setComponentName("GenerationSeedComponent")

    self.seed = seed
end)

---@return GameSeed
function SeedComponent:getSeed()
    return self.seed
end

return SeedComponent

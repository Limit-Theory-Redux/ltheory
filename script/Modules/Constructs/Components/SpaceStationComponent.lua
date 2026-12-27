local Component = require("Core.ECS.Component")

---@class SpaceStationComponent: Component
---@overload fun(self: SpaceStationComponent): SpaceStationComponent subclass internal
---@overload fun(): SpaceStationComponent subclass external
---@field noGuards boolean|nil It hires no guards out of its takings (`SecurityProjectSystem`)
---@field raidedAt number|nil When raiders set out for it last, economy seconds (`StationRaidSystem`)
--- Marks an entity as a space station: systems find stations by viewing it.
local SpaceStationComponent = Subclass("SpaceStationComponent", Component, function(self)
    self:setComponentName("SpaceStation")
end)

return SpaceStationComponent

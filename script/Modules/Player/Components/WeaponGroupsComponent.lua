local Component = require("Core.ECS.Component")

---A weapon group of the player's ship: what kind it is ("guns": direct fire, guns and beams;
---"missiles"; "mining": the mining laser) and the mounts it fires, by their names (`mountId`, as the
---ship's armament names them, so they hold across a rebuild of the armament).
---@class WeaponGroup
---@field kind string
---@field mounts string[]

---The weapon groups of one of the player's ships (`PlayerWeaponGroups`): its groups in the order the
---HUD numbers them, and which of them the trigger fires (`picked`). It is saved with the ship, so the
---ship keeps its groups and its pick through a save. Data only.
---@class WeaponGroupsComponent: Component
---@field groups WeaponGroup[]
---@field picked integer The picked group's number, 1 for the first
---@overload fun(self: WeaponGroupsComponent): WeaponGroupsComponent subclass internal
---@overload fun(): WeaponGroupsComponent subclass external
local WeaponGroupsComponent = Subclass("WeaponGroupsComponent", Component, function(self)
    self:setComponentName("WeaponGroups")
    self.groups = {}
    self.picked = 1
end)

return WeaponGroupsComponent

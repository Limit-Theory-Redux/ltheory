local Component = require("Core.ECS.Component")

---@class ConstructionGoods
---@field item integer Item id
---@field count integer Units the building takes

---What an entity is being built into (doc/script/construction.md): the goods it takes, how much of it the drones
---have built, and what it becomes. On a new station's hull (`kind`), or on an entity of its own for an extension
---of a station that works (`extends`): a module added to it, or one of its modules a size up. The goods wait in the
---entity's inventory until it is finished. Data only: `ConstructionSites` founds and ends it, `ConstructionSystem`
---runs it.
---@class ConstructionSiteComponent: Component
---@field kind string|nil The `StationEconomyDefs` kind it becomes
---@field size integer|nil How many times its template's size it is built at
---@field recipes table<string, string>|nil Its owner's alternate recipes, by recipe key
---@field extends integer|nil The station it extends
---@field recipe string|nil The recipe (`RecipeDefs` key) the added or grown module runs
---@field goods ConstructionGoods[] In item name order
---@field built number The mass of goods built in
---@field progressAt number|nil When goods last came or drones last built, simulated seconds
---@field delivered number|nil The mass of goods on hand at its last step
---@field drones integer The drones that build it now
---@field projectId integer|nil The project it is built for
---@field hires boolean|nil Whether a hired construction ship builds it
---@field ship integer|nil That ship (entity id), once it is in the system
---@field hireAt number|nil When the next comes, one having been lost, simulated seconds
---@field crewPay number|nil What such ships get for the whole site
---@field crewDue number|nil What they have earned and not been paid yet
---@field idleSince number|nil Since when goods lie at it that no drone builds, simulated seconds
---@field kept boolean|nil Its system is being left, and it is written down (`FarAssets`): its credits go with it
---@overload fun(self: ConstructionSiteComponent, spec: table): ConstructionSiteComponent subclass internal
---@overload fun(spec: table): ConstructionSiteComponent subclass external
local ConstructionSiteComponent = Subclass("ConstructionSiteComponent", Component, function(self, spec)
    self:setComponentName("ConstructionSite")
    self.kind = spec.kind
    self.size = spec.size
    self.recipes = spec.recipes
    self.extends = spec.extends
    self.recipe = spec.recipe
    self.goods = spec.goods or {}
    self.built = 0
    self.progressAt = nil
    self.delivered = nil
    self.drones = 0
    self.projectId = nil
    self.hires, self.ship, self.hireAt = nil, nil, nil
    self.crewPay, self.crewDue = nil, nil
    self.idleSince = nil
    self.kept = nil
    self.nextStepAt = nil
end)

return ConstructionSiteComponent

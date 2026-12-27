local Component = require("Core.ECS.Component")

---What makes a small station a building depot (doc/script/construction.md, "The depot"): the place beside a new
---station's site where its goods are sold and handed over while it is built. The goods are the site's, and wait in
---its inventory. Data only: `Depots` places it, opens it and takes it away.
---@class DepotComponent: Component
---@field siteId integer|nil The site it serves
---@field openAt number When it has unfolded, simulated seconds
---@field foldedAt number|nil Its site needs it no more: when it has folded up and can be taken away
---@field robbedAt number|nil When raiders took goods from it last, simulated seconds
---@field open boolean Whether its docks and its market are open
---@overload fun(self: DepotComponent, spec: table): DepotComponent subclass internal
---@overload fun(spec: table): DepotComponent subclass external
local DepotComponent = Subclass("DepotComponent", Component, function(self, spec)
    self:setComponentName("Depot")
    self.siteId = spec.siteId
    self.openAt = spec.openAt or 0
    self.open = false
    self.foldedAt = nil
    self.robbedAt = nil
end)

return DepotComponent

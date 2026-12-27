local Component = require("Core.ECS.Component")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")

---What makes a small station a building depot (doc/script/construction.md, "The depot"): the place beside a new
---station's site where its goods are sold and handed over while it is built. The goods are the site's, and wait in
---its inventory. Data only: `Depots` places it, opens it and takes it away.
---@class DepotComponent: Component
---@field siteId integer|nil The site it serves
---@field openAt number When it has unfolded, simulated seconds
---@field foldedAt number|nil Its site needs it no more: when it has folded up and can be taken away
---@field robbedAt number|nil When raiders took goods from it last, simulated seconds
---@field open boolean Whether its docks and its market are open
---@field filled number How full its racks are seen to be, 0 to 1 (not saved: `Depots.fill`)
---@overload fun(self: DepotComponent, spec: table): DepotComponent subclass internal
---@overload fun(spec: table): DepotComponent subclass external
local DepotComponent = Subclass("DepotComponent", Component, function(self, spec)
    self:setComponentName("Depot")
    self.siteId = spec.siteId
    self.openAt = spec.openAt or 0
    self.open = false
    self.foldedAt = nil
    self.robbedAt = nil
    self.filled = 0
end)

---How far it is unfolded, 0 to 1.
---@param now number Simulated seconds
---@return number
function DepotComponent:getUnfolded(now)
    local left = self.foldedAt and self.foldedAt - now or not self.open and self.openAt - now or 0
    local share = left / ConstructionConfig.depot.unfoldS
    return math.max(0, math.min(1, self.foldedAt and share or 1 - share))
end

return DepotComponent

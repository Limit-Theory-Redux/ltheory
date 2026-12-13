local Component = require("Core.ECS.Component")

---A piece of a signal's site (`SiteSystem`): a wreck or a canister the site spawner made, and which
---piece of which site it is. Not saved: the site's record in the atlas keeps what is left of it, and the
---piece is made again from it when the player comes back.
---@class SitePieceComponent: Component
---@field site string Its site's key ("<system>:<place>")
---@field index integer Its place among the site's pieces
---@overload fun(self: SitePieceComponent, site: string, index: integer): SitePieceComponent subclass internal
---@overload fun(site: string, index: integer): SitePieceComponent subclass external
local SitePieceComponent = Subclass("SitePieceComponent", Component, function(self, site, index)
    self:setComponentName("SitePiece")
    self.site = site
    self.index = index
end)

return SitePieceComponent

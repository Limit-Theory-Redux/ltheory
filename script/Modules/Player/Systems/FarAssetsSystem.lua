local FarAssets = require("Modules.Player.Managers.FarAssets")

-- Design: doc/script/player.md

---Pays the player what their ships in other systems make, carries out the orders that reached them
---and brings in those that arrived (`FarAssets:settle`), every `settleS` seconds of the game. Runs at
---PreSim.
---@class FarAssetsSystem
local FarAssetsSystem = Class("FarAssetsSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function FarAssetsSystem:registerVars()
    self.settleS = 10
    self.untilSettle = 0
end

function FarAssetsSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function FarAssetsSystem:onPreSim(e)
    if not next(FarAssets.bySystem) and #FarAssets.travelling == 0 then return end
    self.untilSettle = self.untilSettle - e:deltaTime()
    if self.untilSettle > 0 then return end
    self.untilSettle = self.settleS
    FarAssets:settle()
end

return FarAssetsSystem()

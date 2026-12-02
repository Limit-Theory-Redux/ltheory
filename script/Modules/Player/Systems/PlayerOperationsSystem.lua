local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")

-- Design: doc/script/player.md

---Follows the player's operations every `checkS` (`PlayerOperations:update`): a step whose project
---ended starts the next one, or ends its run. The projects themselves run in `ProjectSystem`, at
---its own pace. Runs at PreSim, so it stops while the game is paused.
---@class PlayerOperationsSystem
local PlayerOperationsSystem = Class("PlayerOperationsSystem", function(self)
    self.checkS = 1
    self.untilCheck = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---@param e EventData
function PlayerOperationsSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    PlayerOperations:seed()
    PlayerOperations:update()
end

return PlayerOperationsSystem()

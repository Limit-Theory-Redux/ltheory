local StoryDefs = require("Shared.Definitions.StoryDefs")
local PlayerStory = require("Modules.Player.Managers.PlayerStory")

-- Design: doc/script/story.md

---Has the player's story look at the galaxy's map and at what they own (`PlayerStory:look`), every
---`StoryDefs.LookS` seconds of the game. Runs at PreSim.
---@class PlayerStorySystem
local PlayerStorySystem = Class("PlayerStorySystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerStorySystem:registerVars()
    self.untilLook = 0
end

function PlayerStorySystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function PlayerStorySystem:onPreSim(e)
    self.untilLook = self.untilLook - e:deltaTime()
    if self.untilLook > 0 then return end
    self.untilLook = StoryDefs.LookS
    PlayerStory:look()
end

---Looks again at once (the game ended, or another begins).
function PlayerStorySystem:clear()
    self.untilLook = 0
    PlayerStory:clear()
end

return PlayerStorySystem()

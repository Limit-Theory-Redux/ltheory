---@type UIView
local Saves = UICore.View {
    name = "Saves",
    noDarken = true -- the page darkens the game itself
}

local SavesPage = require("UI.HmGui.Components.MainMenu.Pages.SavesPage")

-- The pause menu's saved games (`SavesPage`): one is loaded in place of the game running now, or this
-- game is saved over it. Escape is `LimitTheoryRedux:onInput`'s.

local page = SavesPage(function() LimitTheoryRedux:closeSaves() end, function(save)
    if LimitTheoryRedux:saveGame(save.slot, { name = save.name }) then LimitTheoryRedux:closePauseMenu() end
end)

function Saves:onInput() end
function Saves:onUpdate(dt) end
function Saves:onViewOpen(isPageOpen) page:open() end

page:addTo(Saves, "the game stays paused", false)

return Saves

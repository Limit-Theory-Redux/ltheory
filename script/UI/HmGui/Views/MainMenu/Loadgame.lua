---@type UIView
local LoadgameView = UICore.View {
    name = "Loadgame",
    noDarken = true -- the page darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local SavesPage = require("UI.HmGui.Components.MainMenu.Pages.SavesPage")

-- The main menu's saved games (`SavesPage`).

local page = SavesPage(function() UIRouter:getCurrentPage():setView("Main") end)

function LoadgameView:onInput() end
function LoadgameView:onUpdate(dt) end
function LoadgameView:onViewOpen(isPageOpen) page:open() end
function LoadgameView:onViewClose(isPageClose) end

---The saves listed, newest first.
---@return SaveSlotInfo[]
function LoadgameView:getSaves() return page.saves end

---Asks whether to delete the `index`-th save listed.
---@param index integer
function LoadgameView:askDelete(index) page.deleting = page.saves[index] end

---The save the question asks about, if it is open.
---@return SaveSlotInfo|nil
function LoadgameView:getDeleting() return page.deleting end

function LoadgameView:cancelDelete() page.deleting = nil end

---Deletes the save the question asks about, and lists the saves again.
function LoadgameView:confirmDelete() page:confirmDelete() end

page:addTo(LoadgameView, nil, true)

return LoadgameView

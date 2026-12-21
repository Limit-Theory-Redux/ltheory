-- The docked screen's tabs, laid out like the station mockups (each draws
-- the whole main area of StationFrame, in design pixels at 1920 x 1080).
--
-- Each tab lives in its own submodule under UI/HmGui/Views/Gameplay/StationTabs/;
-- this file is the public facade keeping the StationTabs.* API unchanged.

local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
local Shared = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local px = StationFrame.px

local StationTabs = {
    state     = Shared.state,
    hangar    = require("UI.HmGui.Views.Gameplay.StationTabs.Hangar"),
    storage   = require("UI.HmGui.Views.Gameplay.StationTabs.Storage"),
    market    = require("UI.HmGui.Views.Gameplay.StationTabs.Market"),
    fitting   = require("UI.HmGui.Views.Gameplay.StationTabs.Fitting"),
    bounties      = require("UI.HmGui.Views.Gameplay.StationTabs.Bounties"),
    contracts     = require("UI.HmGui.Views.Gameplay.StationTabs.Contracts"),
    cartographics = require("UI.HmGui.Views.Gameplay.StationTabs.Cartographics"),
    fence         = require("UI.HmGui.Views.Gameplay.StationTabs.Fence"),
    industry  = require("UI.HmGui.Views.Gameplay.StationTabs.Industry"),
    crew      = require("UI.HmGui.Views.Gameplay.StationTabs.Crew"),
    nearby    = require("UI.HmGui.Views.Gameplay.StationTabs.Nearby"),
    career    = require("UI.HmGui.Views.Gameplay.StationTabs.Career"),
    factions  = require("UI.HmGui.Views.Gameplay.StationTabs.Factions"),
    relief    = require("UI.HmGui.Views.Gameplay.StationTabs.Relief"),
    research  = require("UI.HmGui.Views.Gameplay.StationTabs.Research"),
    logistics = require("UI.HmGui.Views.Gameplay.StationTabs.Logistics"),
    equity    = require("UI.HmGui.Views.Gameplay.StationTabs.Equity"),
    academy = require("UI.HmGui.Views.Gameplay.StationTabs.Academy"),
}

------------------------------------------------------------------------------
-- The Station view's own tabs, in a panel

---@param title string
---@param note string|nil
---@param body UILayoutGrid|nil a UILayoutGrid
---@param W number
---@param H number
function StationTabs.panelled(title, note, body, W, H)
    StationFrame.panel(W, H)
    StationFrame.titleBar(title, note)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(20), px(16))
    if body then body:render() end
    Gui:endContainer()
    StationFrame.endPanel()
end

return StationTabs

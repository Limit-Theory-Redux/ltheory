---@type UIPage
local Gameplay = UICore.Page {
    name = "Gameplay"
}

local ShipCreationView = require("UI.HmGui.Views.Gameplay.ShipCreation")
Gameplay:addViewToPage(ShipCreationView)
local InGameView = require("UI.HmGui.Views.Gameplay.InGame")
Gameplay:addViewToPage(InGameView)
local PausedView = require("UI.HmGui.Views.Gameplay.Paused")
Gameplay:addViewToPage(PausedView)
local DebugView = require("UI.HmGui.Views.Gameplay.Debug")
Gameplay:addViewToPage(DebugView)
-- The main menu's Settings screen, opened from the pause menu
local SettingsView = require("UI.HmGui.Views.MainMenu.Settings")
Gameplay:addViewToPage(SettingsView)
Gameplay:addViewToPage(require("UI.HmGui.Views.MainMenu.ScreenSetup"))
local SavesView = require("UI.HmGui.Views.Gameplay.Saves")
Gameplay:addViewToPage(SavesView)
local SystemMapView = require("UI.HmGui.Views.Gameplay.SystemMap")
Gameplay:addViewToPage(SystemMapView)
-- Photo mode's panel, in place of the HUD while photo mode is on
local PhotoView = require("UI.HmGui.Views.Gameplay.Photo")
Gameplay:addViewToPage(PhotoView)

function Gameplay:onInput() end
function Gameplay:onUpdate(dt) end
function Gameplay:onPageOpen() end
function Gameplay:onPageClose() end

local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")

local buildNumber = UIComponent.Container {
    -- Not over a photo
    visible = function() return not GameState.debug.metricsEnabled and not PhotoModeSystem:isActive() end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Bottom },
    padding = { 5, 5 },
    contents = {
        UIComponent.Text {
            text = "Build " .. Config.gameVersion,
            font = "Unageo-Regular",
            size = 12,
            color = Color(0.75, 0.75, 0.75, 0.75)
        }
    }
}

Gameplay:addContent(buildNumber)
Gameplay:addContent(require("UI.HmGui.Components.NextLife"))

return Gameplay

---@type UIPage
local Gameplay = UICore.Page {
    name = "Gameplay"
}

local CoreComponents = require("Modules.Core.Components")
local CursorManager = require("Input.CursorManager")
local C = require("UI.HmGui.Styles.EdgeStyle").color

local InGameView = require("UI.HmGui.Views.Gameplay.InGame")
Gameplay:addViewToPage(InGameView)
local PausedView = require("UI.HmGui.Views.Gameplay.Paused")
Gameplay:addViewToPage(PausedView)
local ControlsView = require("UI.HmGui.Views.Gameplay.Controls")
Gameplay:addViewToPage(ControlsView)
local StationView = require("UI.HmGui.Views.Gameplay.Station")
Gameplay:addViewToPage(StationView)
-- The main menu's Settings, as the pause menu's Options (its Back returns
-- to the pause menu: Meridian:openSettings)
local SettingsView = require("UI.HmGui.Views.MainMenu.Settings")
Gameplay:addViewToPage(SettingsView)

local deathTextVisible = false

---@return boolean destroyed the player's ship exists and has no health left
local function isPlayerShipDestroyed()
    local ship = Meridian.playerShip
    if not ship or not ship:isValid() then
        return false
    end
    local health = ship:get(CoreComponents.Health)
    return health ~= nil and health:isDestroyed()
end

function Gameplay:onInput() end

-- Checked every frame rather than latched: the player's ship can be replaced
-- by a new one while the page stays open.
function Gameplay:onUpdate(_dt)
    local destroyed = isPlayerShipDestroyed()
    if destroyed and not deathTextVisible then
        -- Visible and not grabbed: a locked cursor can't reach the death
        -- panel's buttons (Views/Gameplay/DeathPanel)
        CursorManager:free()
    end
    deathTextVisible = destroyed
end

function Gameplay:onPageOpen()
    deathTextVisible = false
end

function Gameplay:onPageClose() end

local buildNumber = UIComponent.Container {
    visible = function() return not GameState.debug.metricsEnabled end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Bottom },
    padding = { 5, 5 },
    contents = {
        UIComponent.Text {
            text = "Build " .. Config.gameVersion,
            font = "Roboto",
            size = 12,
            color = C.muted
        }
    }
}

Gameplay:addContent(buildNumber)

return Gameplay

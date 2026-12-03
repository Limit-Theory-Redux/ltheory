---@type UIView
local InGame = UICore.View {
    name = "In_Game",
    noDarken = true -- in-game overlay: never dim the game view
}

local HudFeeds     = require("Modules.UI.HudFeeds")
local HudElement   = require("UI.HmGui.Components.Hud.HudElement")
local HudProfile   = require("UI.HmGui.Components.Hud.HudProfile")
local TextElements = require("UI.HmGui.Components.Hud.Elements.TextElements")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- defines the speed tape and the ship panel

-- NOTE: in-game input (pause, map, camera, autopilot) is owned by
-- LimitTheoryRedux:onInput and the PlayerController; the In_Game view only
-- draws. Its HUD is HUD elements (Components/Hud/HudElement), each drawing
-- from the HUD feeds alone: everything it shows of the game comes through
-- HudFeeds, which refreshes them each frame.

-- Set by LimitTheoryRedux: the player's controller (ship and camera mode), and
-- whether the HUD is shown (hidden by the HUD toggle and in the 3D map).
---@type PlayerController|nil
InGame.player = nil
InGame.hudShown = false
-- Set by LimitTheoryRedux: the running scenario's text (Scenario.overlayLines).
---@type (fun(): string[]|nil)|nil
InGame.overlayLines = nil
-- Set by LimitTheoryRedux: the running scenario's own HUD components (Scenario.hud).
---@type UIComponent[]|nil
InGame.scenarioHud = nil

local NO_LINES = {}

--- The scenario's text this frame; filled in by onUpdate, read by its component.
local overlayLines = NO_LINES

local function hudVisible()
    return InGame.hudShown and InGame.player ~= nil
end

------------------------------------------------------------------------------
-- The HUD elements: the speed tape round the reticle, your ship's panel at the
-- bottom left, the travel drive and the autopilot's line in the middle, the
-- zone at the top left and the camera label at the top. Each shows while the
-- HUD profile's mode lists it, at the place it gives (HudProfile; hud.json).
-- Settings > HUD picks the profile's preset, and says whether your ship's
-- panel is always on or pops up on a hit, and for how long.

local elements = {
    HudElement.create("speed-tape"),
    HudElement.create("ship-panel", {
        mode = function() return GameState.ui.hudShipPanel end,
        popupTime = function() return GameState.ui.hudPopupTime end,
    }),
    HudElement.create("travel-info"),
    HudElement.create("zone-line"),
    HudElement.create("camera-label"),
}
local speedTape, shipPanel, travelInfo, zoneLine, cameraLabel = unpack(elements)

--- Sized like the rest of the HUD: to the window height, times the UI Scale setting.
local function elementScale()
    return Window:height() / 1080 * GameState.ui.hudScale
end

--- A view component for `element`: shown while the HUD is and its profile lists
--- the element, at the profile's place.
local function component(element)
    local id = element.manifest.id
    return HudElement.component(element, {
        scale = elementScale,
        visible = function() return hudVisible() and HudProfile.item(id) ~= nil end,
        place = function()
            local item = HudProfile.item(id)
            return item and HudProfile.placeOf(item)
        end,
    })
end

------------------------------------------------------------------------------

--- The player whose ship the HUD shows; nil = none. The HUD feeds follow the
--- same player.
---@param player PlayerController|nil
function InGame:setPlayer(player)
    self.player = player
    HudFeeds:setPlayer(player)
    cameraLabel:reset() -- no "camera switched" message for a new game
end

---@param shown boolean
function InGame:setHudShown(shown)
    self.hudShown = shown
end

---@param lines (fun(): string[]|nil)|nil the scenario's text, a list of lines; nil = none
function InGame:setOverlayLines(lines)
    self.overlayLines = lines
    overlayLines = NO_LINES
end

---@param components UIComponent[]|nil the scenario's own HUD components; nil = none
function InGame:setScenarioHud(components)
    self.scenarioHud = components
end

function InGame:onInput() end

-- Views get no frame time from the UI router, so the HUD keeps its own clock.
local clock, lastTime

function InGame:onUpdate()
    clock = clock or TimeStamp.Now()
    local now = clock:getElapsed()
    local dt = lastTime and math.min(0.1, now - lastTime) or 0
    lastTime = now

    if not (self.player and HudFeeds.flight) then return end -- no ship

    for _, element in ipairs(elements) do element:update(HudFeeds, dt) end
    overlayLines = self.overlayLines and self.overlayLines() or NO_LINES
end

function InGame:onViewOpen(isPageOpen)
    GameState:SetState(Enums.GameStates.InGame)
end

------------------------------------------------------------------------------
-- The scenario's text and the pause text: screen-filling containers that place
-- their text with alignment and padding, outlined like the HUD's text.

local hudScale = TextElements.textScale

-- The scenario's text (what it shows, its keys), under the zone line. A text
-- per line: Gui:text doesn't break lines.
local OVERLAY_COLOR = Color(0.85, 0.90, 1.00, 0.9)
local MAX_OVERLAY_LINES = 12 -- the Physics Test shows up to 10

local overlayTexts = {}
for i = 1, MAX_OVERLAY_LINES do
    overlayTexts[i] = UIComponent.Text {
        visible = function() return overlayLines[i] ~= nil end,
        text = function() return overlayLines[i] or "" end,
        font = "Unageo-Medium",
        size = 15,
        height = 24,
        color = OVERLAY_COLOR,
        outline = true,
    }
end

local scenarioText = UIComponent.Container {
    visible = function() return hudVisible() and #overlayLines > 0 end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
    scale = hudScale,
    padding = { 40, 80 },
    contents = overlayTexts,
}

-- Centre of the screen while the game is paused with P. (The pause menu
-- replaces this view, so it never shows there.)
local pausedText = UIComponent.Container {
    visible = function() return hudVisible() and GameState.paused end,
    scale = hudScale,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
    contents = {
        UIComponent.Text {
            text = "PAUSED",
            font = "Unageo-Semibold",
            size = 46,
            color = Color(1.0, 1.0, 1.0, 1.0),
            outline = true,
        },
    },
}

-- The running scenario's own HUD (Scenario.hud), drawn after the speed tape:
-- each of its components draws while it is visible.
local scenarioHud = {
    state = UICore.ComponentState {
        visible = function() return hudVisible() and InGame.scenarioHud ~= nil end,
    },
}
function scenarioHud:render()
    for _, c in ipairs(InGame.scenarioHud) do
        if not (c.state.visible and not c.state.visible()) then
            c:render()
        end
    end
end

InGame:addContent(component(speedTape))
InGame:addContent(component(shipPanel))
InGame:addContent(scenarioHud)
InGame:addContent(component(travelInfo))
InGame:addContent(component(zoneLine))
InGame:addContent(scenarioText)
InGame:addContent(component(cameraLabel))
InGame:addContent(pausedText)

return InGame

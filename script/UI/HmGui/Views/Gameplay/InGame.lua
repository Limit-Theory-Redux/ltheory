---@type UIView
local InGame = UICore.View {
    name = "In_Game",
    noDarken = true -- in-game overlay: never dim the game view
}

local HudFeeds     = require("Modules.UI.HudFeeds")
local HudElement   = require("UI.HmGui.Components.Hud.HudElement")
local HudModeRules = require("UI.HmGui.Components.Hud.HudModeRules")
local HudModeSwitcher = require("UI.HmGui.Components.Hud.HudModeSwitcher")
local HudProfile   = require("UI.HmGui.Components.Hud.HudProfile")
local TextElements = require("UI.HmGui.Components.Hud.Elements.TextElements")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- defines the speed tape and the ship panel

-- NOTE: in-game input (pause, map, camera, autopilot) is owned by
-- LimitTheoryRedux:onInput and the PlayerController; the In_Game view reads
-- only the HUD's own key, the quick switcher's. Its HUD is HUD elements
-- (Components/Hud/HudElement), each drawing from the HUD feeds alone:
-- everything it shows of the game comes through HudFeeds, which refreshes
-- them each frame.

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
-- zone at the top left and the camera label at the top. Each shows as the HUD
-- profile's mode says (always, as a popup or hidden; HudProfile, hud.json), at
-- the place and opacity it gives. Settings > HUD picks the profile's preset,
-- when each element shows, and the popup time.

local elements = {
    HudElement.create("speed-tape"),
    HudElement.create("ship-panel"),
    HudElement.create("travel-info"),
    HudElement.create("zone-line"),
    HudElement.create("camera-label"),
}
local speedTape, shipPanel, travelInfo, zoneLine, cameraLabel = unpack(elements)

--- Sized like the rest of the HUD: to the window height, times the UI Scale setting.
local function elementScale()
    return Window:height() / 1080 * GameState.ui.hudScale
end

--- A view component for `element`: shown while the HUD is, as much as the
--- element shows, at the profile's place and opacity.
local function component(element)
    local id = element.manifest.id
    return HudElement.component(element, {
        scale = elementScale,
        visible = hudVisible,
        opacity = function() return HudProfile.opacity(id) end,
        place = function()
            local item = HudProfile.item(id)
            return item and HudProfile.placeOf(item)
        end,
    })
end

-- The profile's rules, which switch the HUD's modes (HudModeRules), and the
-- quick switcher: hold H for a wheel of the modes, tap it for the mode before
-- (HudModeSwitcher). Picks on the switcher go through the rules.
local rules = HudModeRules.new()
local switcher = HudModeSwitcher.new { scale = elementScale, visible = hudVisible, rules = rules }

------------------------------------------------------------------------------

--- The player whose ship the HUD shows; nil = none. The HUD feeds follow the
--- same player.
---@param player PlayerController|nil
function InGame:setPlayer(player)
    self.player = player
    HudFeeds:setPlayer(player)
    cameraLabel:reset() -- no "camera switched" message for a new game
    rules:reset()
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

--- The quick switcher's key, while the HUD shows and the player flies (not in
--- a map, not while the game blocks the player's input).
function InGame:onInput()
    if hudVisible() and HudFeeds.flight and not self.player.inputBlocked then
        switcher:input()
    else
        switcher:cancel()
    end
end

-- Views get no frame time from the UI router, so the HUD keeps its own clock.
-- Popups follow the feeds' clock (`HudFeeds.time`), which their news is on.
local clock, lastTime, lastFeedTime

function InGame:onUpdate()
    clock = clock or TimeStamp.Now()
    local now = clock:getElapsed()
    local dt = lastTime and math.min(0.1, now - lastTime) or 0
    lastTime = now
    local feedDt = lastFeedTime and math.max(0, math.min(0.1, HudFeeds.time - lastFeedTime)) or 0
    lastFeedTime = HudFeeds.time

    if not (self.player and HudFeeds.flight) then return end -- no ship

    if rules:update(HudFeeds) then switcher:showName(HudProfile.modeInUse()) end
    local popupTime = GameState.ui.hudPopupTime
    for _, element in ipairs(elements) do
        element:update(HudFeeds, dt)
        HudElement.presence(element, HudProfile.show(element.manifest.id), HudFeeds, popupTime, feedDt)
    end
    overlayLines = self.overlayLines and self.overlayLines() or NO_LINES
end

function InGame:onViewOpen(isPageOpen)
    GameState:SetState(Enums.GameStates.InGame)
end

--- Leaving the view (for the pause menu, say) forgets a held switcher key, so
--- letting go of it elsewhere isn't a tap.
function InGame:onViewClose(isPageClose)
    switcher:cancel()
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
InGame:addContent(switcher)

return InGame

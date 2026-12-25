---@type UIView
local InGame = UICore.View {
    name = "In_Game",
    noDarken = true -- in-game overlay: never dim the game view
}

local HudFeeds            = require("Modules.UI.HudFeeds")
local HudElement          = require("UI.HmGui.Components.Hud.HudElement")
local HudModHost          = require("UI.HmGui.Components.Hud.HudModHost")
local HudModeRules        = require("UI.HmGui.Components.Hud.HudModeRules")
local HudModeSwitcher     = require("UI.HmGui.Components.Hud.HudModeSwitcher")
local FleetOrderWheel     = require("UI.HmGui.Components.Hud.FleetOrderWheel")
local FleetGroupKeys      = require("Modules.Player.Managers.FleetGroupKeys")
local HudProfile          = require("UI.HmGui.Components.Hud.HudProfile")
local TextElements        = require("UI.HmGui.Components.Hud.Elements.TextElements")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local PlayerSalvageSystem = require("Modules.Player.Systems.PlayerSalvageSystem")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Economy = require("Modules.Economy.Components")
local DockedScreen        = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
local StationMenu         = require("UI.HmGui.Views.Gameplay.Docked.StationMenu")
local StationViewSystem   = require("Modules.Cameras.Systems.StationViewSystem")
require("UI.HmGui.Components.Hud.Elements.FlightElements") -- defines the speed tape and the ship panel

-- NOTE: in-game input (pause, map, camera, autopilot) is owned by
-- LimitTheoryRedux:onInput and the PlayerController; the In_Game view reads
-- only the HUD's own key, the quick switcher's. Its flight HUD is HUD elements
-- (Components/Hud/HudElement), each drawing from the HUD feeds alone, which
-- HudFeeds refreshes each frame; the docking line and the docked screens come
-- from PlayerDockingSystem (the line falls back to PlayerSalvageSystem's),
-- notices from `InGame:notice` (while docked they show in the docked screens' top strip).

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

--- The docking line this frame (the dock prompt, or the docking's phase; else
--- the salvage prompt near a wreck, or what the salvage laser cuts; else the
--- mining prompt), and whether the ship is docked: the docked station screens
--- replace the flight HUD.
local dockText, docked = "", false

--- A passing notice (`InGame:notice`) and how much it shows, 0 to 1.
local noticeText, noticeAlpha = "", 0

-- The keys the docking line names (the Dock, Undock, Salvage and Mine bindings' keyboard keys).
local DOCK_KEY, UNDOCK_KEY, SALVAGE_KEY, MINE_KEY = "F", "J", "V", "R"

local function updateDocking()
    -- The dock prompt or the docking, the salvage, and the mining prompt, in that order; while the
    -- mining laser is on, the mining panel says what it does (MiningRenderSystem).
    local ship = PlayerManager:getShip()
    local mining = PlayerMining:status(ship, MINE_KEY)
    local laserOn = ship and ship:get(Economy.Mining) ~= nil
    dockText = PlayerDockingSystem:status(DOCK_KEY, UNDOCK_KEY)
    if dockText == "" then dockText = PlayerSalvageSystem:status(SALVAGE_KEY) end
    if dockText == "" and not laserOn then dockText = mining end
    docked = PlayerDockingSystem:isDocked()
    DockedScreen.update(docked and PlayerDockingSystem:station() or nil)
end

local function hudVisible()
    return InGame.hudShown and InGame.player ~= nil
end

--- The flight HUD: shown with the HUD, except while docked, where the docked screens fill the window or
--- the station's menu stands beside it, and while the station view's camera glides there and back.
local function flightHudVisible()
    return hudVisible() and not docked and not StationViewSystem:isActive()
end

--- Your ship's panel: with the flight HUD, and with the docked screens.
local function shipPanelVisible()
    return flightHudVisible() or (hudVisible() and docked and DockedScreen.isOpen())
end

------------------------------------------------------------------------------
-- The HUD elements: the speed tape round the reticle, your ship's panel at the
-- bottom left, the travel drive's bar under your ship, the autopilot's line at
-- the top centre, the zone at the top left, the camera label at the top, the aiming reticle
-- (the flight's cursor, the gun pip, the target and its leads), a star's heat,
-- the weapons' capacitor right of the reticle, the missile warning under it and
-- the weapon groups left of the radar. Each is a component of this view, shown
-- with the flight HUD; the HUD profile's mode sets when it shows (always, as a
-- popup or hidden), its place and its opacity (HudProfile.keep, hud.toml).
-- Settings > HUD picks the profile's preset, when each element shows, and the
-- popup time.

local elementScale = HudElement.scale

-- The speed tape reads the player's ship, so it shows only while the camera is on that ship (the
-- view feed's onShip): not a station or another ship the orbit camera was pointed at.
local function speedTapeVisible()
    if not flightHudVisible() then return false end
    local view = HudFeeds.view
    return view ~= nil and view.onShip
end

-- When an element may show, when not with the flight HUD: your ship's panel shows with the docked screens too.
local VISIBLE = { ["speed-tape"] = speedTapeVisible, ["ship-panel"] = shipPanelVisible }

local elements = {}
for i, id in ipairs({ "speed-tape", "ship-panel", "travel-drive", "travel-info", "zone-line", "camera-label",
    "aim-reticle", "heat-warning", "fleet-strip", "capacitor", "missile-warning", "weapon-groups" }) do
    elements[i] = HudElement.create(id, { scale = elementScale, visible = VISIBLE[id] or flightHudVisible })
end
local speedTape, shipPanel, travelDrive, travelInfo, zoneLine, cameraLabel, aimReticle, heatWarning, fleetStrip,
    capacitor, missileWarning, weaponGroups = unpack(elements)
-- The sensor's elements, with the flight HUD while the sensor feed is filled: the radar, the target
-- panel and what marks contacts in your view (UIComponent.SensorHud)
local sensorHud = UIComponent.SensorHud { scale = elementScale, visible = flightHudVisible }
-- The mods' elements that are on (HudMods), with the flight HUD
local modElements = HudModHost.new { scale = elementScale, visible = flightHudVisible }

-- The profile's rules, which switch the HUD's modes (HudModeRules), and the
-- quick switcher: hold X for a wheel of the modes, tap it for the mode before
-- (HudModeSwitcher). Picks on the switcher go through the rules.
local rules = HudModeRules.new()
local switcher = HudModeSwitcher.new { scale = elementScale, visible = flightHudVisible, rules = rules }
-- The fleet's order wheel: hold a group's digit (FleetGroupKeys), which opens, steers and closes it.
local fleetWheel = FleetOrderWheel.new { scale = elementScale, visible = flightHudVisible }
FleetGroupKeys:setWheel(fleetWheel)

------------------------------------------------------------------------------

--- The player whose ship the HUD shows; nil = none. The HUD feeds follow the
--- same player.
---@param player PlayerController|nil
function InGame:setPlayer(player)
    self.player = player
    HudFeeds:setPlayer(player)
    cameraLabel:reset() -- no "camera switched" message for a new game
    rules:reset()
    -- The radar compact, and no focus key until a scenario names one
    sensorHud:setFocused(false)
    sensorHud:setFocusKey(nil)
end

---The sensor's HUD (UIComponent.SensorHud), for a scenario with keys of its own for it: one that
---focuses the radar (`toggleFocus`) names its key for the radar's button (`setFocusKey`).
---@return UIComponentSensorHud
function InGame:sensorHud()
    return sensorHud
end

-- How long a notice shows at full strength, and how long it fades.
local NOTICE_HOLD, NOTICE_FADE = 2.5, 1.0
local noticeLeft = 0

---Shows a short line (a save written, a load that failed) under the camera line for a few seconds;
---while docked, where a screen's title is, as a message in the docked screens' top strip (or by the
---station's menu).
---@param text string
function InGame:notice(text)
    if docked then return DockedScreen.notify(text) end
    noticeText = text
    noticeLeft = NOTICE_HOLD + NOTICE_FADE
end

---Shows a notice (`notice`) formatted from `format` and its arguments.
---@param format string
function InGame:noticef(format, ...)
    self:notice(string.format(format, ...))
end

---@param shown boolean
function InGame:setHudShown(shown)
    self.hudShown = shown
end

-- The overlay text's place on screen, roughly: from the window's top-left corner, as wide as its
-- longest line (in average glyph widths) and as tall as its lines under the zone line.
local OVERLAY_TOP_PX, OVERLAY_LINE_PX, OVERLAY_GLYPH_PX, OVERLAY_LEFT_PX = 60, 24, 8.5, 40

---Where the scenario's overlay text covers the screen, for what draws over the HUD to keep clear of
---(world labels); nil while none shows.
---@return { x: number, y: number, w: number, h: number }|nil
function InGame:overlayRect()
    local lines = overlayLines
    if not lines or #lines == 0 then return nil end
    local longest = 0
    for _, line in ipairs(lines) do longest = math.max(longest, #line) end
    return { x = 0, y = 0, w = OVERLAY_LEFT_PX + longest * OVERLAY_GLYPH_PX,
        h = OVERLAY_TOP_PX + #lines * OVERLAY_LINE_PX }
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

--- The quick switcher's key, while the flight HUD shows and the player flies
--- (not in a map, not docked, not while the game blocks the player's input).
function InGame:onInput()
    if flightHudVisible() and HudFeeds.flight and not self.player.inputBlocked then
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

    -- No ship. HudFeeds:update fills flight, navigation and view together, so flight stands for all three.
    if not (self.player and HudFeeds.flight) then return end

    if rules:update(HudFeeds) then switcher:showName(HudProfile.modeInUse()) end
    HudProfile.keep(elements)
    local popupTime = GameState.ui.hudPopupTime
    for _, element in ipairs(elements) do
        element:update(HudFeeds, dt)
        HudElement.presence(element, element.state.show(), HudFeeds, popupTime, feedDt)
    end
    sensorHud:update(HudFeeds.sensor, dt)
    modElements:update(HudFeeds, dt, popupTime, feedDt)
    overlayLines = self.overlayLines and self.overlayLines() or NO_LINES
    updateDocking()
    noticeLeft = math.max(0, noticeLeft - dt)
    noticeAlpha = math.min(1, noticeLeft / NOTICE_FADE)
    if noticeLeft == 0 then noticeText = "" end
end

function InGame:onViewOpen(isPageOpen)
    GameState:SetState(Enums.GameStates.InGame)
end

--- Leaving the view (for the pause menu, say) forgets a held switcher key, so
--- letting go of it elsewhere isn't a tap.
function InGame:onViewClose(isPageClose)
    switcher:cancel()
    FleetGroupKeys:cancelWheel()
end

------------------------------------------------------------------------------
-- The scenario's text, the docking line, notices, the saving line and the
-- pause text: screen-filling containers that place their text with alignment
-- and padding, outlined like the HUD's text.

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
    visible = function() return flightHudVisible() and #overlayLines > 0 end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
    scale = hudScale,
    padding = { 40, 80 },
    contents = overlayTexts,
}

-- The docking line, low in the middle: the dock prompt near a station, or the docking's phase; else
-- the salvage prompt near a wreck, or what the salvage laser cuts.
local DOCK_COLOR = Color(0.51, 0.92, 1.00, 1.0) -- the autopilot line's colour
local dockLine = UIComponent.Container {
    visible = function() return flightHudVisible() and dockText ~= "" end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Bottom },
    scale = hudScale,
    padding = { 0, 150 },
    contents = {
        UIComponent.Text {
            text = function() return dockText end,
            font = "Unageo-Medium",
            size = 24,
            color = DOCK_COLOR,
            outline = true,
        },
    },
}

-- A passing notice (a save written, a load that failed), high in the middle.
local noticeLabel = UIComponent.Container {
    visible = function() return hudVisible() and noticeText ~= "" end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    padding = { 0, 60 },
    contents = {
        UIComponent.Text {
            text = function() return noticeText end,
            font = "Unageo-Medium",
            size = 20,
            color = function() return Color(0.80, 0.97, 0.85, noticeAlpha) end,
            outline = true,
        },
    },
}

-- The realms hunting the player and their bounties ("Wanted by ... (4,200)", `LawSystem.notice`), high
-- on the left, while it lasts.
local LawSystem = require("Modules.Factions.Systems.LawSystem")
local wantedLabel = UIComponent.Container {
    visible = function() return flightHudVisible() and LawSystem.notice ~= nil end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    padding = { 0, 96 },
    contents = {
        UIComponent.Text {
            text = function() return LawSystem.notice or "" end,
            font = "Unageo-Medium",
            size = 18,
            color = Color(1.0, 0.42, 0.36, 1.0),
            outline = true,
        },
    },
}

-- While a save is under way (`SaveGame.saving`): what it does and how far it is. The world holds
-- still while it is captured, then the game runs on while the file is written.
local SaveGame = require("Core.Save.SaveGame")
local savingLabel = UIComponent.Container {
    visible = function() return hudVisible() and SaveGame.saving ~= nil and not SaveGame.saving.done end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Right, AlignVertical.Top },
    scale = hudScale,
    padding = { 40, 30 },
    contents = {
        UIComponent.Text {
            text = function()
                local job = SaveGame.saving
                if not job then return "" end
                if job.holding then
                    return format("Saving %d%%  -  please don't close the game", math.floor(job.fraction * 100 + 0.5))
                end
                return "Writing the save  -  please don't close the game"
            end,
            font = "Unageo-Medium",
            size = 18,
            color = Color(1.0, 0.86, 0.45, 1.0),
            outline = true,
        },
    },
}

-- The docked station screens, over the whole window while docked, or the station's menu in the station
-- view (Views/Gameplay/Docked).
local dockedScreens = UIComponent.RawInput {
    fn = function()
        if not (hudVisible() and docked) then return end
        if DockedScreen.isOpen() then DockedScreen.draw() else StationMenu.draw() end
    end,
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

InGame:addContent(aimReticle)
InGame:addContent(speedTape)
InGame:addContent(capacitor)
InGame:addContent(weaponGroups)
InGame:addContent(shipPanel)
InGame:addContent(sensorHud)
InGame:addContent(scenarioHud)
InGame:addContent(dockLine)
InGame:addContent(travelDrive)
InGame:addContent(travelInfo)
InGame:addContent(zoneLine)
InGame:addContent(scenarioText)
InGame:addContent(cameraLabel)
InGame:addContent(heatWarning)
InGame:addContent(missileWarning)
InGame:addContent(fleetStrip)
InGame:addContent(modElements)
InGame:addContent(dockedScreens)
InGame:addContent(noticeLabel)
InGame:addContent(savingLabel)
InGame:addContent(wantedLabel)
InGame:addContent(pausedText)
InGame:addContent(switcher)
InGame:addContent(fleetWheel)

return InGame

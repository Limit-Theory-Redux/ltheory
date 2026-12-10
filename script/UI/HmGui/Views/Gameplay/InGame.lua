---@type UIView
local InGame = UICore.View {
    name = "In_Game",
    noDarken = true -- in-game overlay: never dim the game view
}

local HudFeeds            = require("Modules.UI.HudFeeds")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local PlayerSalvageSystem = require("Modules.Player.Systems.PlayerSalvageSystem")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Economy = require("Modules.Economy.Components")
local DockedScreen        = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
local ControlsHelp        = require("Input.ControlsHelp")
local ShipActions         = require("Input.ActionBindings.ShipActions")

-- NOTE: in-game input (pause, map, camera, autopilot) is owned by
-- LimitTheoryRedux:onInput and the PlayerController; the In_Game view only
-- draws. The flight HUD draws from the HUD feeds alone, which HudFeeds
-- refreshes each frame; the docking line and the docked screens come from
-- PlayerDockingSystem.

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
local NO_AUTOPILOT = { title = "", distance = "", eta = "", next = "", hint = "" }

--- What the HUD shows this frame; filled in by onUpdate, read by the components.
local hud = {
    driveText = "", driveAlpha = 0,
    throttleText = "", throttleAlpha = 0, -- the travel drive's throttle, under its text while it runs
    autopilot = NO_AUTOPILOT, -- the readouts of the autopilot's line
    zoneText = "",
    overlayLines = NO_LINES,
    cameraText = "", cameraAlpha = 0,
    noticeText = "", noticeAlpha = 0, -- a passing notice (`InGame:notice`), under the camera line
    dockText = "", -- the dock prompt, or the docking's phase; else the salvage prompt or what it cuts
    docked = false, -- docked: the docked station screens replace the flight HUD
}

-- The keys the docking line names (the Dock, Undock, Salvage and Mine bindings' keyboard keys).
local DOCK_KEY, UNDOCK_KEY, SALVAGE_KEY, MINE_KEY = "F", "J", "V", "R"

local function updateDocking()
    -- The dock prompt or the docking, the salvage, and the mining prompt, in that order; while the
    -- mining laser is on, the mining panel says what it does (MiningRenderSystem).
    local ship = PlayerManager:getShip()
    local mining = PlayerMining:status(ship, MINE_KEY)
    local laserOn = ship and ship:get(Economy.Mining) ~= nil
    hud.dockText = PlayerDockingSystem:status(DOCK_KEY, UNDOCK_KEY)
    if hud.dockText == "" then hud.dockText = PlayerSalvageSystem:status(SALVAGE_KEY) end
    if hud.dockText == "" and not laserOn then hud.dockText = mining end
    hud.docked = PlayerDockingSystem:isDocked()
    DockedScreen.update(hud.docked and PlayerDockingSystem:station() or nil)
end

local function hudVisible()
    return InGame.hudShown and InGame.player ~= nil
end

--- The flight HUD: shown with the HUD, except while docked, where the docked screens fill the window.
local function flightHudVisible()
    return hudVisible() and not hud.docked
end

------------------------------------------------------------------------------
-- Speed tape, curved around the reticle on its left (Components/Hud/SpeedTape),
-- drawn from the flight feed.

-- Sized like the rest of the HUD: to the window height, times the UI Scale setting.
-- It reads the player's ship, so it shows only while the camera is on that ship (the view feed's
-- onShip): not a station or another ship the orbit camera was pointed at.
local function speedTapeVisible()
    if not flightHudVisible() then return false end
    local view = HudFeeds.view
    return view ~= nil and view.onShip
end

local speedTape = UIComponent.SpeedTape {
    visible = speedTapeVisible,
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
}

------------------------------------------------------------------------------
-- Your ship's panel at the bottom left (Components/Hud/ShipPanel): its
-- hologram, shield and hull, from the ship feed. Settings > HUD says whether it
-- is always on or pops up on a hit, and for how long.

local shipPanel = UIComponent.ShipPanel {
    visible = hudVisible,
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
    mode = function() return GameState.ui.hudShipPanel end,
    popupTime = function() return GameState.ui.hudPopupTime end,
}

------------------------------------------------------------------------------
-- Travel drive text: blinks while charging (faster as it nears 100%), steady
-- while active, fades out when the drive stops.

local BLINK_HZ_START, BLINK_HZ_FULL = 1.0, 4.0
local DRIVE_FADE_TIME = 0.5 -- seconds

local blinkPhase, driveFadeLeft = 0, 0
-- After the player changes the throttle its line shows bright this long, then dims.
local THROTTLE_BRIGHT_S = 2.0

---The throttle's line: its share, the speed it gives here and the key that sets it; bright for a
---moment after a change. Not while the autopilot flies: its flight sets the drive's speed itself.
---@param nav HudNavigationFeed
---@param flight HudFlightFeed
local function updateThrottle(nav, flight)
    local state = nav.driveState
    if not (state == "charging" or state == "active") or nav.autopilot then
        hud.throttleText, hud.throttleAlpha = "", 0
        return
    end
    hud.throttleText = string.format("DRIVE SPEED %d%%   ·   UP TO %s/s   ·   %s",
        math.floor(nav.driveThrottle * 100 + 0.5), UniverseScaleConfig:formatDistance(flight.travelSpeed),
        ControlsHelp.keysOf(ShipActions.DriveSpeed):upper())
    local since = Engine:getTime() - nav.throttleChangedAt
    hud.throttleAlpha = since < THROTTLE_BRIGHT_S and 1 or 0.75
end

---@param nav HudNavigationFeed
local function updateDrive(nav, dt)
    local state = nav.driveState
    if state == "charging" then
        local progress = nav.driveCharge
        blinkPhase = (blinkPhase + dt * (BLINK_HZ_START + (BLINK_HZ_FULL - BLINK_HZ_START) * progress)) % 1
        hud.driveText = string.format("TRAVEL DRIVE CHARGING  %d%%", math.floor(progress * 100))
        hud.driveAlpha = 0.35 + 0.65 * (0.5 + 0.5 * math.cos(blinkPhase * 2 * math.pi))
        driveFadeLeft = 0
    elseif state == "active" then
        hud.driveText = "TRAVEL DRIVE ACTIVE"
        hud.driveAlpha = 1
        driveFadeLeft = DRIVE_FADE_TIME
    elseif driveFadeLeft > 0 then -- just left travel mode
        driveFadeLeft = math.max(0, driveFadeLeft - dt)
        hud.driveText = "TRAVEL DRIVE ACTIVE"
        hud.driveAlpha = driveFadeLeft / DRIVE_FADE_TIME
    else
        hud.driveText = ""
        hud.driveAlpha = 0
    end
end

------------------------------------------------------------------------------
-- Autopilot status, above the travel drive text.

--- "PlanetEntity(41)" -> "Planet", "SpaceStationEntity(3)" -> "Space station".
local function targetName(name)
    if name == "Position" then return "Selected point" end
    local base = name:match("^(%a-)Entity")
    if not base then return name end
    local words = base:gsub("(%l)(%u)", "%1 %2")
    return (words:sub(1, 1) .. words:sub(2):lower())
end

-- The readouts change every frame, so they are taken a few times a second: digits that flicker can't
-- be read. Each readout has a column of its own with a fixed width (`AUTOPILOT_COLUMNS`), so a value
-- that changes its length moves nothing else.
local READOUT_PERIOD_S = 0.25

local readoutLeft, readoutActive = 0, false

---@param nav HudNavigationFeed
local function updateAutopilot(nav, dt)
    if not nav.autopilot then
        hud.autopilot, readoutActive = NO_AUTOPILOT, false
        return
    end
    readoutLeft = readoutLeft - dt
    if readoutActive and readoutLeft > 0 then return end
    readoutActive, readoutLeft = true, READOUT_PERIOD_S

    local reading = {
        title = "AUTOPILOT  ›  " .. targetName(nav.autopilotTarget),
        distance = "", eta = "", next = "", hint = "N to cancel",
    }
    if nav.autopilotPlanning then
        reading.eta = "planning…"
    elseif nav.autopilotEta > 0 then
        reading.eta = "·  ETA " .. UniverseScaleConfig:formatDuration(nav.autopilotEta)
    end
    -- To the target's centre (or the target point), not to the stop short of it.
    if nav.autopilotDistance then
        reading.distance = "·  " .. UniverseScaleConfig:formatDistance(nav.autopilotDistance)
    end
    -- The next waypoint, when the plan has corners left: how far it is and how many are to go.
    if nav.autopilotNext then
        reading.next = string.format("·  next %s  ·  %d to go",
            UniverseScaleConfig:formatDistance(nav.autopilotNext), nav.autopilotToGo)
    end
    hud.autopilot = reading
end

------------------------------------------------------------------------------
-- Zone and travel-drive cap, top left (below where System / Location will go
-- once systems and bodies have names).

--- 2005 -> "2,005"
local function thousands(n)
    local s = tostring(math.floor(n + 0.5))
    local grouped = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (grouped:gsub("^,", ""))
end

---@param nav HudNavigationFeed
local function updateZone(nav)
    hud.zoneText = string.format("Zone: %s  ·  Travel cap ×%s",
        Enums.GravityWellZoneNames[nav.zoneType], thousands(nav.travelCap))
end

------------------------------------------------------------------------------
-- Camera mode: a label in the cameras that don't fly the ship (orbit, free),
-- and a short message on every camera switch.

local CAMERA_NAMES = { FirstPerson = "First person", Chase = "Chase", Orbit = "Orbit", Free = "Free", RTS = "RTS" }
local SWITCH_MESSAGE_TIME, SWITCH_FADE_TIME = 2.0, 0.5 -- seconds

local lastCameraMode, switchMessageLeft = nil, 0

---@param view HudViewFeed
local function updateCamera(view, dt)
    local mode = view.cameraMode
    if lastCameraMode ~= nil and mode ~= lastCameraMode then
        switchMessageLeft = SWITCH_MESSAGE_TIME
    end
    lastCameraMode = mode

    local name = CAMERA_NAMES[view.cameraName] or view.cameraName
    if not view.piloting then
        hud.cameraText = string.format("%s CAMERA  ·  ship not controlled  ·  C to switch", name:upper())
        hud.cameraAlpha = 1
    elseif switchMessageLeft > 0 then
        switchMessageLeft = math.max(0, switchMessageLeft - dt)
        hud.cameraText = name .. " camera"
        hud.cameraAlpha = math.min(1, switchMessageLeft / SWITCH_FADE_TIME)
    else
        hud.cameraText = ""
        hud.cameraAlpha = 0
    end
end

------------------------------------------------------------------------------

--- The player whose ship the HUD shows; nil = none. The HUD feeds follow the
--- same player.
---@param player PlayerController|nil
function InGame:setPlayer(player)
    self.player = player
    HudFeeds:setPlayer(player)
    lastCameraMode, switchMessageLeft = nil, 0 -- no "camera switched" message for a new game
end

-- How long a notice shows at full strength, and how long it fades.
local NOTICE_HOLD, NOTICE_FADE = 2.5, 1.0
local noticeLeft = 0

---Shows a short line (a save written, a load that failed) under the camera line for a few seconds.
---@param text string
function InGame:notice(text)
    hud.noticeText = text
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
    local lines = hud.overlayLines
    if not lines or #lines == 0 then return nil end
    local longest = 0
    for _, line in ipairs(lines) do longest = math.max(longest, #line) end
    return { x = 0, y = 0, w = OVERLAY_LEFT_PX + longest * OVERLAY_GLYPH_PX,
        h = OVERLAY_TOP_PX + #lines * OVERLAY_LINE_PX }
end

---@param overlayLines (fun(): string[]|nil)|nil the scenario's text, a list of lines; nil = none
function InGame:setOverlayLines(overlayLines)
    self.overlayLines = overlayLines
    hud.overlayLines = NO_LINES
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

    -- No ship. HudFeeds:update fills flight, navigation and view together, so flight stands for all three.
    if not (self.player and HudFeeds.flight) then return end

    speedTape:update(HudFeeds.flight, dt)
    if HudFeeds.ship then
        shipPanel:update(HudFeeds.ship, dt)
    else
        shipPanel:update(nil) -- no time passes for the panel while it has nothing to show
    end
    updateDrive(HudFeeds.navigation, dt)
    updateThrottle(HudFeeds.navigation, HudFeeds.flight)
    updateAutopilot(HudFeeds.navigation, dt)
    updateZone(HudFeeds.navigation)
    hud.overlayLines = self.overlayLines and self.overlayLines() or NO_LINES
    updateCamera(HudFeeds.view, dt)
    updateDocking()
    noticeLeft = math.max(0, noticeLeft - dt)
    hud.noticeAlpha = math.min(1, noticeLeft / NOTICE_FADE)
    if noticeLeft == 0 then hud.noticeText = "" end
end

function InGame:onViewOpen(isPageOpen)
    GameState:SetState(Enums.GameStates.InGame)
end

------------------------------------------------------------------------------
-- Components. Each is a screen-filling container (a UIComponent.Container
-- fills its parent by default) that places its text with alignment and
-- padding. Every text here is outlined (a halo, plus a 1 px outline from 24 px),
-- so it stays readable in front of a sun or a bright nebula. (The speed tape
-- places its own texts, outlined the same way.)

--- The HUD's UI scale (each container's `scale`): its sizes are for a 1080p
--- window and grow and shrink with the window height, within 0.7 and 1.3,
--- times the player's UI Scale setting (Settings > Interface, 100 % by default).
local function hudScale()
    return math.max(0.7, math.min(1.3, Window:height() / 1080)) * GameState.ui.hudScale
end

local AUTOPILOT_COLOR = Color(0.51, 0.92, 1.00, 1.0)
local ZONE_COLOR = Color(0.35, 0.70, 1.00, 1.0)

-- The autopilot line: one column per readout, each as wide as its longest text (HUD pixels, at size 24).
local AUTOPILOT_COLUMNS = {
    { field = "title", width = 330 },
    { field = "distance", width = 150 },
    { field = "eta", width = 190 },
    { field = "next", width = 330 },
    { field = "hint", width = 130 },
}
local AUTOPILOT_LINE_HEIGHT = 34

local autopilotColumns = {}
for i, column in ipairs(AUTOPILOT_COLUMNS) do
    autopilotColumns[i] = UIComponent.Text {
        text = function() return hud.autopilot[column.field] end,
        font = "Unageo-Medium",
        size = 24,
        width = column.width,
        height = AUTOPILOT_LINE_HEIGHT,
        align = { AlignHorizontal.Left, AlignVertical.Default },
        color = AUTOPILOT_COLOR,
        outline = true,
    }
end

local autopilotRow = UIComponent.Container {
    width = "fit",
    height = AUTOPILOT_LINE_HEIGHT,
    layoutType = GuiLayoutType.Horizontal,
    contents = autopilotColumns,
}

-- Centre, slightly above: autopilot status over the travel drive text. The
-- autopilot line keeps a fixed height, so the drive text never moves.
local travelBlock = UIComponent.Container {
    visible = flightHudVisible,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    -- 30 % of the window height down to the drive text (padding is in HUD pixels)
    padding = function() return { 0, Window:height() * 0.30 / hudScale() - 34 - 28 } end,
    contents = {
        autopilotRow,
        UIComponent.Text {
            visible = function() return hud.driveText ~= "" end,
            text = function() return hud.driveText end,
            font = "Unageo-Semibold",
            size = 46,
            color = function() return Color(1.0, 1.0, 1.0, hud.driveAlpha) end,
            outline = true,
        },
        UIComponent.Text {
            visible = function() return hud.throttleText ~= "" end,
            text = function() return hud.throttleText end,
            font = "Unageo-Medium",
            size = 18,
            color = function() return Color(0.62, 0.9, 1.0, hud.throttleAlpha) end,
            outline = true,
        },
    },
}

local zoneLine = UIComponent.Container {
    visible = flightHudVisible,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
    scale = hudScale,
    padding = { 40, 30 },
    contents = {
        UIComponent.Text {
            text = function() return hud.zoneText end,
            font = "UbuntuBold",
            size = 18,
            color = ZONE_COLOR,
            outline = true,
        },
    },
}

-- The scenario's text (what it shows, its keys), under the zone line. A text
-- per line: Gui:text doesn't break lines.
local OVERLAY_COLOR = Color(0.85, 0.90, 1.00, 0.9)
local MAX_OVERLAY_LINES = 12 -- the Physics Test shows up to 10

local overlayTexts = {}
for i = 1, MAX_OVERLAY_LINES do
    overlayTexts[i] = UIComponent.Text {
        visible = function() return hud.overlayLines[i] ~= nil end,
        text = function() return hud.overlayLines[i] or "" end,
        font = "Unageo-Medium",
        size = 15,
        height = 24,
        color = OVERLAY_COLOR,
        outline = true,
    }
end

local scenarioText = UIComponent.Container {
    visible = function() return flightHudVisible() and #hud.overlayLines > 0 end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
    scale = hudScale,
    padding = { 40, 80 },
    contents = overlayTexts,
}

local cameraLabel = UIComponent.Container {
    visible = function() return flightHudVisible() and hud.cameraText ~= "" end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    padding = { 0, 30 },
    contents = {
        UIComponent.Text {
            text = function() return hud.cameraText end,
            font = "Unageo-Medium",
            size = 20,
            color = function() return Color(0.80, 0.88, 0.97, hud.cameraAlpha) end,
            outline = true,
        },
    },
}

local noticeLabel = UIComponent.Container {
    visible = function() return hudVisible() and hud.noticeText ~= "" end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    padding = { 0, 60 },
    contents = {
        UIComponent.Text {
            text = function() return hud.noticeText end,
            font = "Unageo-Medium",
            size = 20,
            color = function() return Color(0.80, 0.97, 0.85, hud.noticeAlpha) end,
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

-- The docking line, low in the middle: the dock prompt near a station, or the docking's phase; else
-- the salvage prompt near a wreck, or what the salvage laser cuts.
local dockLine = UIComponent.Container {
    visible = function() return flightHudVisible() and hud.dockText ~= "" end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Bottom },
    scale = hudScale,
    padding = { 0, 150 },
    contents = {
        UIComponent.Text {
            text = function() return hud.dockText end,
            font = "Unageo-Medium",
            size = 24,
            color = AUTOPILOT_COLOR,
            outline = true,
        },
    },
}

-- The docked station screens, over the whole window while docked (Views/Gameplay/Docked).
local dockedScreens = UIComponent.RawInput {
    fn = function()
        if hudVisible() and hud.docked then DockedScreen.draw() end
    end,
}

-- The running scenario's own HUD (Scenario.hud), drawn after the speed tape:
-- each of its components draws while it is visible.
local scenarioHud = {
    state = UICore.ComponentState {
        visible = function() return hudVisible() and InGame.scenarioHud ~= nil end,
    },
}
function scenarioHud:render()
    for _, component in ipairs(InGame.scenarioHud) do
        if not (component.state.visible and not component.state.visible()) then
            component:render()
        end
    end
end

InGame:addContent(speedTape)
InGame:addContent(shipPanel)
InGame:addContent(scenarioHud)
InGame:addContent(dockLine)
InGame:addContent(travelBlock)
InGame:addContent(zoneLine)
InGame:addContent(scenarioText)
InGame:addContent(cameraLabel)
InGame:addContent(dockedScreens)
InGame:addContent(noticeLabel)
InGame:addContent(savingLabel)
InGame:addContent(pausedText)

return InGame

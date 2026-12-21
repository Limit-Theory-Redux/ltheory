---@class InGameView: UIView
---@field hudShown boolean
---@field overlayLines string[]|(fun(): string[]|nil)|nil
---@field player PlayerController|nil
---@field scenarioHud table<integer, UIComponent|UILayout|function>|nil
local InGame = UICore.View {
    name = "In_Game",
    noDarken = true -- in-game overlay: never dim the game view
}

local Cache               = require("Render.Cache")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local ConstructComponents = require("Modules.Constructs.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ControlsHelp        = require("Input.ControlsHelp")
local GeneralActions      = require("Input.ActionBindings.GeneralActions")
local ShipActions         = require("Input.ActionBindings.ShipActions")

-- NOTE: in-game input (pause, map, camera, autopilot) is owned by
-- Meridian:onInput and the PlayerController; the In_Game view only
-- draws.

-- Set by Meridian: the player's controller (ship and camera mode), and
-- whether the HUD is shown (hidden by the HUD toggle and in the 3D map).
---@type PlayerController|nil
InGame.player = nil
InGame.hudShown = false
-- Set by Meridian: the running scenario's text (Scenario.overlayLines).
---@type (fun(): string[]|nil)|nil
InGame.overlayLines = nil
-- Set by Meridian: the running scenario's own HUD components (or Meridian's
-- live tactical sensor HUD when no scenario overrides it).
---@type UIComponent[]|nil
InGame.scenarioHud = nil

local NO_LINES = {}

--- What the HUD shows this frame; filled in by onUpdate, read by the components.
local hud = {
    driveText = "", driveAlpha = 0, driveProgress = 0, driveCharging = false,
    apActive = false, apKicker = "", apTarget = "", apMeta = "", apCancelKey = "", apCancelVerb = "",
    evadeText = "", evadeLevel = 0,
    overlayLines = NO_LINES,
    cameraText = "", cameraAlpha = 0,
}

-- The galaxy map is open: it sits under the UI (Meridian), and the HUD
-- hides from it but for its search box and a question asked from it
local function galaxyMapOpen()
    return Meridian ~= nil and Meridian.mapMode == 2
end

local function hudVisible()
    return InGame.hudShown and InGame.player ~= nil and not galaxyMapOpen()
end

------------------------------------------------------------------------------
-- Speed: a small readout centred under the reticle (speedReadout, below),
-- fed the values the speed tape takes. (The big tape round the reticle,
-- Components/Hud/SpeedTape, is no longer on the HUD: too much of the view.)

-- ShipFlightSystem multiplies the thrust by 1 + 2 x boost; with linear drag the
-- top speed scales with the thrust, so boosting triples it.
local BOOST_SPEED_FACTOR = 3

-- Sized like the rest of the HUD: to the window height, times the UI Scale setting.
local speedTape = UIComponent.SpeedTape {
    visible = hudVisible,
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
}

--- This frame's speed, for the readout
local speedInput = nil

---@param ship Entity
---@param dt number
local function updateSpeedTape(ship, dt)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState()
    local maxSpeed = Config.game.shipFlight.maxSpeedGame
    speedInput = {
        speed = ShipFlightSystem:getSpeed(ship),
        maxSpeed = maxSpeed,
        boostSpeed = maxSpeed * BOOST_SPEED_FACTOR,
        travelSpeed = maxSpeed * GravityWellSystem:getMaxDriveSpeed(),
        travel = state == "active" or state == "decelerating",
    }
    speedTape:update(speedInput, dt)
end

------------------------------------------------------------------------------
-- The speed readout, centred a little under the reticle: the speed in small
-- type over a slim bar, faint so it does not take the eye. The bar runs from
-- stopped through top speed (its first three fifths) and boost to the top
-- Travel drive text: steady while in warp, fading out when the drive stops
-- (the charge is an arc on the radial HUD).

local DRIVE_FADE_TIME = 0.5 -- seconds

local driveFadeLeft = 0

---@param ship Entity
---@param dt number
local function updateDrive(ship, dt)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState() or "idle"
    if drive and state == "charging" then
        -- The charge shows on the radial HUD (an arc across its top)
        hud.driveText = ""
        hud.driveProgress = math.min(1, drive:getChargeProgress())
        hud.driveCharging = false
        hud.driveAlpha = 0
        driveFadeLeft = 0
    elseif state == "active" then
        local driveKey = ControlsHelp.keyOf(ShipActions.TravelDrive) or "T"
        hud.driveText = AutoPilotSystem:isActive(ship) and "Warp" or string.format("Warp  [%s]", driveKey)
        hud.driveProgress = 1
        hud.driveCharging = false
        hud.driveAlpha = 0.88
        driveFadeLeft = DRIVE_FADE_TIME
    elseif driveFadeLeft > 0 then -- fade out cleanly after leaving warp
        driveFadeLeft = math.max(0, driveFadeLeft - dt)
        hud.driveText = "Warp"
        hud.driveProgress = 0
        hud.driveCharging = false
        hud.driveAlpha = 0.88 * (driveFadeLeft / DRIVE_FADE_TIME)
    else
        hud.driveText = ""
        hud.driveProgress = 0
        hud.driveCharging = false
        hud.driveAlpha = 0
    end
end

------------------------------------------------------------------------------
-- Autopilot status, above the travel drive text.

--- "PlanetEntity(41)" -> "Planet", "SpaceStationEntity(3)" -> "Space Station".
---@param name string|nil
---@return string
local function targetName(name)
    if not name or name == "" or name == "Position" then return "Waypoint" end
    local base = name:match("^(%a-)Entity")
    if not base then return name end
    return (base:gsub("(%l)(%u)", "%1 %2"))
end

local function etaText(seconds)
    if seconds > 3600 then
        return string.format(" · %dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
    elseif seconds > 60 then
        return string.format(" · %dm %02ds", math.floor(seconds / 60), math.floor(seconds % 60))
    elseif seconds > 0 then
        return string.format(" · %ds", math.floor(seconds))
    end
    return ""
end

---@param ship Entity
local function updateAutopilot(ship)
    if not AutoPilotSystem:isActive(ship) then
        -- Holding position over a body (the well's own line is a status line)
        local zone = GravityWellSystem.currentZone
        if GravityWellSystem.hold and zone then
            hud.apActive = true
            hud.apKicker = "HOLDING POSITION"
            hud.apTarget = zone.parentName or "Local Body"
            hud.apMeta = ""
            hud.apCancelKey = ControlsHelp.keyOf(GeneralActions.HoldPosition) or "Backspace"
            hud.apCancelVerb = "release"
        else
            hud.apActive = false
            hud.apKicker = ""
            hud.apTarget = ""
            hud.apMeta = ""
            hud.apCancelKey = ""
            hud.apCancelVerb = ""
        end
        return
    end
    local cmp = ship:get(ConstructComponents.AutoPilot)
    local dist = UniverseScaleConfig:formatDistance(cmp and cmp.distance or 0)
    hud.apActive = true
    hud.apTarget = targetName(AutoPilotSystem:getTargetName(ship))
    hud.apCancelKey = ControlsHelp.keyOf(ShipActions.TravelDrive) or "T"
    hud.apCancelVerb = "cancel"
    if cmp and cmp._mode == "orbit" then
        hud.apKicker = "ORBIT ENGAGED"
        hud.apMeta = " · " .. dist
    else
        hud.apKicker = "AUTOPILOT ENGAGED"
        hud.apMeta = " · " .. dist .. etaText(cmp and cmp.eta or 0)
    end
end

------------------------------------------------------------------------------
-- Camera mode: a label in the cameras that don't fly the ship (orbit, free),
-- and a short message on every camera switch.

local CAMERA_NAMES = { FirstPerson = "First person", Chase = "Chase", Orbit = "Orbit", Free = "Free", RTS = "RTS" }
-- How the mouse works in the cameras that don't fly the ship
local CAMERA_HINTS = { Orbit = "hold right mouse to orbit", Free = "right mouse toggles mouse look" }
local SWITCH_MESSAGE_TIME, SWITCH_FADE_TIME = 2.0, 0.5 -- seconds

local lastCameraMode, switchMessageLeft = nil, 0

---@param player PlayerController
---@param dt number
local function updateCamera(player, dt)
    local mode = player:getMode()
    if lastCameraMode ~= nil and mode ~= lastCameraMode then
        switchMessageLeft = SWITCH_MESSAGE_TIME
    end
    lastCameraMode = mode

    local name = CAMERA_NAMES[player:getModeName()] or player:getModeName()
    if not player:isPiloting() then
        local hint = CAMERA_HINTS[player:getModeName()]
        local camKey = ControlsHelp.keyOf(GeneralActions.CycleCamera) or "C"
        hud.cameraText = string.format("%s CAMERA  ·  ship not controlled  ·  %s%s to switch", name:upper(),
            hint and (hint .. "  ·  ") or "", camKey)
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

---@param player PlayerController|nil
function InGame:setPlayer(player)
    self.player = player
    lastCameraMode, switchMessageLeft = nil, 0 -- no "camera switched" message for a new game
end

---@param shown boolean
function InGame:setHudShown(shown)
    self.hudShown = shown
end

---@param overlayLines (fun(): string[]|nil)|nil the scenario's text, a list of lines; nil = none
function InGame:setOverlayLines(overlayLines)
    self.overlayLines = overlayLines
    hud.overlayLines = NO_LINES
end

---@param components UIComponent[]|nil HUD components drawn with the in-game HUD; nil = none
function InGame:setScenarioHud(components)
    self.scenarioHud = components
end

function InGame:onInput() end

-- Views get no frame time from the UI router, so the HUD keeps its own clock.
---@type TimeStamp|nil
local clock = nil
---@type number|nil
local lastTime = nil

function InGame:onUpdate()
    clock = clock or TimeStamp.Now()
    local now = clock:getElapsed()
    local dt = lastTime and math.min(0.1, now - lastTime) or 0
    lastTime = now

    local player = self.player
    if not player then return end
    local ship = player:getShip()
    if not ship then return end

    updateSpeedTape(ship, dt)
    updateDrive(ship, dt)
    updateAutopilot(ship)
    local tgt = Meridian and Meridian.target
    if tgt and tgt:isValid() and ship and ship:isValid() and tgt ~= ship then
        local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
        local ev = TurretHitModel.evasionVs(ship, tgt)
        local pct = math.floor(ev * 100 + 0.5)
        hud.evadeLevel = pct
        if pct >= 45 then
            hud.evadeText = string.format("ORBIT EVASION  %d%%", pct)
        elseif pct >= 22 then
            hud.evadeText = string.format("EVASION  %d%%", pct)
        else
            hud.evadeText = string.format("EVASION  %d%%  ·  EXPOSED", pct)
        end
    else
        hud.evadeText = ""
        hud.evadeLevel = 0
    end
    hud.overlayLines = self.overlayLines and self.overlayLines() or NO_LINES
    updateCamera(player, dt)
end

function InGame:onViewOpen(_isPageOpen)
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

local AP_BG      = Color(0.04, 0.06, 0.10, 0.74)
local AP_BORDER  = Color(0.43, 0.82, 0.80, 0.30)
local AP_KICKER  = Color(0.44, 0.84, 0.82, 1.0)
local AP_TARGET  = Color(0.94, 0.96, 1.00, 1.0)
local AP_META    = Color(0.56, 0.64, 0.76, 1.0)
local AP_KEY_BG  = Color(0.49, 0.83, 0.82, 0.10)
local AP_KEY_BRD = Color(0.49, 0.83, 0.82, 0.45)
local AP_KEY_TXT = Color(0.62, 0.91, 0.89, 1.0)
local AP_SLOT_H  = 72

-- Centre, slightly above: Option A minimal glass pill autopilot banner over
-- the travel drive text. The banner slot keeps a fixed height so the drive
-- text never moves.
local travelBlock = UIComponent.Container {
    visible = hudVisible,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    -- Just above the radial HUD round the reticle (its cloak label), so
    -- the two never overlap (padding is in HUD pixels)
    padding = function()
        local s = hudScale()
        local top = require("UI.HmGui.Components.Hud.RadialFlightHud").topY(Window:height(), s)
        return { 0, math.max(0, top / s - AP_SLOT_H - 22 - 10) }
    end,
    contents = {
        UIComponent.RawInput { fn = function()
            Gui:beginStackContainer()
            Gui:setFixedHeight(AP_SLOT_H)
            Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Bottom)
            if hud.apActive then
                Gui:beginVerticalContainer()
                Gui:setBackgroundColor(AP_BG)
                Gui:setBorderWidth(1)
                Gui:setBorderColor(AP_BORDER)
                Gui:setPadding(18, 7)
                Gui:setSpacing(3)
                Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)

                -- Kicker line
                Gui:text(hud.apKicker, Cache.Font("RobotoBold", 10) --[[@as Font]], AP_KICKER)

                -- Destination + telemetry line
                Gui:beginHorizontalContainer()
                Gui:setSpacing(2)
                Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
                Gui:text(hud.apTarget, Cache.Font("RobotoMedium", 14) --[[@as Font]], AP_TARGET)
                if hud.apMeta ~= "" then
                    Gui:text(hud.apMeta, Cache.Font("FiraMono", 12) --[[@as Font]], AP_META)
                end
                Gui:endContainer()

                -- Separate cancel hint line with keycap
                Gui:beginHorizontalContainer()
                Gui:setSpacing(4)
                Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
                Gui:text("Press", Cache.Font("Roboto", 11) --[[@as Font]], AP_META)
                Gui:beginStackContainer()
                Gui:setBackgroundColor(AP_KEY_BG)
                Gui:setBorderWidth(1)
                Gui:setBorderColor(AP_KEY_BRD)
                Gui:setPadding(5, 1)
                Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
                Gui:text(hud.apCancelKey, Cache.Font("FiraMono", 10) --[[@as Font]], AP_KEY_TXT)
                Gui:endContainer()
                Gui:text("to " .. hud.apCancelVerb, Cache.Font("Roboto", 11) --[[@as Font]], AP_META)
                Gui:endContainer()

                Gui:endContainer()
            end
            Gui:endContainer()
        end },
        UIComponent.Text {
            visible = function() return hud.driveText ~= "" end,
            text = function() return hud.driveText end,
            font = "RobotoMedium",
            size = 16,
            color = function() return Color(0.89, 0.91, 0.93, hud.driveAlpha) end,
            outline = true,
        },
        UIComponent.RawInput { fn = function()
            if not hud.driveCharging then return end
            local barW, barH = 180, 2
            local fillW = math.max(2, math.floor(barW * hud.driveProgress + 0.5))
            Gui:beginStackContainer()
            Gui:setFixedSize(barW, barH)
            Gui:setBackgroundColor(Color(1.0, 1.0, 1.0, 0.10))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(Color(0, 0, 0, 0))
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
            Gui:setFixedSize(fillW, barH)
            Gui:setBackgroundColor(Color(0.25, 0.82, 0.75, 1.0))
            Gui:endContainer()
            Gui:endContainer()
        end },
        UIComponent.Text {
            visible = function() return hud.evadeText ~= "" end,
            text = function() return hud.evadeText end,
            font = "FiraMono",
            size = 11,
            color = function()
                if hud.evadeLevel >= 45 then return Color(0.32, 0.92, 0.85, 0.92)
                elseif hud.evadeLevel >= 22 then return Color(0.75, 0.84, 0.92, 0.85)
                else return Color(1.00, 0.62, 0.28, 0.92) end
            end,
            outline = true,
        },
    },
}

-- The scenario's text (what it shows, its keys), top left. A text
-- per line: Gui:text doesn't break lines.
local OVERLAY_COLOR = Color(0.85, 0.90, 1.00, 0.9)
local MAX_OVERLAY_LINES = 12 -- the Physics Test shows up to 10

---@type UIComponent[]
local overlayTexts = {}
for i = 1, MAX_OVERLAY_LINES do
    overlayTexts[i] = UIComponent.Text {
        visible = function() return hud.overlayLines[i] ~= nil end,
        text = function() return hud.overlayLines[i] or "" end,
        font = "RobotoMedium",
        size = 15,
        height = 24,
        color = OVERLAY_COLOR,
        outline = true,
    }
end

local scenarioText = UIComponent.Container {
    visible = function() return hudVisible() and #hud.overlayLines > 0 end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
    scale = hudScale,
    padding = { 40, 80 },
    contents = overlayTexts,
}

local cameraLabel = UIComponent.Container {
    visible = function() return hudVisible() and hud.cameraText ~= "" end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
    scale = hudScale,
    padding = { 0, 30 },
    contents = {
        UIComponent.Text {
            text = function() return hud.cameraText end,
            font = "RobotoMedium",
            size = 20,
            color = function() return Color(0.80, 0.88, 0.97, hud.cameraAlpha) end,
            outline = true,
        },
    },
}

-- Centre of the screen while the game is paused (the Pause key). (The pause menu
-- replaces this view, so it never shows there.)
local pausedText = UIComponent.Container {
    visible = function() return hudVisible() and GameState.paused end,
    scale = hudScale,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
    contents = {
        UIComponent.Text {
            text = "PAUSED",
            font = "RobotoMedium",
            size = 46,
            color = Color(1.0, 1.0, 1.0, 1.0),
            outline = true,
        },
    },
}

-- Scenario or tactical sensor HUD components, drawn under the interactive
-- panels so Overview, menus and dialogs always sit on top.
---@type UIComponent
local scenarioHud = {
    state = UICore.ComponentState {
        visible = function() return hudVisible() and InGame.scenarioHud ~= nil end,
    },
    render = function() UICore.View.renderContents(InGame.scenarioHud or {}) end,
}

-- The HUD steps back when idle (HudFocus): the panels between `dimmed()`
-- and `solid()` are drawn in its alpha; what asks for an answer, the drawer
-- and what is news (the battle text, the travel drive) are not.
local UIMouse = require("Input.UIMouse")
local HudFocus = require("UI.HmGui.Components.Hud.HudFocus")
local ContextMenuView = require("UI.HmGui.Views.Gameplay.ContextMenu")
local function dimmed() Gui:setGroupAlpha(HudFocus.alpha()) end
local function solid() Gui:setGroupAlpha(1) end
InGame:addContent({ render = function()
    local game = Meridian
    HudFocus.update(game, (game and game.drawerTab ~= nil) or ContextMenuView.isOpen() or UIMouse.overPanel)
    dimmed()
end })

-- The dark strip along the bottom edge, under every panel
local MenuBarPanel = require("UI.HmGui.Views.Gameplay.MenuBarPanel")
InGame:addContent({ render = function() MenuBarPanel.strip() end })

local RadialFlightHud = require("UI.HmGui.Components.Hud.RadialFlightHud")
local FleetOrderWheel = require("UI.HmGui.Components.Hud.FleetOrderWheel")
InGame:addContent({ render = function() RadialFlightHud.render() end })
InGame:addContent({ render = solid })
InGame:addContent(scenarioHud)
InGame:addContent(travelBlock)
InGame:addContent(scenarioText)
InGame:addContent(cameraLabel)
InGame:addContent(pausedText)

-- The panels: each claims the mouse while the cursor is on it (Input/UIMouse),
-- and the answer is published after the last one
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
InGame:addContent({ render = function() UIMouse.beginFrame(); HudLanes.beginFrame(); dimmed() end })

-- The action bar, bottom centre (the number keys), the guns after it
local ActionBarPanel = require("UI.HmGui.Views.Gameplay.ActionBarPanel")
InGame:addContent({ render = function() ActionBarPanel.render() end })

-- The drawer's tabs and the other screens with their keys, bottom left
InGame:addContent({ render = function() MenuBarPanel.render() end })

-- Scrollable message log above the menu bar, bottom left
local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
InGame:addContent({ render = function() MessageLogPanel.render() end })

-- The scrolling battle text right of the middle
local BattleTextPanel = require("UI.HmGui.Views.Gameplay.BattleTextPanel")
InGame:addContent({ render = function() solid(); BattleTextPanel.render(); dimmed() end })

-- Top left: the system, its hostility, and active contracts
local StatusPanel = require("UI.HmGui.Views.Gameplay.StatusPanel")
InGame:addContent({ render = function() StatusPanel.render() end })

-- Bottom right: sleek dark-glass target sensor telemetry (auto-hidden without target)
local TargetSensorPanel = require("UI.HmGui.Views.Gameplay.TargetSensorPanel")
InGame:addContent({ render = function() TargetSensorPanel.render() end })

-- The drawer (I, U, Y, K, P), on the left edge
local WindowsPanel = require("UI.HmGui.Views.Gameplay.WindowsPanel")
InGame:addContent({ render = function() solid(); WindowsPanel.render() end })

-- The targets, top centre (X clears one; right click for its menu)
local TargetsPanel = require("UI.HmGui.Views.Gameplay.TargetsPanel")
InGame:addContent({ render = function() dimmed(); TargetsPanel.render() end })

-- The overview (R): drawn after the bar and the windows, so its context menu
-- sits over them
local OverviewPanel = require("UI.HmGui.Views.Gameplay.OverviewPanel")
InGame:addContent({
    render = function()
        OverviewPanel.render()
        solid()
    end
})

-- Fleet order radial wheel (hold middle mouse in flight): after UIMouse.beginFrame() and under solid()
InGame:addContent({ render = function() solid(); FleetOrderWheel.render() end })

-- The galaxy map's search box, over the map (the map is drawn under the UI)
local GalaxyMap = require("Modules.Navigation.Systems.GalaxyMap")
InGame:addContent({
    render = function()
        if galaxyMapOpen() and not Meridian.docked then GalaxyMap:drawSearchBox(Meridian.galaxyMapState) end
    end
})

-- A question the game needs answered (before an attack turns a faction
-- hostile): after the overview, so it sits over it
local ConfirmDialog = require("UI.HmGui.Views.Gameplay.ConfirmDialog")
InGame:addContent({
    render = function()
        ConfirmDialog.render()
    end
})

-- Over everything once the ship is lost: the fade, and the way on
local DeathPanel = require("UI.HmGui.Views.Gameplay.DeathPanel")
InGame:addContent({ render = function() DeathPanel.render() end })

-- Dismissible item gain & reputation alerts (top-center)
local AckAlertsPanel = require("UI.HmGui.Views.Gameplay.AckAlertsPanel")
InGame:addContent({ render = function() AckAlertsPanel.render() end })

-- What the player gains (the gain feed) and milestone banners
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")
InGame:addContent({ render = function() if not galaxyMapOpen() then UIJuice.renderOverlay() end end })

-- Show info (a name clicked), docked on the right; the menu over it
local ShowInfo = require("UI.HmGui.Views.Gameplay.ShowInfo")
InGame:addContent({ render = function() if not galaxyMapOpen() then ShowInfo.render() end end })

-- The right-click menu (ContextMenu), over everything
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
InGame:addContent({ render = function() if not galaxyMapOpen() then ContextMenu.render() end end })

-- Floating WoW/EVE-style [Item] tooltip overlay over in-game HUD panels
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
InGame:addContent({ render = function() ItemTooltip.renderOverlay() end })
InGame:addContent({ render = function() require("UI.HmGui.Components.Hud.EntityTooltip").renderOverlay() end })

-- The debug menu (~), top right: drawn last, over everything
local DebugMenu = require("UI.HmGui.Views.Gameplay.DebugMenu")
InGame:addContent({ render = function() solid(); DebugMenu.render() end })

InGame:addContent({ render = function() UIMouse.endFrame() end })

return InGame

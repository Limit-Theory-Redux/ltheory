---@type UIView
local InGame = UICore.View {
    name = "In_Game",
    noDarken = true -- in-game overlay: never dim the game view
}

local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local RenderComp          = require("Modules.Rendering.Components").Render
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PlayerManager       = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade         = require("Modules.Player.Managers.PlayerTrade")
local PlayerFleet         = require("Modules.Player.Managers.PlayerFleet")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")

-- NOTE: in-game input (pause, map, camera, autopilot) is owned by
-- LimitTheoryRedux:onInput and the PlayerController; the In_Game view only
-- draws.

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
    autopilot = NO_AUTOPILOT, -- the readouts of the autopilot's line
    zoneText = "",
    overlayLines = NO_LINES,
    cameraText = "", cameraAlpha = 0,
    noticeText = "", noticeAlpha = 0, -- a passing notice (`InGame:notice`), under the camera line
    dockText = "", -- the dock prompt, or the docking's phase
    docked = false, -- docked: the station's market panel shows
    marketTitle = "", marketStatus = "",
    marketRows = {}, -- PlayerTradeRow[] of the docked station
    shipOffers = {}, -- the ships the docked station sells
    fleet = {}, -- PlayerFleetRow[]: the player's ships
}

-- The keys the docking line names (the Dock and Undock bindings' keyboard keys).
local DOCK_KEY, UNDOCK_KEY = "F", "J"

local function updateDocking()
    hud.dockText = PlayerDockingSystem:status(DOCK_KEY, UNDOCK_KEY)
    hud.docked = PlayerDockingSystem:isDocked()
    if not hud.docked then
        hud.marketRows, hud.shipOffers, hud.fleet = {}, {}, {}
        return
    end
    local station = PlayerDockingSystem:station()
    hud.marketRows = PlayerTrade:rows(station)
    hud.shipOffers = PlayerFleet:offers(station)
    hud.fleet = PlayerFleet:ships()
    local _, used, capacity = PlayerManager:cargo()
    local name = station and station:get(require("Modules.Core.Components.NameComponent"))
    hud.marketTitle = name and name:getName() or "Station"
    hud.marketStatus = string.format("%s cr   ·   hold %d / %d", tostring(math.floor(PlayerManager:credits())),
        math.floor(used), math.floor(capacity))
end

local function hudVisible()
    return InGame.hudShown and InGame.player ~= nil and not GameState.ui.mapOpen
end

------------------------------------------------------------------------------
-- Speed tape, curved around the reticle on its left (Components/Hud/SpeedTape).

-- ShipFlightSystem multiplies the thrust by 1 + BOOST_GAIN x boost; with linear drag the
-- top speed scales with the thrust, so full boost multiplies it by the same factor.
local BOOST_SPEED_FACTOR = 1 + ShipFlightSystem.BOOST_GAIN

-- Sized like the rest of the HUD: to the window height, times the UI Scale setting.
-- It reads the player's ship, so it shows only while the camera is on that ship: flying it, or the
-- orbit camera following it (not a station or another ship the orbit camera was pointed at).
local function speedTapeVisible()
    if not hudVisible() then return false end
    local player = InGame.player
    return player:isPiloting() or player:getOrbitTarget() == player:getShip()
end

local speedTape = UIComponent.SpeedTape {
    visible = speedTapeVisible,
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
}

------------------------------------------------------------------------------
-- Your ship's panel at the bottom left (Components/Hud/ShipPanel): its
-- hologram, shield and hull. Settings > HUD says whether it is always on or
-- pops up on a hit, and for how long.

local shipPanel = UIComponent.ShipPanel {
    visible = hudVisible,
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
    mode = function() return GameState.ui.hudShipPanel end,
    popupTime = function() return GameState.ui.hudPopupTime end,
}

-- A RenderComp's mesh list ({ mesh, material } pairs) as the meshes alone.
local meshesOf = setmetatable({}, { __mode = "k" })
-- The ship's rotation the frame before, to tell how fast it turns.
local lastRot = {}

local function updateShipPanel(ship, dt)
    local rend = ship:get(RenderComp)
    local list = rend and rend:getMeshes()
    if not list or #list == 0 then
        shipPanel:update(nil)
        return
    end
    local meshes = meshesOf[list]
    if not meshes then
        meshes = {}
        for i, entry in ipairs(list) do meshes[i] = entry.mesh end
        meshesOf[list] = meshes
    end

    local health = ship:get(CoreComponents.Health)
    local defense = ship:get(ConstructComponents.Defense)
    local hull = health and health:getCurrentHealth() / math.max(1e-6, health:getMaxHealth()) or 1
    local shield = defense and defense:getMaxShield() > 0
        and defense:getCurrentShield() / defense:getMaxShield() or 0

    -- How fast it turns, about its own axes: the rotation since the frame
    -- before (conj(before) * now), as an angle per second.
    local turn = { 0, 0, 0 }
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then
        local q = rb:getRot()
        local p = lastRot
        if p.ship == ship and dt > 0 then
            local w = p.w * q.w + p.x * q.x + p.y * q.y + p.z * q.z
            local x = p.w * q.x - p.x * q.w - p.y * q.z + p.z * q.y
            local y = p.w * q.y + p.x * q.z - p.y * q.w - p.z * q.x
            local z = p.w * q.z - p.x * q.y + p.y * q.x - p.z * q.w
            local sign = w < 0 and -2 or 2
            turn[1], turn[2], turn[3] = sign * x / dt, sign * y / dt, sign * z / dt
        end
        p.ship, p.x, p.y, p.z, p.w = ship, q.x, q.y, q.z, q.w
    end

    shipPanel:update({ meshes = meshes, shield = shield, hull = hull, turn = turn }, dt)
end

local function updateSpeedTape(ship, dt)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState()
    local maxSpeed = ConstructComponents.FlightProfile.ProfileOf(ship).maxSpeed
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    speedTape:update({
        speed = ShipFlightSystem:getSpeed(ship),
        maxSpeed = maxSpeed,
        boostSpeed = maxSpeed * BOOST_SPEED_FACTOR,
        travelSpeed = maxSpeed * GravityWellSystem:getMaxDriveSpeedAt(rb:getPos()),
        travel = state == "active" or state == "decelerating",
    }, dt)
end

------------------------------------------------------------------------------
-- Travel drive text: blinks while charging (faster as it nears 100%), steady
-- while active, fades out when the drive stops.

local BLINK_HZ_START, BLINK_HZ_FULL = 1.0, 4.0
local DRIVE_FADE_TIME = 0.5 -- seconds

local blinkPhase, driveFadeLeft = 0, 0

local function updateDrive(ship, dt)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState() or "idle"
    if state == "charging" then
        local progress = math.min(1, drive:getChargeProgress())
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

local route = {} -- `AutoPilotSystem:getRoute`'s table, refilled at each reading
local readoutLeft, readoutActive = 0, false

local function updateAutopilot(ship, dt)
    if not AutoPilotSystem:isActive(ship) then
        hud.autopilot, readoutActive = NO_AUTOPILOT, false
        return
    end
    readoutLeft = readoutLeft - dt
    if readoutActive and readoutLeft > 0 then return end
    readoutActive, readoutLeft = true, READOUT_PERIOD_S

    local progress = AutoPilotSystem:getProgress(ship)
    local reading = {
        title = "AUTOPILOT  ›  " .. targetName(AutoPilotSystem:getTargetName(ship)),
        distance = "", eta = "", next = "", hint = "N to cancel",
    }
    if AutoPilotSystem:isPlanning(ship) then
        reading.eta = "planning…"
    elseif progress and progress.eta and progress.eta > 0 then
        reading.eta = "·  ETA " .. UniverseScaleConfig:formatDuration(progress.eta)
    end
    local shipPos = ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    -- To the target's centre (or the target point), not to the stop short of it.
    local targetPos = AutoPilotSystem:getTargetPosition(ship)
    if targetPos then
        reading.distance = "·  " .. UniverseScaleConfig:formatDistance(shipPos:distance(targetPos))
    end
    -- The next waypoint, when the plan has corners left: how far it is and how many are to go.
    local corners = AutoPilotSystem:getRoute(ship, route)
    if corners and #corners >= 2 then
        reading.next = string.format("·  next %s  ·  %d to go",
            UniverseScaleConfig:formatDistance(shipPos:distance(corners[1])), #corners - 1)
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

local function updateZone(ship)
    local well = ship:get(PhysicsComponents.GravityWell)
    local zoneType = well and well:getZoneType() or Enums.GravityWellZone.OpenSpace
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    hud.zoneText = string.format("Zone: %s  ·  Travel cap ×%s",
        Enums.GravityWellZoneNames[zoneType], thousands(GravityWellSystem:getMaxDriveSpeedAt(rb:getPos())))
end

------------------------------------------------------------------------------
-- Camera mode: a label in the cameras that don't fly the ship (orbit, free),
-- and a short message on every camera switch.

local CAMERA_NAMES = { FirstPerson = "First person", Chase = "Chase", Orbit = "Orbit", Free = "Free", RTS = "RTS" }
local SWITCH_MESSAGE_TIME, SWITCH_FADE_TIME = 2.0, 0.5 -- seconds

local lastCameraMode, switchMessageLeft = nil, 0

local function updateCamera(player, dt)
    local mode = player:getMode()
    if lastCameraMode ~= nil and mode ~= lastCameraMode then
        switchMessageLeft = SWITCH_MESSAGE_TIME
    end
    lastCameraMode = mode

    local name = CAMERA_NAMES[player:getModeName()] or player:getModeName()
    if not player:isPiloting() then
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

---@param player PlayerController|nil
function InGame:setPlayer(player)
    self.player = player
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

    local player = self.player
    local ship = player and player:getShip()
    if not ship then return end

    updateSpeedTape(ship, dt)
    updateShipPanel(ship, dt)
    updateDrive(ship, dt)
    updateAutopilot(ship, dt)
    updateZone(ship)
    hud.overlayLines = self.overlayLines and self.overlayLines() or NO_LINES
    updateCamera(player, dt)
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
    visible = hudVisible,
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
    },
}

local zoneLine = UIComponent.Container {
    visible = hudVisible,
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

-- The docking line, low in the middle: the dock prompt near a station, or the docking's phase.
local dockLine = UIComponent.Container {
    visible = function() return hudVisible() and hud.dockText ~= "" end,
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

-- The docked station's market: a row an item (its ask, bid, a haul contract's fee for delivering
-- it, what the ship holds) with buy and sell buttons, under the player's credits and hold.
local MARKET_ROWS = 14
local MARKET_COLUMNS = {
    { width = 230, text = function(row) return row.name end },
    { width = 110, text = function(row) return row.ask and string.format("%d (%d)", row.ask, row.supply) or "-" end },
    { width = 110, text = function(row) return row.bid and string.format("%d", row.bid) or "-" end },
    { width = 90, text = function(row) return row.fee > 0 and string.format("+%d", row.fee) or "" end },
    { width = 70, text = function(row) return row.held > 0 and tostring(row.held) or "" end },
}
local MARKET_HEADER = { "Item", "Ask (qty)", "Bid", "Contract", "Held" }
local MARKET_TEXT = Color(0.85, 0.92, 1.0, 1.0)
local MARKET_DIM = Color(0.55, 0.65, 0.75, 1.0)

local function marketButton(index, title, act)
    return UIComponent.Button {
        title = title,
        width = 64, height = 26,
        font = { name = "Unageo-Medium", size = 16 },
        margin = { 4, 0 },
        color = { background = Color(0.10, 0.16, 0.22, 0.9), highlight = Color(0.20, 0.36, 0.48, 1.0) },
        callback = function()
            local row = hud.marketRows[index]
            local station = PlayerDockingSystem:station()
            if row and station then act(station, row) end
        end,
    }
end

local headerCells = {}
for i, column in ipairs(MARKET_COLUMNS) do
    headerCells[i] = UIComponent.Text {
        text = MARKET_HEADER[i], font = "Unageo-Medium", size = 16, width = column.width, height = 26,
        align = { AlignHorizontal.Left, AlignVertical.Default }, color = MARKET_DIM,
    }
end
local marketLines = {
    UIComponent.Text { text = function() return hud.marketTitle end, font = "Unageo-Medium", size = 26, color = MARKET_TEXT },
    UIComponent.Text { text = function() return hud.marketStatus end, font = "Unageo-Medium", size = 18, color = MARKET_DIM },
    UIComponent.Container { width = "fit", height = 30, layoutType = GuiLayoutType.Horizontal, contents = headerCells },
}
for index = 1, MARKET_ROWS do
    local cells = {}
    for i, column in ipairs(MARKET_COLUMNS) do
        cells[i] = UIComponent.Text {
            text = function()
                local row = hud.marketRows[index]
                return row and column.text(row) or ""
            end,
            font = "Unageo-Medium", size = 18, width = column.width, height = 28,
            align = { AlignHorizontal.Left, AlignVertical.Default }, color = MARKET_TEXT,
        }
    end
    cells[#cells + 1] = marketButton(index, "Buy 1", function(station, row) PlayerTrade:buy(station, row.itemId, 1) end)
    cells[#cells + 1] = marketButton(index, "Buy 10", function(station, row) PlayerTrade:buy(station, row.itemId, 10) end)
    cells[#cells + 1] = marketButton(index, "Sell", function(station, row) PlayerTrade:sell(station, row.itemId, row.held) end)
    marketLines[#marketLines + 1] = UIComponent.Container {
        visible = function() return hud.marketRows[index] ~= nil end,
        width = "fit", height = 30, layoutType = GuiLayoutType.Horizontal, contents = cells,
    }
end
-- The ships the station sells: kind, price, in stock, and a buy button.
local OFFER_ROWS = 3
marketLines[#marketLines + 1] = UIComponent.Text {
    visible = function() return #hud.shipOffers > 0 end,
    text = "Shipyard", font = "Unageo-Medium", size = 20, color = MARKET_DIM,
}
for index = 1, OFFER_ROWS do
    local function offer() return hud.shipOffers[index] end
    marketLines[#marketLines + 1] = UIComponent.Container {
        visible = function() return offer() ~= nil end,
        width = "fit", height = 30, layoutType = GuiLayoutType.Horizontal,
        contents = {
            UIComponent.Text {
                text = function()
                    local o = offer()
                    return o and string.format("%s  %d cr%s", o.kind, o.price, o.inStock and "" or "  (no hull in stock)") or ""
                end,
                font = "Unageo-Medium", size = 18, width = 520, height = 28,
                align = { AlignHorizontal.Left, AlignVertical.Default }, color = MARKET_TEXT,
            },
            UIComponent.Button {
                title = "Buy", width = 64, height = 26, font = { name = "Unageo-Medium", size = 16 }, margin = { 4, 0 },
                color = { background = Color(0.10, 0.16, 0.22, 0.9), highlight = Color(0.20, 0.36, 0.48, 1.0) },
                callback = function()
                    local o, station = offer(), PlayerDockingSystem:station()
                    if o and station then PlayerFleet:buy(station, o.kind) end
                end,
            },
        },
    }
end

-- The player's ships: name, what it does, its orders (a button cycles them), what it earned.
local FLEET_ROWS = 8
marketLines[#marketLines + 1] = UIComponent.Text {
    visible = function() return #hud.fleet > 0 end,
    text = "Your fleet", font = "Unageo-Medium", size = 20, color = MARKET_DIM,
}
for index = 1, FLEET_ROWS do
    local function row() return hud.fleet[index] end
    marketLines[#marketLines + 1] = UIComponent.Container {
        visible = function() return row() ~= nil end,
        width = "fit", height = 30, layoutType = GuiLayoutType.Horizontal,
        contents = {
            UIComponent.Text {
                text = function()
                    local r = row()
                    return r and string.format("%s: %s  (%d cr)", r.name, r.activity, math.floor(r.earned)) or ""
                end,
                font = "Unageo-Medium", size = 16, width = 520, height = 28,
                align = { AlignHorizontal.Left, AlignVertical.Default }, color = MARKET_TEXT,
            },
            UIComponent.Button {
                title = function() local r = row() return r and r.orders or "" end,
                width = 110, height = 26, font = { name = "Unageo-Medium", size = 16 }, margin = { 4, 0 },
                color = { background = Color(0.10, 0.16, 0.22, 0.9), highlight = Color(0.20, 0.36, 0.48, 1.0) },
                callback = function()
                    local r = row()
                    if r then PlayerFleet:cycleOrders(r.ship) end
                end,
            },
        },
    }
end
marketLines[#marketLines + 1] = UIComponent.Text {
    text = "J  Undock", font = "Unageo-Medium", size = 18, color = MARKET_DIM,
}

local marketPanel = UIComponent.Container {
    visible = function() return hudVisible() and hud.docked end,
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    layoutType = GuiLayoutType.Vertical,
    childrenAlign = { AlignHorizontal.Right, AlignVertical.Center },
    scale = hudScale,
    padding = { 60, 0 },
    contents = {
        UIComponent.Container {
            width = "fit", height = "fit",
            layoutType = GuiLayoutType.Vertical,
            padding = { 20, 16 },
            color = { background = Color(0.02, 0.05, 0.08, 0.82) },
            contents = marketLines,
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
InGame:addContent(marketPanel)
InGame:addContent(travelBlock)
InGame:addContent(zoneLine)
InGame:addContent(scenarioText)
InGame:addContent(cameraLabel)
InGame:addContent(noticeLabel)
InGame:addContent(savingLabel)
InGame:addContent(pausedText)

return InGame

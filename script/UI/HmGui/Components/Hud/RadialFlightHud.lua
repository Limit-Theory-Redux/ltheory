-- GPU-antialiased SDF radial flight HUD (HmGui), in the Edge palette:
--   * Left arc:   SHIELD (fills bottom -> top, teal)
--   * Right arc:  HULL   (fills bottom -> top, grey -> gold -> orange pulse)
--   * Bottom arc: SPEED  (fills left -> right, grey -> teal boost -> white warp);
--                 while the travel drive charges, its charge instead
--   * Top arc:    WELL   (in a gravity well: how deep; teal, amber past the
--                 depth you can be interdicted at; no text)
--   * Outer top:  CLOAK  (subtle micro-arc, shown only while cloaked or recharging)
--   * Reticle:    Crisp SDF virtual steering deadzone, guide ticks & stick pip
--
-- Rendered via `Gui:arc` / `Gui:ring` / `Gui:strokeBetween` signed-distance-field
-- shaders instead of immediate-mode line segments, so arcs stay razor-sharp and
-- smoothly antialiased at every resolution and HUD scale.

local Cache               = require("Render.Cache")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local CoreComponents      = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FreeLook            = require("Modules.Cameras.FreeLook")
local E                   = require("UI.HmGui.Styles.EdgeStyle")
local C                   = E.color

local RadialFlightHud = {}

local DEG = math.pi / 180
local NO_OUTLINE = C.none
local HALO_COL   = C.halo

-- Colours: the Edge palette (UI/HmGui/Styles/EdgeStyle) -- teal shield,
-- grey hull that turns orange when low, neutral speed
local COL_TROUGH   = { 1.00, 1.00, 1.00 }  -- drawn at a low alpha
local COL_TICK     = { 1.00, 1.00, 1.00 }
local COL_SHIELD   = { 0.25, 0.82, 0.75 }
local COL_SHD_LOW  = { 0.25, 0.82, 0.75 }
local COL_HULL_OK  = { 0.76, 0.79, 0.82 }
local COL_HULL_MID = { 0.92, 0.80, 0.48 }
local COL_HULL_BAD = { 0.94, 0.54, 0.29 }
local COL_SP_NORM  = { 0.76, 0.79, 0.82 }
local COL_SP_BOOST = { 0.25, 0.82, 0.75 }
local COL_SP_WARP  = { 0.89, 0.91, 0.93 }
local COL_CLOAK    = { 0.66, 0.60, 0.92 }
local COL_RETICLE  = { 0.89, 0.91, 0.93 }
local COL_STICK_ON = { 0.25, 0.82, 0.75 }
local COL_LABEL    = { 0.55, 0.58, 0.62 }
local TROUGH_ALPHA = 0.12
local LABEL_FONT   = "RobotoMedium"
local VALUE_FONT   = "FiraMono"

-- Geometry in 1080p HUD pixels (balanced around the centre reticle, leaving
-- generous room above the compact 3D radar and weapon/action console).
local ARC_RADIUS    = 148 -- radius of Shield / Hull / Speed arcs
local ARC_WIDTH     = 3.0 -- active SDF arc thickness
local TROUGH_WIDTH  = 2.0 -- the faint track behind it
local SIDE_SPAN     = 62  -- Shield & Hull arc span (degrees)
local SPEED_SPAN    = 54  -- Speed arc span (degrees)
local CLOAK_RADIUS  = 162 -- outer micro-arc for Cloak charge
local CLOAK_SPAN    = 34  -- Cloak arc span (degrees)
local WELL_SPAN     = 54  -- Gravity well depth arc span (degrees), across the top
local COL_WARP      = { 0.25, 0.82, 0.75 }
local COL_WELL      = { 0.25, 0.82, 0.75 }  -- free of interdiction
local COL_WELL_DEEP = { 0.94, 0.65, 0.29 }  -- deep enough to be interdicted
local WELL_TINT     = 0.20                  -- the track's tint (alpha), so the line shows before you reach it
local SPEED_TEXT_GAP = 18 -- the speed readout's offset below the speed arc

-- SDF stroke look presets (scaled with HUD scale)
local LOOKS = {
    trough  = { core = 1.00, coreWidth = 0.90, glow = 0.00, halo = 0.00, shade = 1 },
    arc     = { core = 1.00, coreWidth = 0.85, glow = 0.10, glowWidth = 3.0, halo = 0.25, haloWidth = 1.6, shade = 1 },
    arcWarn = { core = 1.00, coreWidth = 0.85, glow = 0.35, glowWidth = 5.0, halo = 0.30, haloWidth = 2.0, boost = 1.2, shade = 1 },
    tick    = { core = 0.90, coreWidth = 0.70, glow = 0.00, halo = 0.25, haloWidth = 1.4, shade = 1 },
    reticle = { core = 0.90, coreWidth = 0.70, glow = 0.00, halo = 0.30, haloWidth = 1.4, shade = 1 },
}
local SCALED_LOOK_PARAMS = { coreWidth = true, glowWidth = true, haloWidth = true }

---@type table<string, string>
local lookNames = {}
---@type number|nil
local definedScale = nil

-- Smoothly damped display fractions (prevents jitter on discrete shield/hull ticks)
local dispShield = 1.0
local dispHull   = 1.0
local dispSpeed  = 0.0
local dispCloak  = 1.0
local clock      = 0.0
-- The warp charge's pulse: its phase is summed frame by frame, so it can
-- quicken as the charge fills without jumping (sin(clock * rate) with a
-- changing rate strobes: the phase races)
local warpPhase  = 0.0
---@type number|nil
local lastTime   = nil

-- Incoming directional damage arcs (fixed-capacity preallocated ring buffer),
-- brief shield/hull arc hit flashes, and outgoing hit-confirmation reticle pip.
-- Stored in a single table to keep RadialFlightHud.render() well under LuaJIT's
-- 60-upvalue limit while preserving zero per-hit allocations.
local MAX_DAMAGE_ARCS = 8

---@class (exact) DamageArcEntry
---@field active boolean
---@field x number
---@field y number
---@field z number
---@field hasPos boolean
---@field isHull boolean
---@field age number
---@field duration number
---@field strength number

---@type DamageArcEntry[]
local initArcs = {}
for i = 1, MAX_DAMAGE_ARCS do
    initArcs[i] = {
        active = false,
        x = 0,
        y = 0,
        z = 0,
        hasPos = false,
        isHull = false,
        age = 0,
        duration = 0.78,
        strength = 1.0,
    }
end

local hitState = {
    maxArcs     = MAX_DAMAGE_ARCS,
    arcDur      = 0.78,
    arcSpan     = 34,
    flashDur    = 0.28,
    arcs        = initArcs,
    nextIdx     = 1,
    shieldFlash = 0.0,
    hullFlash   = 0.0,
    confirmAge  = 0.0,
    confirmDur  = 0.0,
    confirmHull = false,
    confirmKill = false,
}

--- Reset combat hit indicators and damped timers (for scene teardown or tests).
function RadialFlightHud.reset()
    for i = 1, hitState.maxArcs do
        hitState.arcs[i].active = false
        hitState.arcs[i].age = 0
    end
    hitState.nextIdx = 1
    hitState.shieldFlash = 0.0
    hitState.hullFlash = 0.0
    hitState.confirmAge = 0.0
    hitState.confirmDur = 0.0
    hitState.confirmHull = false
    hitState.confirmKill = false
    lastTime = nil
end

--- Compute clockwise screen-space bearing in degrees (0 = 12 o'clock / up,
--- 90 = 3 o'clock / right, 180 = 6 o'clock / down, 270 = 9 o'clock / left)
--- from camera eye and basis vectors to a world position.
---@param eye { x: number, y: number, z: number }
---@param right { x: number, y: number, z: number }
---@param up { x: number, y: number, z: number }
---@param fwd { x: number, y: number, z: number }|nil
---@param targetPos { x: number, y: number, z: number }
---@return number deg
function RadialFlightHud.computeBearingDeg(eye, right, up, fwd, targetPos)
    local dx = targetPos.x - eye.x
    local dy = targetPos.y - eye.y
    local dz = targetPos.z - eye.z
    local rx = dx * right.x + dy * right.y + dz * right.z
    local ry = dx * up.x + dy * up.y + dz * up.z
    local planarSq = rx * rx + ry * ry
    if planarSq < 1e-8 then
        if fwd then
            local rf = dx * fwd.x + dy * fwd.y + dz * fwd.z
            return rf < 0 and 180 or 0
        end
        return 180
    end
    local deg = math.deg(math.atan2(rx, ry))
    if deg < 0 then deg = deg + 360 end
    return deg
end

--- Record an incoming hit on the player ship for directional damage arc and
--- shield/hull arc flash rendering.
---@param worldPos Position|Vec3f|{ x: number, y: number, z: number }|nil attacker world position
---@param isHull boolean true when hull took damage, false for shield-only hit
---@param damage number|nil optional damage amount for intensity scaling
function RadialFlightHud.recordIncomingHit(worldPos, isHull, damage)
    if isHull then
        hitState.hullFlash = 1.0
    else
        hitState.shieldFlash = 1.0
    end
    local slot = hitState.arcs[hitState.nextIdx]
    hitState.nextIdx = (hitState.nextIdx % hitState.maxArcs) + 1
    slot.active = true
    slot.isHull = isHull == true
    slot.age = 0
    slot.duration = hitState.arcDur
    local dmg = damage or 20
    local norm = dmg / 60
    if norm < 0.35 then norm = 0.35 elseif norm > 1.0 then norm = 1.0 end
    slot.strength = norm
    if worldPos then
        slot.x = worldPos.x
        slot.y = worldPos.y
        slot.z = worldPos.z
        slot.hasPos = true
    else
        slot.hasPos = false
    end
end

--- Record an outgoing hit landed by the player ship for reticle hit-confirm pip.
---@param isHull boolean true when target hull took damage
---@param killed boolean|nil true when the hit destroyed the target
function RadialFlightHud.recordOutgoingHit(isHull, killed)
    hitState.confirmHull = isHull == true
    hitState.confirmKill = killed == true
    hitState.confirmDur = hitState.confirmKill and 0.32 or 0.18
    hitState.confirmAge = 0.0
end

---@param x number
---@param lo number
---@param hi number
---@return number
local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

---@param cur number
---@param target number
---@param rate number
---@param dt number
---@return number
local function damp(cur, target, rate, dt)
    if dt <= 0 then return target end
    local k = 1 - math.exp(-rate * dt)
    return cur + (target - cur) * k
end

---@param rgb UIRgbColor
---@param a? number
---@return Color
local function col(rgb, a)
    return E.rgb(rgb, clamp(a or 1, 0, 1))
end

---@param s number
local function defineLooks(s)
    if definedScale == s then return end
    definedScale = s
    for key, values in pairs(LOOKS) do
        ---@type table<string, number>
        local scaled = {}
        for param, val in pairs(values) do
            scaled[param] = SCALED_LOOK_PARAMS[param] and val * s or val
        end
        lookNames[key] = "radialFlightHud." .. key
        UICore.Look.define(lookNames[key], scaled)
    end
end

---@param cx number
---@param cy number
---@param r number
---@param startDeg number
---@param sweepDeg number
---@param width number
---@param rgb UIRgbColor
---@param alpha number
---@param look? string
---@param s number
local function drawArc(cx, cy, r, startDeg, sweepDeg, width, rgb, alpha, look, s)
    if sweepDeg <= 0.15 then return end
    Gui:arc(col(rgb, alpha), width * s, startDeg, sweepDeg)
    Gui:setFixedSize(2 * r * s, 2 * r * s)
    Gui:setPosition(cx - r * s, cy - r * s)
    Gui:setStrokeLook(lookNames[look or "arc"])
end

---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@param width number
---@param rgb UIRgbColor
---@param alpha number
---@param look? string
---@param s number
local function drawLine(x0, y0, x1, y1, width, rgb, alpha, look, s)
    local pad = (width + 4) * s
    local left = math.min(x0, x1) - pad
    local top  = math.min(y0, y1) - pad
    local w    = math.abs(x1 - x0) + 2 * pad
    local h    = math.abs(y1 - y0) + 2 * pad
    if w < 1 or h < 1 then return end
    Gui:strokeBetween(col(rgb, alpha), (x0 - left) / w, (y0 - top) / h, (x1 - left) / w, (y1 - top) / h, 0, width * s)
    Gui:setFixedSize(w, h)
    Gui:setPosition(left, top)
    Gui:setStrokeLook(lookNames[look or "tick"])
end

---@param cx number
---@param cy number
---@param rIn number
---@param rOut number
---@param deg number
---@param width number
---@param rgb UIRgbColor
---@param alpha number
---@param s number
local function drawTick(cx, cy, rIn, rOut, deg, width, rgb, alpha, s)
    -- 0 deg = up (12 o'clock), clockwise positive (matches Gui:arc)
    local a = deg * DEG
    local sa, ca = math.sin(a), -math.cos(a)
    drawLine(cx + sa * rIn * s, cy + ca * rIn * s, cx + sa * rOut * s, cy + ca * rOut * s, width, rgb, alpha, "tick", s)
end

---@param cx number
---@param cy number
---@param rPx number
---@param width number
---@param rgb UIRgbColor
---@param alpha number
---@param look? string
---@param s number
local function drawRing(cx, cy, rPx, width, rgb, alpha, look, s)
    if rPx < 2 then return end
    Gui:arc(col(rgb, alpha), width * s, 0, 360)
    Gui:setFixedSize(2 * rPx, 2 * rPx)
    Gui:setPosition(cx - rPx, cy - rPx)
    Gui:setStrokeLook(lookNames[look or "reticle"])
end

---@param str string
---@param x number
---@param y number
---@param size number
---@param fontName string
---@param rgb UIRgbColor
---@param alpha number
---@param align? string
---@param s number
local function drawText(str, x, y, size, fontName, rgb, alpha, align, s)
    local px = E.screenFontSize(size, s)
    local boxW = 180 * s
    local boxH = math.max(size * 1.6 * s, math.ceil(px * 1.35))
    local left = x
    if align == "right" then
        left = x - boxW
    elseif align == "center" then
        left = x - boxW * 0.5
    end
    Gui:beginStackContainer()
    Gui:setClipping(false)
    Gui:setFixedSize(boxW, boxH)
    Gui:setPosition(left, y - boxH * 0.5)
    Gui:textOutlined(
        str,
        Cache.Font(fontName, px),
        col(rgb, alpha),
        NO_OUTLINE,
        E.alpha(HALO_COL, HALO_COL.a * clamp(alpha, 0, 1))
    )
    Gui:setAlignment(
        align == "right" and AlignHorizontal.Right
            or (align == "center" and AlignHorizontal.Center or AlignHorizontal.Left),
        AlignVertical.Center
    )
    Gui:endContainer()
end

function RadialFlightHud.render()
    local game = Meridian
    if not (game and game.playerShip and game.playerShip:isValid())
        or game.playerDead
        or (game.isFlightHudVisible and not game:isFlightHudVisible()
            or (not game.isFlightHudVisible and (game.docked or game.hudHidden))) then
        return
    end
    -- Let dedicated scenarios with their own HUD (e.g. SensorTestbed) own the centre
    if game.scenario and game.scenario.hud then return end

    local now = game.simTime or 0
    local dt = lastTime and clamp(now - lastTime, 0, 0.1) or 0.016
    lastTime = now
    clock = clock + dt

    local s = E.hudScale()
    defineLooks(s)

    local W, H = Window:width(), Window:height()
    local cx, cy = W * 0.5, H * 0.5
    local ship = game.playerShip
    ---@cast ship Entity

    -- Gather live ship telemetry
    local defense = ship:get(ConstructComponents.Defense)
    local maxSh = defense and defense:getMaxShield() or 0
    local curSh = defense and defense:getCurrentShield() or 0
    local shFrac = maxSh > 0 and clamp(curSh / maxSh, 0, 1) or 0

    local health = ship:get(CoreComponents.Health)
    local maxHu = health and health:getMaxHealth() or 1
    local curHu = health and math.max(0, health:getCurrentHealth()) or 0
    local huFrac = maxHu > 0 and clamp(curHu / maxHu, 0, 1) or 0

    local speed = ShipFlightSystem:getSpeed(ship) or 0
    local drive = ship:get(ConstructComponents.TravelDrive)
    local dState = drive and drive:getState() or "idle"
    local travel = dState == "active" or dState == "decelerating"
    local maxV = Config.game.shipFlight.maxSpeedGame or 1
    local boostV = maxV * 3
    local topV = math.max(maxV * GravityWellSystem:getMaxDriveSpeed(), boostV * 1.001)
    ---@type number
    local spFrac
    if speed <= maxV then
        spFrac = 0.60 * (speed / math.max(1e-6, maxV))
    elseif speed <= boostV then
        spFrac = 0.60 + 0.20 * ((speed - maxV) / math.max(1e-6, boostV - maxV))
    else
        spFrac = 0.80 + 0.20 * clamp(math.log(speed / boostV) / math.log(topV / boostV), 0, 1)
    end
    spFrac = clamp(spFrac, 0, 1)
    local boosting = not travel and speed > maxV * 1.05

    local cloak = game.cloak
    local maxCloak = Config.game.cloak and Config.game.cloak.maxCharge or 1
    local cloakFrac = cloak and clamp((cloak.charge or 0) / math.max(1e-4, maxCloak), 0, 1) or 1
    local showCloak = cloak and (cloak.active or cloakFrac < 0.995)

    -- Smooth interpolation for silky bar motion
    dispShield = damp(dispShield, shFrac, 14, dt)
    dispHull   = damp(dispHull,   huFrac, 14, dt)
    dispSpeed  = damp(dispSpeed,  spFrac, 16, dt)
    dispCloak  = damp(dispCloak,  cloakFrac, 14, dt)
    if hitState.shieldFlash > 0 then
        hitState.shieldFlash = math.max(0, hitState.shieldFlash - dt / hitState.flashDur)
    end
    if hitState.hullFlash > 0 then
        hitState.hullFlash = math.max(0, hitState.hullFlash - dt / hitState.flashDur)
    end
    if hitState.confirmDur > 0 then
        hitState.confirmAge = hitState.confirmAge + dt
        if hitState.confirmAge >= hitState.confirmDur then
            hitState.confirmAge = 0
            hitState.confirmDur = 0
        end
    end

    local pulse = 0.72 + 0.28 * math.sin(clock * 6.5)

    Gui:beginStackContainer()
    Gui:setClipping(false)

    -- 1. Crisp SDF virtual steering reticle (replaces legacy pixelated DrawEx.Ring)
    if game.player and game.player:isPiloting() and not game.player.mouseSteeringOff
        and not game.player.freeCursorHeld
        and (Config.game.shipFlight.chaseSteering or "virtual") == "virtual"
        and not FreeLook.held
        and not AutoPilotSystem:isActive(ship) then
        local sx, sy, dead = ShipFlightSystem:stick(ship)
        local stickR = H * (Config.game.shipFlight.stickRadius or 0.22)
        local deadR = math.max(5 * s, dead * stickR)
        -- Subtle inner deadzone ring + 4 delicate crosshair hairline ticks
        drawRing(cx, cy, deadR, 1.1, COL_RETICLE, 0.34, "reticle", s)
        for _, deg in ipairs({ 0, 90, 180, 270 }) do
            local a = deg * DEG
            local sa, ca = math.sin(a), -math.cos(a)
            drawLine(
                cx + sa * (deadR + 3 * s), cy + ca * (deadR + 3 * s),
                cx + sa * (deadR + 8 * s), cy + ca * (deadR + 8 * s),
                1.0, COL_RETICLE, 0.28, "tick", s
            )
        end
        -- Very subtle outer boundary ring
        drawRing(cx, cy, stickR, 0.9, COL_RETICLE, 0.08, "tick", s)

        local mag = math.sqrt(sx * sx + sy * sy)
        local live = mag >= dead
        local px, py = cx + sx * stickR, cy - sy * stickR
        if live then
            drawLine(cx, cy, px, py, 1.15, COL_RETICLE, 0.30, "reticle", s)
        end
        local pipR = (live and 3.4 or 2.5) * s
        Gui:circle(col(live and COL_STICK_ON or COL_RETICLE, live and 0.92 or 0.55), live)
        Gui:setFixedSize(2 * pipR, 2 * pipR)
        Gui:setPosition(px - pipR, py - pipR)
    end

    -- Place Shield, Hull, Speed and Cloak arcs right on the outer steering
    -- circle while preserving their physical arc length (matching the larger
    -- circle's curvature).
    local stickR = H * (Config.game.shipFlight.stickRadius or 0.22)
    local arcR = math.max(ARC_RADIUS, stickR / math.max(0.01, s))
    local spanScale = ARC_RADIUS / arcR
    local sideSpan  = SIDE_SPAN * spanScale
    local speedSpan = SPEED_SPAN * spanScale
    local depth     = GravityWellSystem:playerDepth()
    local showWell  = depth >= 0.01
    local cloakR    = showWell and (arcR + 28) or (arcR + 14)
    local cloakSpan = CLOAK_SPAN * (CLOAK_RADIUS / cloakR)
    local radialTopY = cy - (arcR + 14 + 14 + 10) * s
    local radialBottomY = cy + (arcR + SPEED_TEXT_GAP + 12) * s

    -- 2. Left Arc: SHIELD (fills bottom -> top)
    local shStart = 270 - sideSpan * 0.5
    drawArc(cx, cy, arcR, shStart, sideSpan, TROUGH_WIDTH, COL_TROUGH, TROUGH_ALPHA, "trough", s)
    -- Subtle quarter graduation ticks on the outer rim
    for _, f in ipairs({ 0.25, 0.50, 0.75 }) do
        drawTick(cx, cy, arcR + 4.5, arcR + 8.0, shStart + sideSpan * f, 1.0, COL_TICK, 0.25, s)
    end
    local shFlash = hitState.shieldFlash
    if maxSh > 0 and dispShield > 0.004 then
        local low = shFrac < 0.22
        local shCol = low and COL_SHD_LOW or COL_SHIELD
        local shSweep = sideSpan * dispShield
        drawArc(cx, cy, arcR, shStart, shSweep, ARC_WIDTH + shFlash * 1.4,
            shCol, low and (0.90 * pulse) or 0.94, (low or shFlash > 0.05) and "arcWarn" or "arc", s)
        if shFlash > 0.01 then
            drawArc(cx, cy, arcR, shStart, shSweep, ARC_WIDTH + 1.6,
                COL_TICK, 0.58 * shFlash, "arcWarn", s)
        end
    elseif shFlash > 0.01 then
        drawArc(cx, cy, arcR, shStart, sideSpan, ARC_WIDTH + 1.0,
            COL_SHIELD, 0.45 * shFlash, "arcWarn", s)
    end
    local shPct = maxSh > 0 and string.format("%d%%", math.floor(shFrac * 100 + 0.5)) or "—"
    local sideX = arcR + 18
    local sideLabelPx = E.screenFontSize(E.MIN_DESIGN_PX, s)
    local sideValuePx = E.screenFontSize(14, s)
    local sideSep = math.max(15 * s, math.ceil((sideLabelPx + sideValuePx) * 0.5) + 2)
    local sideLabelOff = sideSep * (8 / 15)
    local sideValueOff = sideSep * (7 / 15)
    drawText("SHIELD", cx - sideX * s, cy - sideLabelOff, E.MIN_DESIGN_PX, LABEL_FONT, COL_LABEL, 0.72, "right", s)
    drawText(shPct, cx - sideX * s, cy + sideValueOff, 14, VALUE_FONT, COL_SHIELD, maxSh > 0 and 0.95 or 0.45, "right", s)

    -- 3. Right Arc: HULL (fills bottom -> top)
    local huTop = 90 - sideSpan * 0.5
    local huBot = 90 + sideSpan * 0.5
    local huCrit = huFrac < 0.25
    local huLow  = huFrac < 0.50
    local huCol  = huCrit and COL_HULL_BAD or (huLow and COL_HULL_MID or COL_HULL_OK)
    drawArc(cx, cy, arcR, huTop, sideSpan, TROUGH_WIDTH, COL_TROUGH, TROUGH_ALPHA, "trough", s)
    for _, f in ipairs({ 0.25, 0.50, 0.75 }) do
        drawTick(cx, cy, arcR + 4.5, arcR + 8.0, huBot - sideSpan * f, 1.0, COL_TICK, 0.25, s)
    end
    local huFlash = hitState.hullFlash
    if dispHull > 0.004 then
        local sweep = sideSpan * dispHull
        drawArc(cx, cy, arcR, huBot - sweep, sweep, ARC_WIDTH + huFlash * 1.4,
            huFlash > 0.05 and COL_HULL_BAD or huCol,
            huCrit and (0.95 * pulse) or 0.94,
            (huCrit or huFlash > 0.05) and "arcWarn" or "arc", s)
        if huFlash > 0.01 then
            drawArc(cx, cy, arcR, huBot - sweep, sweep, ARC_WIDTH + 1.8,
                COL_TICK, 0.52 * huFlash, "arcWarn", s)
        end
    end

    -- 3b. Directional incoming-damage SDF arcs (inner ring around reticle)
    local eye = CameraManager and CameraManager.getEye and CameraManager:getEye() or nil
    local viewRot = CameraManager and CameraManager.getViewRot and CameraManager:getViewRot() or nil
    local camRight = viewRot and viewRot.getRight and viewRot:getRight() or (CameraManager and CameraManager.getRight and CameraManager:getRight() or nil)
    local camUp = viewRot and viewRot.getUp and viewRot:getUp() or nil
    local camFwd = viewRot and viewRot.getForward and viewRot:getForward() or nil
    local dmgR = arcR - 14
    for i = 1, hitState.maxArcs do
        local entry = hitState.arcs[i]
        if entry.active then
            entry.age = entry.age + dt
            if entry.age >= entry.duration then
                entry.active = false
            elseif entry.hasPos and eye and camRight and camUp then
                local bearing = RadialFlightHud.computeBearingDeg(eye, camRight, camUp, camFwd, entry)
                local fade = (1.0 - entry.age / entry.duration) ^ 1.6
                local hitCol = entry.isHull and COL_HULL_BAD or COL_SHIELD
                local span = hitState.arcSpan * (0.85 + 0.30 * entry.strength)
                drawArc(cx, cy, dmgR, bearing - span * 0.5, span, 3.6 + 1.2 * entry.strength,
                    hitCol, 0.92 * fade, "arcWarn", s)
            end
        end
    end

    -- 3c. Outgoing hit-confirmation reticle pip (4 diagonal SDF ticks)
    if hitState.confirmDur > 0 then
        local fade = clamp(1.0 - hitState.confirmAge / hitState.confirmDur, 0, 1)
        local pipCol = (hitState.confirmHull or hitState.confirmKill) and COL_HULL_BAD or COL_SHIELD
        local rIn = (hitState.confirmKill and 7.0 or 5.5) * s
        local rOut = (hitState.confirmKill and 14.5 or 11.5) * s
        local width = hitState.confirmKill and 1.9 or 1.4
        local alpha = (hitState.confirmKill and 0.96 or 0.86) * fade
        for _, deg in ipairs({ 45, 135, 225, 315 }) do
            local a = deg * DEG
            local sa, ca = math.sin(a), -math.cos(a)
            drawLine(
                cx + sa * rIn, cy + ca * rIn,
                cx + sa * rOut, cy + ca * rOut,
                width, pipCol, alpha, "arcWarn", s
            )
        end
    end
    local huPct = string.format("%d%%", math.floor(huFrac * 100 + 0.5))
    drawText("HULL", cx + sideX * s, cy - sideLabelOff, E.MIN_DESIGN_PX, LABEL_FONT, COL_LABEL, 0.72, "left", s)
    drawText(huPct, cx + sideX * s, cy + sideValueOff, 14, VALUE_FONT, huCol, 0.95, "left", s)

    local spRight = 180 - speedSpan * 0.5
    local spLeft  = 180 + speedSpan * 0.5
    if dState ~= "charging" then warpPhase = 0 end
    if dState == "charging" and drive then
        -- 4. Bottom Arc, while the drive charges: the CHARGE (from the middle
        -- outwards), in place of the speed
        local progress = clamp(drive:getChargeProgress(), 0, 1)
        drawArc(cx, cy, arcR, spRight, speedSpan, TROUGH_WIDTH, COL_TROUGH, TROUGH_ALPHA, "trough", s)
        if progress > 0.004 then
            local sweep = speedSpan * progress
            warpPhase = warpPhase + dt * (2.5 + 3.5 * progress)
            local blink = 0.86 + 0.14 * math.sin(warpPhase)
            drawArc(cx, cy, arcR, 180 - sweep * 0.5, sweep, ARC_WIDTH, COL_WARP, 0.95 * blink, "arcWarn", s)
        end
        drawText(string.format("Warp charging  %d%%", math.floor(progress * 100)),
            cx, cy + (arcR + SPEED_TEXT_GAP) * s, 13, VALUE_FONT, COL_WARP, 0.95, "center", s)
    else
        -- 4. Bottom Arc: SPEED (fills left -> right)
        local spCol = travel and COL_SP_WARP or (boosting and COL_SP_BOOST or COL_SP_NORM)
        drawArc(cx, cy, arcR, spRight, speedSpan, TROUGH_WIDTH, COL_TROUGH, TROUGH_ALPHA, "trough", s)
        -- Threshold ticks at max speed (60%) and boost cap (80%)
        drawTick(cx, cy, arcR + 4.0, arcR + 8.0, spLeft - speedSpan * 0.60, 1.0, COL_TICK, 0.30, s)
        drawTick(cx, cy, arcR + 4.0, arcR + 8.0, spLeft - speedSpan * 0.80, 1.0, COL_SP_BOOST, 0.45, s)
        if dispSpeed > 0.004 then
            local sweep = speedSpan * dispSpeed
            drawArc(cx, cy, arcR, spLeft - sweep, sweep, ARC_WIDTH,
                spCol, 0.94, (travel or boosting) and "arcWarn" or "arc", s)
        end

        local speedTxt = UniverseScaleConfig:formatSpeed(speed)
        if travel then
            speedTxt = speedTxt .. "  Warp"
        elseif boosting then
            speedTxt = speedTxt .. "  Boost"
        end
        drawText(speedTxt, cx, cy + (arcR + SPEED_TEXT_GAP) * s, 13, VALUE_FONT, spCol, 0.95, "center", s)
    end

    -- 4b. Top Arc: the gravity WELL the ship is in, filling left -> right
    -- as it sinks. Colour carries the threshold: teal while it is free,
    -- amber from the depth it can be interdicted at (the track is tinted
    -- the same way, so the line shows before it is reached)
    if showWell then
        local wellSpan = WELL_SPAN * spanScale
        local wLeft = -wellSpan * 0.5
        local line = clamp(Config.game.gravityWells.interdiction.minDepth, 0, 1)
        local lineAt = wLeft + wellSpan * line
        drawArc(cx, cy, arcR, wLeft, wellSpan * line, TROUGH_WIDTH, COL_WELL, WELL_TINT, "trough", s)
        drawArc(cx, cy, arcR, lineAt, wellSpan * (1 - line), TROUGH_WIDTH, COL_WELL_DEEP, WELL_TINT, "trough", s)
        local fill = clamp(depth, 0, 1)
        drawArc(cx, cy, arcR, wLeft, wellSpan * math.min(fill, line), ARC_WIDTH, COL_WELL, 0.92, "arc", s)
        if fill > line then
            drawArc(cx, cy, arcR, lineAt, wellSpan * (fill - line), ARC_WIDTH, COL_WELL_DEEP, 0.92, "arc", s)
        end
        local wellCol = fill > line and COL_WELL_DEEP or COL_WELL
        drawText(string.format("%d%%", math.floor(fill * 100 + 0.5)),
            cx, cy - (arcR + 14) * s, 11, VALUE_FONT, wellCol, 0.92, "center", s)
    end

    -- 5. Top Micro-Arc: CLOAK charge (only shown when cloaked or recharging)
    if cloak and showCloak then
        local cStart = -cloakSpan * 0.5
        drawArc(cx, cy, cloakR, cStart, cloakSpan, 4.2, COL_TROUGH, TROUGH_ALPHA, "trough", s)
        if dispCloak > 0.004 then
            local sweep = cloakSpan * dispCloak
            drawArc(cx, cy, cloakR, -sweep * 0.5, sweep, 3.0,
                COL_CLOAK, cloak.active and 0.95 or 0.65, cloak.active and "arc" or "tick", s)
        end
        drawText(cloak.active and "CLOAKED" or "CLOAK", cx, cy - (cloakR + 14) * s,
            E.MIN_DESIGN_PX, LABEL_FONT, COL_CLOAK, cloak.active and 0.95 or 0.65, "center", s)
        local cloakBoxH = math.max(E.MIN_DESIGN_PX * 1.6 * s, math.ceil(E.screenFontSize(E.MIN_DESIGN_PX, s) * 1.35))
        radialTopY = math.min(radialTopY, cy - (cloakR + 14) * s - math.max(10 * s, cloakBoxH * 0.5))
    end

    -- 4c. Top-Center Alert Banner: prominent red interdiction warning near the
    -- gravity well arc so it is immediately readable in combat.
    local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
    local interdict = TravelDriveSystem.activeInterdiction()
    if interdict then
        local alertPulse = 0.72 + 0.28 * math.sin((Engine:getTime() or 0) * 8.0)
        local bw = math.floor(230 * s)
        local padX = math.floor(10 * s)
        local padY = math.floor(5 * s)
        local spacing = math.floor(2 * s)
        local borderW = math.max(1, math.floor(2 * s))
        local titlePx = E.screenFontSize(15, s)
        local whoPx = E.screenFontSize(12, s)
        local titleFont = Cache.Font(LABEL_FONT, titlePx)
        local whoFont = Cache.Font(VALUE_FONT, whoPx)
        local minBh = math.ceil(titlePx * 1.25) + math.ceil(whoPx * 1.25) + 2 * padY + spacing + 2 * borderW
        local bh = math.max(math.floor(44 * s), minBh)
        local bx = math.floor(cx - bw * 0.5)
        local bannerBottom = cy - (arcR + 30) * s
        if cloak and showCloak then
            bannerBottom = math.min(bannerBottom, radialTopY - 8 * s)
        end
        local by = math.floor(bannerBottom - bh)
        local innerW = math.max(0, bw - 2 * padX - 2 * borderW)
        local whoText = E.truncate(tostring(interdict.who or "Hostile"), whoFont, innerW)
        Gui:beginStackContainer()
        Gui:setPosition(bx, by)
        Gui:setFixedSize(bw, bh)
        Gui:setClipping(true)
        Gui:setBackgroundColor(E.alpha(C.error, 0.28 * alertPulse))
        Gui:setBorderWidth(borderW)
        Gui:setBorderColor(E.alpha(C.error, 0.95 * alertPulse))
        Gui:setPadding(padX, padY)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setSpacing(spacing)
        Gui:text("Warp Interdicted", titleFont, C.error)
        Gui:text(whoText, whoFont, E.alpha(C.textBright, 0.96))
        Gui:endContainer()
        Gui:endContainer()
        radialTopY = math.min(radialTopY, by)
    end

    -- 6. Center HUD Weapon Range & Falloff Readout (shown when a targeted
    -- enemy is close enough to matter: within 2.5x weapon envelope or 150 km).
    if game.weaponMounts then
        local mounts = game:weaponMounts()
        local best = nil
        for _, m in ipairs(mounts) do
            if m.distance and (m.optimal or m.maxRange) then
                if not best or (m.hitPct or 0) > (best.hitPct or 0)
                    or ((m.hitPct or 0) == (best.hitPct or 0)
                        and ((m.optimal or 0) + (m.falloff or 0)) > ((best.optimal or 0) + (best.falloff or 0))) then
                    best = m
                end
            end
        end
        if best and best.distance then
            local opt = best.optimal or best.maxRange or 1.0
            local fall = best.falloff or 0
            local envelope = math.max(opt + fall, best.maxRange or opt, 0.5)
            local showLimit = math.max(envelope * 2.5, 15.0)
            if best.distance <= showLimit then
                local band = best.rangeBand or "OUT"
                local bandCol = band == "OPTIMAL" and COL_SHIELD
                    or (band == "FALLOFF" and COL_HULL_MID or COL_HULL_BAD)
                local distStr = UniverseScaleConfig:formatDistance(best.distance)
                local readout = (band == "OPTIMAL" or band == "FALLOFF")
                    and string.format("%s  ·  %d%%", distStr, best.hitPct or 0)
                    or (distStr .. "  ·  OUT")

                local ry = cy + (arcR + SPEED_TEXT_GAP + 22) * s

                -- Clean 2-zone Optimal (teal) + Falloff (gold) bar with target distance pip
                local barW = math.floor(144 * s)
                local barH = math.max(3, math.floor(4 * s))
                local bx = math.floor(cx - barW * 0.5)
                local by = math.floor(ry - barH * 0.5)
                local barMax = envelope * 1.25
                local optW = math.max(2, math.floor(barW * clamp(opt / barMax, 0, 1)))
                local fallW = math.max(0, math.floor(barW * clamp((opt + fall) / barMax, 0, 1)) - optW)
                local pipX = math.floor(barW * clamp(best.distance / barMax, 0, 1))

                Gui:beginStackContainer()
                Gui:setPosition(bx, by)
                Gui:setFixedSize(barW, barH)
                Gui:setBackgroundColor(E.alpha(C.white, 0.14))
                -- Optimal segment (teal)
                Gui:beginStackContainer()
                Gui:setPosition(0, 0)
                Gui:setFixedSize(optW, barH)
                Gui:setBackgroundColor(col(COL_SHIELD, 0.80))
                Gui:endContainer()
                -- Falloff segment (gold)
                if fallW > 0 then
                    Gui:beginStackContainer()
                    Gui:setPosition(optW, 0)
                    Gui:setFixedSize(fallW, barH)
                    Gui:setBackgroundColor(col(COL_HULL_MID, 0.72))
                    Gui:endContainer()
                end
                -- Target distance pip
                local pipH = math.max(8, math.floor(10 * s))
                Gui:beginStackContainer()
                Gui:setPosition(math.max(0, math.min(barW - 2, pipX - 1)), math.floor((barH - pipH) * 0.5))
                Gui:setFixedSize(math.max(2, math.floor(2.5 * s)), pipH)
                Gui:setBackgroundColor(E.alpha(C.white, 0.98))
                Gui:endContainer()
                Gui:endContainer()

                drawText(readout, cx, ry + 15 * s, 12, VALUE_FONT, bandCol, 0.96, "center", s)
                radialBottomY = math.max(radialBottomY, ry + 26 * s)
            end
        end
    end

    local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
    HudLanes.reserveCenterRadialTop(radialTopY)
    HudLanes.reserveCenterRadialBottom(radialBottomY)

    Gui:endContainer()
    Gui:setPosition(0, 0)
    Gui:setPercentSize(100, 100)
end

--- How far down the screen (window pixels) the radial HUD's lowest text
--- reaches, for the status lines and notifications to start below it.
---@param H number window height
---@param s number the HUD scale (as `hudScale` gives it)
---@return number
function RadialFlightHud.bottomY(H, s)
    local stickR = H * (Config.game.shipFlight.stickRadius or 0.22)
    local arcR = math.max(ARC_RADIUS, stickR / math.max(0.01, s))
    return H * 0.5 + (arcR + SPEED_TEXT_GAP + 12) * s
end

--- How far up the screen (window pixels) the radial HUD reaches: the top
--- of the cloak's label over its arc.
---@param H number window height
---@param s number the HUD scale
---@return number
function RadialFlightHud.topY(H, s)
    local stickR = H * (Config.game.shipFlight.stickRadius or 0.22)
    local arcR = math.max(ARC_RADIUS, stickR / math.max(0.01, s))
    return H * 0.5 - (arcR + 14 + 14 + 10) * s
end

return RadialFlightHud

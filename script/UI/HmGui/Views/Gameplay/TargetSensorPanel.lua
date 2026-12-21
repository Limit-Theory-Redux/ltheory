-- Bottom-right target sensor readout: text and thin bars over the bottom
-- strip, no box (the Edge look). Replaces the large circular SensorHud
-- stand-in during live Meridian flight; hidden when nothing is targeted.

local Cache             = require("Render.Cache")
local SensorModel       = require("Modules.Sensors.SensorModel")
local Motion            = require("UI.HmGui.Components.Motion")
local SensorText        = require("Modules.Sensors.SensorText")
local MeridianSensors   = require("Modules.Sensors.MeridianSensors")
local SignalTracker     = require("Modules.Sensors.SignalTracker")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Hologram          = require("Render.Hologram")
local HologramStyle     = require("UI.HmGui.Styles.HologramStyle")
local CoreComponents    = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderComp        = require("Modules.Rendering.Components").Render
local ControlsHelp      = require("Input.ControlsHelp")
local GeneralActions    = require("Input.ActionBindings.GeneralActions")

local TargetSensorPanel = {}
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")

local E          = require("UI.HmGui.Styles.EdgeStyle")
local WHITE      = E.color.text
local GREY       = E.color.sub
local DIM        = E.color.dim
local ACCENT     = E.color.teal
local HEADER_BG  = Color(0, 0, 0, 0)
local RULE       = E.color.hair
local TROUGH     = E.color.track
local SHIELD_COL = E.color.teal
local HULL_OK    = E.color.sub
local HULL_MID   = E.color.gold
local HULL_BAD   = E.color.hostile
local UNKNOWN    = E.color.gold
local SCAN_COL   = E.color.sub
local WARN_COL   = E.color.hostile

local STANDING_COLORS = {
    owned    = E.color.teal,
    friendly = E.color.friendly,
    neutral  = E.color.sub,
    hostile  = E.color.hostile,
}
local STANDING_LABELS = {
    owned    = "OWNED",
    friendly = "FRIENDLY",
    neutral  = "NEUTRAL",
    hostile  = "HOSTILE",
}
local CLASS_NAMES = { "FIGHTER", "FRIGATE", "CAPITAL SHIP" }
local SHIP_ICONS  = { "fighter", "corvette", "capital-ship" }
local KIND_ICONS  = {
    station  = "station",
    asteroid = "asteroid",
    planet   = "planet-rocky",
    star     = "star",
    wreck    = "beacon",
    anomaly  = "wormhole",
}
local ACTIVITY_LABELS = {
    idle   = "IDLE",
    thrust = "THRUSTING",
    firing = "WEAPONS HOT",
    cloak  = "CLOAKED",
}

local WIDTH = 320
local INNER = WIDTH - 2

---@type table<string, Tex2D>
local iconCache = {}

---@param name string
---@return Tex2D|nil
local function iconTexture(name)
    local tex = iconCache[name]
    if not tex then
        local src = Tex2D.Load("map-icon/" .. name)
        if not src then return nil end
        local sz = src:getSize()
        tex = Tex2D.Create(math.floor(sz.x), math.floor(sz.y), TexFormat.RGBA8, { mips = true })
        tex:setDataBytes(src:getDataBytes(PixelFormat.RGBA, DataFormat.U8), PixelFormat.RGBA, DataFormat.U8)
        tex:genMipmap()
        iconCache[name] = tex
    end
    return tex
end

---@param o SensorObject
---@return string
local function iconNameFor(o)
    if o.kind == "ship" then
        return SHIP_ICONS[SensorModel.shipClass(o)] or "fighter"
    end
    return KIND_ICONS[o.kind] or "beacon"
end

local function hudScale()
    return math.max(0.7, math.min(1.3, Window:height() / 1080)) * GameState.ui.hudScale
end

---@param name string
---@param size number
---@return Font
local function font(name, size)
    return Cache.Font(name, size) --[[@as Font]]
end

---@param str string|nil
---@param max integer
---@return string
local function clip(str, max)
    str = tostring(str or "")
    if #str <= max then return str end
    return str:sub(1, max - 1) .. "…"
end

---@param c Color
---@param a number
---@return Color
local function withAlpha(c, a)
    return Color(c.r, c.g, c.b, a)
end

---@param label string
---@param frac number|nil
---@param fillCol Color
---@param valueText string
---@param stale? boolean
local function drawBar(label, frac, fillCol, valueText, stale)
    -- eased, so a hit (or a new target) slides the bar rather than jumping
    frac = Motion.ease(Motion.key("tsp." .. label), math.max(0, math.min(1, frac or 0)))
    local barCol = stale and DIM or fillCol
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(INNER)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(8)

    Gui:beginStackContainer()
    Gui:setFixedWidth(60)
    Gui:text(label:upper(), font("RobotoMedium", 10), DIM)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    local barW = INNER - 60 - 46 - 16
    Gui:beginStackContainer()
    Gui:setFixedSize(barW, 2)
    Gui:setBackgroundColor(TROUGH)
    if frac > 0.005 then
        Gui:beginStackContainer()
        Gui:setFixedSize(math.max(2, math.floor(barW * frac + 0.5)), 2)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setBackgroundColor(withAlpha(barCol, stale and 0.55 or 0.92))
        Gui:endContainer()
    end
    Gui:endContainer()

    Gui:beginStackContainer()
    Gui:setFixedWidth(46)
    Gui:text(valueText, font("FiraMono", 11), stale and DIM or WHITE)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()

    Gui:endContainer()
end

local function drawRule()
    Gui:beginStackContainer()
    Gui:setFixedSize(INNER, 1)
    Gui:setBackgroundColor(RULE)
    Gui:endContainer()
end

local function formatMw(mw)
    if not mw or mw <= 0 then return "0 MW" end
    if mw >= 1000 then return string.format("%.1f GW", mw / 1000) end
    if mw >= 10 then return string.format("%d MW", math.floor(mw + 0.5)) end
    return string.format("%.1f MW", mw)
end

local HOLO_BOX_H = 124
local HOLO_SIZE  = 112
local HOLO_BG    = E.color.glass

local Holo = {
    views = {
        ship = { view = "side", faceGain = 0.45, edgeGain = 0.72, edgeAngle = 40 },
        station = { view = "quarter", faceGain = 0.40, edgeGain = 0.75, edgeAngle = 40 },
    },
    turnRate = 2.0,
    flash = 0.30,
    meshLists = setmetatable({}, { __mode = "k" }) --[[@as table<MeshWithMaterial[], Mesh[]>]],
    state = nil,
}

---@param o SensorObject
---@return Mesh[]|nil
local function meshesOf(o)
    local entity = o.entity
    if not entity or not entity:isValid() then return nil end
    local rend = entity:get(RenderComp)
    local list = rend and rend:getMeshes()
    if not list or #list == 0 then return nil end
    local meshes = Holo.meshLists[list]
    if not meshes then
        meshes = {}
        for i, entry in ipairs(list) do meshes[i] = entry.mesh end
        Holo.meshLists[list] = meshes
    end
    return meshes
end

---@param o SensorObject
---@param frame UISensorFrame|nil
---@return UIRotationMatrix3x3|nil
local function attitudeOf(o, frame)
    if not frame then return nil end
    local rbCmp = o.entity and o.entity:isValid() and o.entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return nil end
    local q = rb:getRot()
    local theirs = { q:getRight(), q:getUp(), q:getForward() }
    local ours = { frame.right, frame.up, frame.forward }
    ---@type number[]
    local m = {}
    for i = 1, 3 do
        for j = 1, 3 do
            local sign = (i == 3) ~= (j == 3) and -1 or 1
            local a, b = ours[i], theirs[j]
            m[(i - 1) * 3 + j] = sign * (a.x * b.x + a.y * b.y + a.z * b.z)
        end
    end
    return m
end

---@param m UIRotationMatrix3x3|nil
---@param t number
---@return UIRotationMatrix3x3|nil
local function partway(m, t)
    if not m or t <= 0.001 then return nil end
    if t >= 0.999 then return m end
    ---@type number
    local w0
    ---@type number
    local x0
    ---@type number
    local y0
    ---@type number
    local z0
    local trace = m[1] + m[5] + m[9]
    if trace > 0 then
        local k = math.sqrt(trace + 1) * 2
        w0, x0, y0, z0 = 0.25 * k, (m[8] - m[6]) / k, (m[3] - m[7]) / k, (m[4] - m[2]) / k
    elseif m[1] > m[5] and m[1] > m[9] then
        local k = math.sqrt(1 + m[1] - m[5] - m[9]) * 2
        w0, x0, y0, z0 = (m[8] - m[6]) / k, 0.25 * k, (m[2] + m[4]) / k, (m[3] + m[7]) / k
    elseif m[5] > m[9] then
        local k = math.sqrt(1 + m[5] - m[1] - m[9]) * 2
        w0, x0, y0, z0 = (m[3] - m[7]) / k, (m[2] + m[4]) / k, 0.25 * k, (m[6] + m[8]) / k
    else
        local k = math.sqrt(1 + m[9] - m[1] - m[5]) * 2
        w0, x0, y0, z0 = (m[4] - m[2]) / k, (m[3] + m[7]) / k, (m[6] + m[8]) / k, 0.25 * k
    end
    local sign = w0 < 0 and -1 or 1
    local w1, x1, y1, z1 = 1 + (w0 * sign - 1) * t, x0 * sign * t, y0 * sign * t, z0 * sign * t
    local len = math.sqrt(w1 * w1 + x1 * x1 + y1 * y1 + z1 * z1)
    local w, x, y, z = w1 / len, x1 / len, y1 / len, z1 / len
    return {
        1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y),
        2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x),
        2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y),
    }
end

---@param o SensorObject
---@param frame UISensorFrame|nil
---@param read integer
---@param ghost boolean
---@param stale boolean
---@param s number
local function drawTargetHologram(o, frame, read, ghost, stale, s)
    local view = o.kind == "station" and Holo.views.station
        or (o.kind == "ship" or o.kind == "wreck") and Holo.views.ship
    local meshes = view and meshesOf(o)
    if not view or not meshes then return end
    ---@cast view HologramView

    local now = Engine and Engine.getTime and Engine:getTime() or 0
    local st = Holo.state
    if not st or st.object ~= o then
        st = {
            object = o,
            holo = st and st.holo or Hologram.Create(),
            turned = 0,
            at = now,
            hitAt = -math.huge,
        }
        Holo.state = st
    end
    local dt = math.max(0, math.min(0.25, now - st.at))
    st.at = now

    local health = o.entity and o.entity:isValid() and o.entity:get(CoreComponents.Health)
    local hull = o.hull
    if hull == nil then
        hull = health and health:getCurrentHealth() / math.max(1e-6, health:getMaxHealth()) or 1
    end
    if st.hull and hull < st.hull - 1e-4 then st.hitAt = now end
    st.hull = hull

    if view == Holo.views.ship then
        if read >= 4 and not stale then st.attitude = attitudeOf(o, frame) end
        local want = (read >= 4 and st.attitude) and 1 or 0
        local step = dt * Holo.turnRate
        st.turned = want > st.turned and math.min(want, st.turned + step) or math.max(want, st.turned - step)
        local eased = st.turned * st.turned * (3 - 2 * st.turned)
        view.rotation = partway(st.attitude, eased)
    end

    local band = (ghost or o.kind == "wreck") and HologramStyle.bands.grey or HologramStyle.band(hull)
    local hit = math.max(0, 1 - (now - st.hitAt) / Holo.flash) ^ 2 * 0.8
    view.rim, view.fill = band.rim, band.fill
    view.flash, view.burst = hit, hit * 0.7
    view.brightness = ghost and 0.50 or stale and 0.72 or read >= 4 and 1.0 or 0.90
    view.time, view.pixelScale = now, s

    if not st.holo:draw(meshes, HOLO_SIZE * s, view) then return end

    Gui:beginStackContainer()
    Gui:setFixedSize(INNER, HOLO_BOX_H)
    Gui:setBackgroundColor(HOLO_BG)
    E.frost()
    Gui:setBorderWidth(1)
    Gui:setBorderColor(E.color.hair)
    Gui:setClipping(true)

    -- Live shield field + arc around the target hologram
    if o.shield ~= nil then
        HologramStyle.shieldRing(INNER * 0.5, HOLO_BOX_H * 0.5, HOLO_SIZE * 0.48, o.shield, 1)
    end

    Gui:image(st.holo:texture())
    Gui:setFixedSize(HOLO_SIZE, HOLO_SIZE)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

--- "key: value" lines, as the full scan and the analysis read them.
---@param lines string[]
---@param stale boolean|nil
local function drawReadout(lines, stale)
    for _, line in ipairs(lines) do
        local key, val = line:match("^([^:]+):%s*(.+)$")
        if key and val then
            Gui:beginStackContainer()
            Gui:setFixedWidth(INNER)
            Gui:text(key:upper(), font("RobotoMedium", 10), DIM)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:text(clip(val, 26), font("RobotoMedium", 12), stale and DIM or WHITE)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        else
            Gui:text(clip(line, 36), font("Roboto", 12), stale and DIM or GREY)
        end
    end
end

--- The scan's state for a track: its step's progress, its strength, what
--- it is doing, and what G and Z do now.
---@param game Meridian
---@param t SignalTrack
local function drawScanState(game, t)
    local stage, progress = SignalTracker.stageOf(t)
    local scanning = SignalTracker.scanning and SignalTracker:subject(game) == t
    if stage ~= "ANALYSED" then
        local strength = SignalTracker:strengthOf(game, t)
        local maxS = Config.game.sensors.scan.maxStrength
        drawBar("REACH", strength / maxS, strength > 0 and ACCENT or WARN_COL,
            strength > 0 and string.format("×%.1f", strength) or "WEAK", false)
        if stage == "SIGNAL" then
            local located = SignalTracker.locatedSigma(t)
            drawBar("FIX", located / math.max(located, t.sigma), scanning and SCAN_COL or GREY,
                string.format("%d%%", math.floor(100 * located / math.max(located, t.sigma) + 0.5)), false)
        else
            drawBar(stage == "LOCATED" and "ID" or "ANALYSE", progress, scanning and SCAN_COL or HULL_OK,
                string.format("%d%%", math.floor(progress * 100 + 0.5)), false)
        end
    end
    local status = scanning and SignalTracker.status or nil
    if status then
        Gui:text(clip(status, 44), font("Roboto", 11), SCAN_COL)
    end
    local wait = SignalTracker:pulseWait(game.simTime or 0)
    local scanKey = ControlsHelp.keyOf(GeneralActions.SensorScan) or "G"
    local pulseKey = ControlsHelp.keyOf(GeneralActions.SensorPulse) or "Z"
    ---@type string
    local baseHint
    if stage == "ANALYSED" then
        baseHint = "Fully analysed"
    elseif scanning then
        baseHint = string.format("%s: stop scan", scanKey)
    elseif stage == "IDENTIFIED" then
        baseHint = string.format("%s: analyse", scanKey)
    else
        baseHint = string.format("%s: scan", scanKey)
    end
    local hint = not t.identified
        and (baseHint .. (wait > 0 and string.format("  ·  %s in %ds", pulseKey, math.ceil(wait))
            or string.format("  ·  %s: pulse", pulseKey)))
        or baseHint
    if not scanning and SignalTracker.status and not t.identified then
        Gui:text(clip(SignalTracker.status, 44), font("Roboto", 11), DIM)
    end
    Gui:text(hint, font("FiraMono", 10), DIM)
end

local KIND_SIGNAL_ICONS = { ship = "fighter", station = "station", anomaly = "wormhole", salvage = "beacon",
    zone = "asteroid-field" }

--- The selected signal's card: what it is so far, where it may be, and the
--- scan.
---@param game Meridian
---@param t SignalTrack
local function drawSignalCard(game, t)
    local stage = SignalTracker.stageOf(t)
    local accent = t.identified and ACCENT or UNKNOWN
    local here = game:shipPosition()
    local est = SignalTracker.estimateOf(t)
    local d = (here and est) and math.sqrt((est.x - here.x) ^ 2 + (est.y - here.y) ^ 2 + (est.z - here.z) ^ 2)
        or t.distance

    local s = hudScale()
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:setPaddingEx(0, 0, 32, 28)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)

    Gui:beginStackContainer()
    Gui:setFixedSize(WIDTH, 26)
    Gui:setPadding(0, 2)
    Gui:setBackgroundColor(HEADER_BG)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(7)
    local tex = iconTexture(t.identified and KIND_SIGNAL_ICONS[t.kind] or "beacon")
    if tex then
        Gui:image(tex)
        Gui:setImageColor(withAlpha(accent, 0.95))
        Gui:setImageSmooth(true)
        Gui:setFixedSize(16, 16)
    end
    Gui:text(clip(t.label, 26), font("RobotoMedium", 14), WHITE)
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setPadding(0, 2)
    Gui:text(stage, font("FiraMono", 10), accent)
    Gui:endContainer()
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setPadding(0, 8)
    Gui:setSpacing(6)

    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER)
    Gui:text(t.identified and "CHARTED" or string.format("±%s", UniverseScaleConfig:formatDistance(t.sigma)),
        font("RobotoMedium", 11), accent)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(UniverseScaleConfig:formatDistance(d), font("FiraMono", 12), WHITE)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()

    drawRule()
    drawScanState(game, t)
    if t.analysed and #t.readout > 0 then
        drawRule()
        drawReadout(t.readout, false)
    end

    Gui:endContainer()
    local cardPos, cardSize = Gui:containerPos(), Gui:containerSize()
    local topY = (cardSize.y > 0) and cardPos.y or (Window:height() - (28 + 140) * s)
    HudLanes.reserveBottomRight(topY)
    Gui:endContainer()
    Gui:endContainer()
end

function TargetSensorPanel.render()
    local game = Meridian
    if not (game and game.playerShip and game.playerShip:isValid())
        or game.docked or game.playerDead or game.hudHidden
        or (game.mapMode or 0) ~= 0 or game.pauseMenuOpen then
        return
    end
    -- Only render in Meridian flight (scenarios with their own HUD keep theirs)
    if MeridianSensors.managedByScenario then return end

    -- A selected signal (Shift+Tab, the overview's Scan): its own card while
    -- unidentified (or while an active follow-up scan is running on it)
    local track = SignalTracker:subject(game)
    if track and SignalTracker.selected == track.key then
        if not track.identified or SignalTracker.scanning then
            drawSignalCard(game, track)
        else
            SignalTracker.selected = nil
        end
        return
    end

    local picture = MeridianSensors.lastPicture
    local target = picture and picture.target
    if not target or not target.contact then
        -- Beyond the sensor model's reach (a ship named by a long scan): the
        -- track's card
        if track then drawSignalCard(game, track) end
        return
    end

    local contact = target.contact
    local o = contact.object
    local tier = contact.reading.tier or 0
    local known = contact.known or 0
    local ghost = known >= 2 and tier < 1
    local stale = ghost or contact.stale
    local shown = math.max(tier, known)
    -- Every lock is made by name (the overview, the signal tracker, the
    -- hostile cycle): the pilot knows who it is, however faint its signal,
    -- so the card never calls it an unknown signal
    local lockedName = game.targetName
    if lockedName and not ghost then shown = math.max(shown, 2) end
    local read = math.max(target.read or 0, shown >= 3 and 3 or 0)

    local accent = shown <= 1 and UNKNOWN or (STANDING_COLORS[o.standing] or GREY)
    if ghost then accent = DIM end

    ---@type string
    local title
    if read >= 3 and o.name then
        title = o.name
    elseif lockedName then
        title = lockedName
    elseif shown >= 2 then
        if o.kind == "ship" then
            title = CLASS_NAMES[SensorModel.shipClass(o)] or "SHIP"
        else
            title = (SensorModel.kinds[o.kind] and SensorModel.kinds[o.kind].name or o.kind):upper()
        end
    else
        title = "UNKNOWN SIGNAL"
    end

    local standingText = shown >= 2 and (STANDING_LABELS[o.standing] or "NEUTRAL") or "UNRESOLVED"
    if ghost then standingText = "LAST KNOWN POSITION" end
    local badgeText = ghost and "GHOST" or (stale and string.format("T%d · STALE", shown) or string.format("T%d", shown))

    local s = hudScale()
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:setPaddingEx(0, 0, 32, 28)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)

    -- Header bar: icon + target name/class + tier badge
    Gui:beginStackContainer()
    Gui:setFixedSize(WIDTH, 26)
    Gui:setPadding(0, 2)
    Gui:setBackgroundColor(HEADER_BG)

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(7)
    if shown >= 2 then
        local tex = iconTexture(iconNameFor(o))
        if tex then
            Gui:image(tex)
            Gui:setImageColor(withAlpha(accent, ghost and 0.65 or 0.95))
            Gui:setImageSmooth(true)
            Gui:setFixedSize(16, 16)
        end
    end
    Gui:text(clip(title, 22), font("RobotoMedium", 14), ghost and GREY or WHITE)
    Gui:endContainer()

    -- Right-aligned tier pill
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setPadding(0, 2)
    Gui:text(badgeText, font("FiraMono", 10), accent)
    Gui:endContainer()

    Gui:endContainer()

    -- Body
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setPadding(0, 8)
    Gui:setSpacing(6)

    -- Standing + distance
    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER)
    Gui:text(standingText, font("RobotoMedium", 11), accent)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(SensorText.distance(contact.distance), font("FiraMono", 12), WHITE)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()

    -- Live telemetry at T3+ (3D Hologram, Shield, Hull, Power & Activity)
    if read >= 3 then
        drawTargetHologram(o, picture and picture.frame or nil, read, ghost, stale, s)
        if o.shield ~= nil then
            drawBar("SHIELD", o.shield, SHIELD_COL, string.format("%d%%", math.floor(o.shield * 100 + 0.5)), stale)
        end
        if o.hull ~= nil then
            local huCol = o.hull < 0.25 and HULL_BAD or (o.hull < 0.50 and HULL_MID or HULL_OK)
            drawBar("HULL", o.hull, huCol, string.format("%d%%", math.floor(o.hull * 100 + 0.5)), stale)
        end

        Gui:beginStackContainer()
        Gui:setFixedWidth(INNER)
        Gui:text("PWR  " .. formatMw(o.mw), font("FiraMono", 11), stale and DIM or GREY)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        if o.kind == "ship" then
            local act = ACTIVITY_LABELS[o.activity or "idle"] or "IDLE"
            local actCol = (o.activity == "firing" and HULL_BAD)
                or (o.activity == "cloak" and ACCENT)
                or (stale and DIM or GREY)
            Gui:text(act, font("RobotoMedium", 10), actCol)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        end
        Gui:endContainer()
    elseif shown == 1 then
        local pulseKey = ControlsHelp.keyOf(GeneralActions.SensorPulse) or "Z"
        Gui:text(string.format("Unclassified passive signature — close in or pulse (%s)", pulseKey),
            font("Roboto", 11), DIM)
    end

    -- The scan (SignalTracker) and the echo the sensor model reads
    drawRule()
    if track then
        drawScanState(game, track)
    end
    if target.reading then
        drawBar("ECHO", target.progress or 0, SCAN_COL,
            string.format("%d%%", math.floor((target.progress or 0) * 100 + 0.5)), false)
    elseif read < 4 then
        local snr = target.echo and target.echo.snr or 0
        local barFrac = math.max(0, math.min(1, math.log10(math.max(1, snr)) / 6))
        local ready = target.echo and target.echo.level > read
        drawBar("ECHO", barFrac, ready and ACCENT or DIM,
            ready and string.format("T%d RDY", target.echo.level) or "WEAK", false)
    end

    if picture and picture.scanning and tier >= 1 and (o.kind == "ship" or o.kind == "station") then
        Gui:text("Active beam detected by target", font("Roboto", 11), WARN_COL)
    end

    -- What a full read and the analysis found
    if read >= 4 and o.contents and #o.contents > 0 and not (track and track.analysed) then
        drawRule()
        drawReadout(o.contents, stale)
    end
    if track and track.analysed and #track.readout > 0 then
        drawRule()
        drawReadout(track.readout, false)
    end

    Gui:endContainer()
    local panelPos, panelSize = Gui:containerPos(), Gui:containerSize()
    local topY = (panelSize.y > 0) and panelPos.y or (Window:height() - (28 + 220) * s)
    HudLanes.reserveBottomRight(topY)
    Gui:endContainer()
    Gui:endContainer()
end

return TargetSensorPanel

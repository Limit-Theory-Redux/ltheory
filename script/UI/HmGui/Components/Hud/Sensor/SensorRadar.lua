-- The radar, at the bottom centre: a small disc tilted well away from the
-- viewer with the ship in the middle, nose up, distance on a log scale (50 m
-- at the centre, 100 km at the rim), a faint wedge for what's in view. A
-- contact's foot sits on the disc at its bearing, on a stick up to it above
-- the ship's plane or a dashed one down below it; it shows as a dot (a ship's
-- as big as its class; a station a ring with a dot, a planet a ring), a
-- yellow blob at L1. Dashed rings show where the target would turn L2, L3 and
-- L4 in open space; a ring round the disc bulges where signals come from. How
-- far the ship is heard is a dashed ring (a white one further out while it
-- scans or pulses); while its cloak runs, a filled ring in the cloak's colour is
-- how close others still find it; its heat an arc round it; ripples over a contact mean it
-- heard the last pulse. What the sensor knew of a contact stays: while it
-- senses less, the dot fades and an arc round it closes as the knowledge
-- ages; lost, a dashed ring stays where it was last seen. A rock is on the
-- radar only as the target.
--
-- Focused (`hud:setFocused`, `hud:toggleFocus`), the radar grows and tilts
-- toward top-down, and its contacts show as their map icons; given a
-- `focusKey`, a small button beside the rim shows that key, lit while it's
-- focused. It moves between the two over a fraction of a second.

local SensorKinds = require("Modules.Sensors.SensorKinds")
local SensorPicture = require("Modules.Sensors.SensorPicture")
local SensorText = require("Modules.Sensors.SensorText")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local DEG, STALE_FULL = Style.DEG, Style.STALE_FULL
local clamp, wrapDegrees, lerp = Style.clamp, Style.wrapDegrees, Style.lerp
local contactColor, hullIcon, ghostAlpha = Style.contactColor, Style.hullIcon, Style.ghostAlpha

-- Geometry, in pixels on a 1920 x 1080 screen.
-- The radar compact and focused: its centre, radius and tilt (0 = top-down).
-- Focused, its signal ring (bulges and all) stays clear of the crosshair
-- above it and of the screen's bottom edge below it.
local RADAR = {
    compact = { x = 960, y = 978, r = 80, tilt = 62 * DEG },
    focused = { x = 960, y = 812, r = 230, tilt = 32 * DEG },
    depth = 7, -- perspective, in radii
}
-- Focusing
local FOCUS = {
    time = 0.3, -- seconds the radar takes to focus or go back
    -- focused, how much bigger the rings and blobs round its contacts are, and
    -- how much smaller (in radar radii) your ship, your heat and the signal
    -- ring's distance from the rim, so they keep about their size on screen
    grow = 2,
    shrink = 0.55,
    button = { gap = 34, r = 11 }, -- the focus button: right of the rim, its radius
    keycap = { w = 18, h = 16 },   -- the key's cap under the button
    rimLabelLowest = 1070,         -- the rim's distance label's lowest baseline, clear of the screen's bottom
}
-- Focused, a contact's icon on the radar (longer side, 1080p pixels); a ship's by its hull's size group
-- (small, medium, large)
local RADAR_ICON = { ship = { 16, 19, 23 }, station = 21, asteroid = 12, planet = 24, star = 20 }
local RADAR_MIN, RADAR_MAX = 50, 1e5 -- metres at the radar's centre and at its rim
local SIGNAL_RING = 1.1              -- the signal ring's radius, in radar radii
local SIGNAL_BULGE = 0.3             -- how far a strong signal bulges it out
local HEAT_RING = 0.17               -- the heat arc round the ship, in radar radii
local TIER_RING_ALPHA = { [2] = 0.35, [3] = 0.45, [4] = 0.55 } -- brighter toward the middle
local PULSE_RING_TIME = 1.2          -- seconds the pulse ring takes to reach the rim and fade
local PULSE_SHOUT_TIME = 4           -- seconds the pulse's footprint stays up
local ECHO_FADE_TIME = 5             -- a blob seen by its pulse echo alone fades over its last seconds
-- Strokes per closed curve on the radar; each is bent to follow the curve
local SEGMENTS = { rim = 24, tier = 20, signal = 60, heat = 16, disc = 24 }
-- Dashes, in pixels: on and off
local GHOST_DASH, TIER_DASH, BELOW_DASH = { 2, 2 }, { 2, 5 }, { 2, 2 }
local SHIP_DOT = { 2.3, 3, 3.8 } -- a ship's dot on the radar by its hull's size group (small, medium, large), radius
local RADAR_BLOB, MERGED_RADAR_BLOB = 8, 11
local TARGET_RING = 7.5 -- the ring round the target, radius

--- Where a distance sits on the radar, 0 (centre) to 1 (rim).
local function radarRadius(d)
    local lo, hi = math.log10(RADAR_MIN), math.log10(RADAR_MAX)
    return clamp((math.log10(math.max(1, d)) - lo) / (hi - lo), 0, 1)
end

-- The radar's place, radius and tilt this frame: compact, focused or on its
-- way between them (focusRadar).
local radar = { x = RADAR.compact.x, y = RADAR.compact.y, r = RADAR.compact.r, tilt = RADAR.compact.tilt,
    cosTilt = math.cos(RADAR.compact.tilt), sinTilt = math.sin(RADAR.compact.tilt) }

--- Puts the radar `focus` of the way (0 to 1, eased in and out) from compact
--- to focused. Returns the eased focus, how much bigger the marks round its
--- contacts are, and how much smaller your ship and heat are in radar radii.
local function focusRadar(focus)
    local t = focus * focus * (3 - 2 * focus)
    local from, to = RADAR.compact, RADAR.focused
    radar.x, radar.y = lerp(from.x, to.x, t), lerp(from.y, to.y, t)
    radar.r, radar.tilt = lerp(from.r, to.r, t), lerp(from.tilt, to.tilt, t)
    radar.cosTilt, radar.sinTilt = math.cos(radar.tilt), math.sin(radar.tilt)
    return t, lerp(1, FOCUS.grow, t), lerp(1, FOCUS.shrink, t)
end

--- A point in the radar's space (x right, y ahead, h up from the disc, in
--- radar radii) in screen pixels at 1080p, through the disc's tilt and
--- perspective.
local function onRadar(x, y, h)
    h = h or 0
    local ct, st = radar.cosTilt, radar.sinTilt
    local Y, Z = y * ct + h * st, -y * st + h * ct
    local p = RADAR.depth / (RADAR.depth - Z)
    return radar.x + radar.r * x * p, radar.y - radar.r * Y * p
end

--- A contact's icon size on the focused radar: ships and wrecks by their hull's size group (`icon`,
--- from `hullIcon`), a kind without a size of its own as the smallest ship.
local function radarIconSize(o, icon)
    local size = RADAR_ICON[o.kind]
    if type(size) == "number" then return size end
    return RADAR_ICON.ship[icon and icon.group] or RADAR_ICON.ship[1]
end

--- A curve's place on the screen at angle `a`: `radius` radar radii out, a number (a ring) or by the angle.
local function curveAt(radius, a)
    local r = type(radius) == "number" and radius or radius(a)
    return onRadar(r * math.sin(a), r * math.cos(a))
end

--- The curve's direction on the screen at `a`, in degrees (y down: clockwise grows), from a little (`d`) each way.
local function curveHeading(radius, a, d)
    local x0, y0 = curveAt(radius, a - d)
    local x1, y1 = curveAt(radius, a + d)
    return math.atan2(y1 - y0, x1 - x0) / DEG
end

-- The strokes of each ring drawn last, by its name: most of them lie where they lay in the frame before.
local rings = {}

--- A curve's strokes into `out`: each one's ends and its bend, five numbers.
local function curveStrokes(out, radius, segments, from, to)
    local step = (to - from) / segments
    local x0, y0 = curveAt(radius, from)
    local h0 = curveHeading(radius, from, 0.05 * step)
    for i = 1, segments do
        local a = from + i * step
        local x1, y1 = curveAt(radius, a)
        local h1 = curveHeading(radius, a, 0.05 * step)
        local k = 5 * (i - 1)
        out[k + 1], out[k + 2], out[k + 3], out[k + 4], out[k + 5] = x0, y0, x1, y1, wrapDegrees(h1 - h0)
        x0, y0, h0 = x1, y1, h1
    end
end

--- A curve on the radar's plane, from angle `from` to `to` (radians, 0 ahead,
--- growing clockwise): `radius` in radar radii, a number (a ring) or by the angle. Each stroke is bent by
--- the turn of the curve's direction between its ends, so a few dozen strokes
--- follow the curve smoothly. `name` keeps a ring's strokes until it or the radar changes.
local function radarCurve(name, P, c, alpha, width, radius, segments, look, from, to, dash)
    from, to = from or 0, to or 2 * math.pi
    local ring = rings[name]
    if not ring then
        ring = { strokes = {} }
        rings[name] = ring
    end
    local strokes = ring.strokes
    if type(radius) ~= "number" or ring.radius ~= radius or ring.to ~= to or ring.from ~= from
        or ring.segments ~= segments or ring.x ~= radar.x or ring.y ~= radar.y or ring.r ~= radar.r
        or ring.tilt ~= radar.tilt then
        curveStrokes(strokes, radius, segments, from, to)
        ring.radius, ring.segments, ring.from, ring.to = radius, segments, from, to
        ring.x, ring.y, ring.r, ring.tilt = radar.x, radar.y, radar.r, radar.tilt
    end
    for k = 1, 5 * segments, 5 do
        P.line(c, alpha, width, strokes[k], strokes[k + 1], strokes[k + 2], strokes[k + 3], look, strokes[k + 4], dash)
    end
end

--- A wedge of the radar's disc, from angle `from` to `to` (radians, 0 ahead,
--- clockwise), out to radius r: a fan of triangles.
local function radarFan(P, c, alpha, r, from, to, steps)
    local cx, cy = onRadar(0, 0)
    local px, py = onRadar(r * math.sin(from), r * math.cos(from))
    for i = 1, steps do
        local a = from + (to - from) * i / steps
        local qx, qy = onRadar(r * math.sin(a), r * math.cos(a))
        P.triangle(c, alpha, cx, cy, px, py, qx, qy)
        px, py = qx, qy
    end
end

--- A lost contact (a ghost) on the radar: a dashed ring in its colour `c`.
local function radarGhost(ctx, c, x, y, alpha)
    ctx.painter.arc(c, 0.9 * alpha, 1.2, x, y, 3.5 * ctx.grow, 0, 360, "line", GHOST_DASH)
end

--- A contact on the radar: a dot (a ship's as big as its class, a station a
--- ring round a dot, a planet a ring), in its colour `c` at alpha `a`. `icon`:
--- its hull icon (`hullIcon`), which sizes a ship's dot; any other kind
--- without one gets the smallest ship's.
local function radarDot(ctx, o, x, y, c, a, icon)
    local round = ctx.painter.round
    if o.kind == "planet" then
        round("ring", c, a, x, y, 4.5)
    elseif o.kind == "station" then
        round("ring", c, a, x, y, 3.2)
        round("circle", c, a, x, y, 1.4)
    elseif o.kind == "star" then
        round("circle", c, a, x, y, 3, true)
    elseif o.kind == "asteroid" then
        round("circle", c, a, x, y, 1.8)
    else
        local r = SHIP_DOT[icon and icon.group] or SHIP_DOT[1]
        round("circle", c, (o.kind == "wreck" and 0.6 or 1) * a, x, y, r)
    end
end

--- The disc: its fill, rim and middle ring, the cross through it, a wedge
--- about as wide as the camera's view ahead, and your ship in the middle,
--- nose up.
local function drawDisc(ctx)
    local P, style, shrink = ctx.painter, ctx.style, ctx.shrink
    radarFan(P, style.hud, 0.04, 1, 0, 2 * math.pi, SEGMENTS.disc)
    radarCurve("rim", P, style.hud, 0.9, 1.4, 1, SEGMENTS.rim, "neon")
    radarCurve("middle", P, style.hud, 0.26, 1, 0.5, SEGMENTS.tier)

    local x0, y0 = onRadar(-1, 0)
    local x1, y1 = onRadar(1, 0)
    P.line(style.hud, 0.16, 1, x0, y0, x1, y1)
    x0, y0 = onRadar(0, -1)
    x1, y1 = onRadar(0, 1)
    P.line(style.hud, 0.16, 1, x0, y0, x1, y1)

    local half = math.atan(math.tan(math.rad(CameraManager:getFov()) / 2) * ctx.W / ctx.H)
    radarFan(P, style.cyan, 0.06, 1, -half, half, 6)

    local nx, ny = onRadar(0, 0.1 * shrink)
    local lx, ly = onRadar(-0.065 * shrink, -0.06 * shrink)
    local rx, ry = onRadar(0.065 * shrink, -0.06 * shrink)
    P.triangle(style.pale, 0.95, nx, ny, rx, ry, lx, ly)
end

-- The target's rings, by tier
local TIER_RINGS = { [2] = "tier2", [3] = "tier3", [4] = "tier4" }

--- Where the target would turn L2, L3 and L4 in open space (L1: the signal
--- ring): a dashed ring each, brighter toward the middle.
local function drawTierRings(ctx)
    local g = ctx.target.ranges
    for tier = 2, 4 do
        local d = tier == 2 and g.classify or tier == 3 and g.identify or g.scan4
        if d > RADAR_MIN and d <= RADAR_MAX then
            radarCurve(TIER_RINGS[tier], ctx.painter, ctx.style.hud, TIER_RING_ALPHA[tier], 1, radarRadius(d),
                SEGMENTS.tier, "line", nil, nil, TIER_DASH)
        end
    end
end

-- The heard rings' dash, which moves
local heardDash = { 5, 5, 0 }

--- How far you're heard: a dashed ring at your power draw's reach, and a
--- white one further out while a scan or a pulse shouts.
local function drawHeard(ctx)
    local P, style, picture = ctx.painter, ctx.style, ctx.picture
    heardDash[3] = -ctx.clock * 10
    radarCurve("heard", P, style.pale, 0.4, 1.1, radarRadius(picture.heardWithin), SEGMENTS.rim, "line", nil, nil,
        heardDash)
    local shout = picture.scanning and 1 or math.max(0, math.min(1, PULSE_SHOUT_TIME - picture.pulseAge))
    if shout > 0 then
        radarCurve("shout", P, style.white, 0.75 * shout, 1.5, radarRadius(picture.pulseHeardWithin), SEGMENTS.rim,
            "line", nil, nil, heardDash)
    end
end

--- While your cloak runs: a ring, its inside filled, from within which other ships still find you.
local function drawFound(ctx)
    local P, style, r = ctx.painter, ctx.style, radarRadius(ctx.picture.foundWithin)
    radarFan(P, style.cloak, 0.1, r, 0, 2 * math.pi, SEGMENTS.disc)
    radarCurve("found", P, style.cloak, 0.95, 1.4, r, SEGMENTS.rim, "neon")
end

--- Your heat: an arc round your ship, as long as you're hot, pulsing white
--- while it blooms.
local function drawHeat(ctx)
    local picture, style = ctx.picture, ctx.style
    local col = picture.bloom and style.white or style.pale
    local glow = picture.bloom and (0.7 + 0.3 * math.sin(ctx.clock * 6)) or 0.8
    local around = HEAT_RING * ctx.shrink
    radarCurve("heatRing", ctx.painter, col, 0.18, 2.4, around, SEGMENTS.heat)
    radarCurve("heat", ctx.painter, col, glow, 2, around, SEGMENTS.heat, "neon", -math.pi,
        -math.pi + picture.heat * 2 * math.pi)
end

-- The signal ring now: its radius, how far a full signal bulges it and how wide (degrees), and each heard
-- object's bulge, `bumps` of them: its bearing and how much of a full one it is.
local signal = { ring = 1, bulge = 0, width = 1, bumps = 0, bearing = {}, high = {} }

--- The signal ring's radius at angle `a`: the highest bulge there.
local function signalRadius(a)
    local deg, m, width = a / DEG, 0, signal.width
    local bearing, high = signal.bearing, signal.high
    for i = 1, signal.bumps do
        local top = high[i]
        if top > m then
            local x = wrapDegrees(deg - bearing[i]) / width
            -- Five widths off nothing is left of a bulge
            if x * x < 25 then m = math.max(m, top * math.exp(-x * x)) end
        end
    end
    return signal.ring + signal.bulge * m
end

--- Where signals come from: a ring round the disc with a bulge per heard
--- object, as wide as the sensor is coarse.
local function drawSignalRing(ctx)
    local picture, shrink = ctx.picture, ctx.shrink
    signal.width = 2 + 12 * math.sqrt(picture.dials.resolution)
    local n = 0
    for _, c in ipairs(picture.objects) do
        local p = c.reading.passive
        if not p.surroundings.blocked and p.snr > 0.05 then
            n = n + 1
            signal.bearing[n], signal.high[n] = c.bearing, clamp(math.log10(1 + p.snr) / 4, 0, 1)
        end
    end
    signal.bumps = n
    signal.ring, signal.bulge = 1 + (SIGNAL_RING - 1) * shrink, SIGNAL_BULGE * shrink
    radarCurve("signalRing", ctx.painter, ctx.style.hud, 0.2, 1, signal.ring, SEGMENTS.tier)
    radarCurve("signal", ctx.painter, ctx.style.cyan, 0.75, 1, signalRadius, SEGMENTS.signal, "neon")
end

--- Where a contact sits: its direction scaled to its distance on the log
--- scale. Its foot on the disc at its bearing and the contact itself up (or
--- down) its stick, in screen pixels, and its height over the disc.
local function contactPlace(c)
    local rr, el, b = radarRadius(c.distance), c.elevation * DEG, c.bearing * DEG
    local flat, h = rr * math.cos(el), rr * math.sin(el)
    local fx, fy = onRadar(flat * math.sin(b), flat * math.cos(b))
    local x, y = onRadar(flat * math.sin(b), flat * math.cos(b), h)
    return fx, fy, x, y, h
end

--- A contact only heard (L1): a yellow blob, bigger for several merged;
--- full while it's heard, fading over its last seconds when only a pulse
--- echo shows it.
local function drawBlob(ctx, c, x, y)
    local r, clock = c.reading, ctx.clock
    local fade = (c.shared or r.passive.snr >= 1) and 1 or clamp(c.echo / ECHO_FADE_TIME, 0.25, 1)
    ctx.painter.blob(ctx.style.unknown, fade, x + 1.5 * math.sin(clock * 1.7 + c.index * 2.1),
        y + 1 * math.cos(clock * 1.3 + c.index),
        (r.count > 1 and MERGED_RADAR_BLOB or RADAR_BLOB) * ctx.grow)
end

--- A classed contact in its colour `col`: a dot, or focused its map icon;
--- one fades into the other on the way. Fainter while it's `stale` (it knew
--- more of it before).
local function drawDotOrIcon(ctx, c, x, y, col)
    local o = c.object
    local icon = hullIcon(o)
    local stale = c.stale
    local dot, iconAlpha = 1 - ctx.fe, ctx.fe
    if dot > 0 then radarDot(ctx, o, x, y, col, (stale and 0.55 or 0.95) * dot, icon) end
    if iconAlpha > 0 then
        local wreck = o.kind == "wreck" and 0.6 or 1
        ctx.painter.contactIcon(o, x, y, radarIconSize(o, icon), col,
            (stale and 0.55 or 0.95) * wreck * iconAlpha, (stale and 0.2 or 0.5) * iconAlpha, icon)
    end
end

--- Round a contact: how old what it knows is (an arc that closes as it
--- ages), a ping over it when it heard your pulse, and on the target a ring
--- and, while you scan it, the scan's dashed line out from your ship.
local function drawContactRings(ctx, c, x, y, alpha)
    local P, style, grow, picture = ctx.painter, ctx.style, ctx.grow, ctx.picture
    if c.stale or c.ghost then
        P.arc(style.pale, 0.6 * alpha, 1, x, y, 6 * grow, 0, 360 * math.min(1, c.age / STALE_FULL))
    end
    if c.heardPulse then
        P.icon("ping", x, y - 12 * grow, 7 * math.sqrt(grow), style.white,
            0.95 * math.min(1, PULSE_SHOUT_TIME - picture.pulseAge))
    end
    if c.object == ctx.targetObject then
        P.arc(style.white, 0.9 * alpha, 1, x, y, TARGET_RING * grow, 0, 360, "neon")
        if picture.scanning and c.reading.tier >= 1 then
            local cx, cy = onRadar(0, 0)
            P.line(style.white, 0.8, 1.3, cx, cy, x, y, "line", 0, { 3, 5, -ctx.clock * 30 })
        end
    end
end

--- The radio waves round a contact that another ship of the player's tells of: outside its blob, its
--- dot or its icon, and outside the target's ring.
local function drawWaves(ctx, c, x, y, col, shown)
    local o, grow = c.object, ctx.grow
    local icon, r = hullIcon(o), RADAR_BLOB * grow * 1.4
    if shown > 1 then
        local dot = o.kind == "station" and 3.2 or SHIP_DOT[icon and icon.group] or SHIP_DOT[1]
        r = lerp(dot * 2.1, radarIconSize(o, icon) * 0.66, ctx.fe)
    end
    if o == ctx.targetObject then r = math.max(r, TARGET_RING * grow + 2.5) end
    ctx.painter.waves(col, 0.95, x, y, r)
end

--- A contact on its stick (dashed when it's below your plane), its mark and
--- the rings round it.
local function drawContact(ctx, c)
    local P, shown = ctx.painter, SensorPicture.tierKnown(c)
    local col = contactColor(c.object, shown)
    local alpha = c.ghost and ghostAlpha(c) or 1
    local fx, fy, x, y, h = contactPlace(c)
    if math.abs(y - fy) > 2 then
        P.line(col, (h < 0 and 0.4 or 0.55) * alpha, 1, fx, fy, x, y, "line", 0, h < 0 and BELOW_DASH or nil)
    end
    P.round("circle", col, 0.45 * alpha, fx, fy, 1.4)

    if c.ghost then
        radarGhost(ctx, col, x, y, alpha)
    elseif shown <= 1 then
        drawBlob(ctx, c, x, y)
    else
        drawDotOrIcon(ctx, c, x, y, col)
    end
    if c.shared then drawWaves(ctx, c, x, y, col, shown) end
    drawContactRings(ctx, c, x, y, alpha)
end

--- The rim's distance under the disc (on the screen), and focused the
--- middle ring's.
local function drawDistances(ctx)
    local P, style, fe = ctx.painter, ctx.style, ctx.fe
    local lx, ly = onRadar(0, -1.18)
    P.text(SensorText.distance(RADAR_MAX), lx, math.min(ly + 13, FOCUS.rimLabelLowest), 10, style.hud, 0.85, "center")
    if fe > 0 then
        local mx, my = onRadar(0.5, 0)
        local middle = 10 ^ ((math.log10(RADAR_MIN) + math.log10(RADAR_MAX)) / 2)
        P.text(SensorText.distance(middle), mx + 4, my - 4, 10, style.hud, 0.75 * fe, "left")
    end
end

--- The focus button right of the rim, lit while focused: a small radar disc
--- that flips up with the radar, a contact on its stick, and the focus key
--- on a keycap under it.
local function drawFocusButton(ctx)
    local P, style, focus = ctx.painter, ctx.style, ctx.focus
    local rx = onRadar(1, 0)
    local _, nearY = onRadar(0, -1)
    local bx, by, br = rx + FOCUS.button.gap, nearY - 6, FOCUS.button.r
    local c = focus.on and style.white or style.hud
    P.round("circle", style.hud, focus.on and 0.25 or 0.08, bx, by, br)
    P.arc(c, focus.on and 0.95 or 0.6, 1.3, bx, by, br, 0, 360, "neon")
    local flat, disc = 2.6 + 2 * ctx.fe, {}
    for i = 0, 16 do
        local a = i / 16 * 2 * math.pi
        disc[#disc + 1] = { bx + 6 * math.cos(a), by + 2 + flat * math.sin(a) }
    end
    P.polyline(c, 0.9, 1.2, disc)
    P.line(c, 0.9, 1.2, bx + 2, by + 1, bx + 2, by - 5)
    P.round("circle", c, 0.95, bx + 2, by - 5.5, 1.5)
    local kw, kh = FOCUS.keycap.w, FOCUS.keycap.h
    local ky = by + br + 6
    P.polyline(style.hud, 0.6, 1, { { bx - kw / 2, ky }, { bx + kw / 2, ky }, { bx + kw / 2, ky + kh },
        { bx - kw / 2, ky + kh }, { bx - kw / 2, ky } })
    P.text(focus.key, bx, ky + kh + 4, 18, style.pale, 0.9, "center") -- low: a backtick sits high on its line
end

local SensorRadar = {
    FOCUS_TIME = FOCUS.time,
    focus = focusRadar,
}

--- Whether a contact is on the radar: one that is heard, or a ghost where it
--- was last seen. A star, a planet or a moon leaves no ghost (it is still where
--- it was), and a rock isn't on it at all, unless it is the target.
---@param c SensorContact
---@param isTarget boolean
---@return boolean
function SensorRadar.shows(c, isTarget)
    local heard = SensorPicture.tierNow(c) >= 1
    if isTarget then return heard or c.ghost end
    if c.object.kind == "asteroid" then return false end
    return heard or (c.ghost and not SensorKinds[c.object.kind].natural)
end

--- Draws the radar, its rings and the focus button for `ctx`: the frame's picture,
--- painter, scale, window size, clock and focus, and `ax`, `ay`, the window pixel
--- that 1080p 0, 0 lands on (at its default place: the bottom centre's).
function SensorRadar.render(ctx)
    local picture = ctx.picture
    ctx.painter.anchor(ctx.ax, ctx.ay)
    drawDisc(ctx)
    if ctx.target then drawTierRings(ctx) end
    drawHeard(ctx)
    if picture.foundWithin then drawFound(ctx) end
    if picture.heat > 0.005 then drawHeat(ctx) end
    if picture.pulseAge < PULSE_RING_TIME then -- the pulse's ring, running out to the rim
        radarCurve("pulse", ctx.painter, ctx.style.white, 0.9 * (1 - picture.pulseAge / PULSE_RING_TIME), 1.4,
            math.min(1, picture.pulseAge), SEGMENTS.rim, "neon")
    end
    drawSignalRing(ctx)
    for _, c in ipairs(picture.objects) do
        if SensorRadar.shows(c, c.object == ctx.targetObject) then drawContact(ctx, c) end
    end
    drawDistances(ctx)
    if ctx.focus.key then drawFocusButton(ctx) end
end

--- The compact radar's centre, which goes to the element's place.
SensorRadar.MIDDLE = { RADAR.compact.x, RADAR.compact.y }

return SensorRadar

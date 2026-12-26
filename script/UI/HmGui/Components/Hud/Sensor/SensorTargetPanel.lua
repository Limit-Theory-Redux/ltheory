-- The target panel, at the bottom right: a hologram circle that fills in as
-- the sensor learns more, like the HUD vision's target panel. The panel is the
-- target's health: icons and standing colours stay out of it until L3 brings
-- the hologram. Static without a contact, a yellow blob at L1, faint static at
-- L2, its hologram (Render/Hologram) with its shields (the ring's lit arc),
-- power and activity at L3: a ship side on, nose up, a station from the front
-- right. Brighter at L4 with what the full scan read beside it, a ship turned
-- to show how it lies relative to you. Anything without a hologram (not a
-- ship or a station, or no mesh yet) shows a wireframe of its kind. Above the
-- panel: the distance from L1; from L2 its icon in its standing colour, its
-- class, and its standing; from L3 its name, and a ship's faction, captain and
-- what it does. Under it from L3, a ship's or a station's shield and hull as numbers,
-- as on your ship's panel. A scan's
-- progress runs round the rim; the echo fills a meter under it with a notch
-- for L3 and one for L4; chevrons ask to get closer when it's too weak to read
-- more; ripples show the target hears the scan.

local SensorModel = require("Modules.Sensors.SensorModel")
local SensorText = require("Modules.Sensors.SensorText")
local HologramStyle = require("UI.HmGui.Styles.HologramStyle")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
local TargetHologram = require("UI.HmGui.Components.Hud.Sensor.TargetHologram")

local DEG, STALE_FULL, clamp = Style.DEG, Style.STALE_FULL, Style.clamp
local contactColor, hullIcon, classOf = Style.contactColor, Style.hullIcon, Style.classOf

local PANEL = { x = 1720, y = 858, r = 128 } -- the HUD vision's target panel
local PANEL_BLOB, MERGED_PANEL_BLOB = 36, 46
local ECHO_METER = { from = 158.4, sweep = 43.2, gap = 16 } -- the echo meter's arc under the panel (degrees, 0 = up)
local ACTIVITY_ICONS = { thrust = "flame", firing = "aim", cloak = "eyeOff" }
-- The title's lines over the panel: the lowest one's baseline over the panel's top (`last`), the step up
-- to the next (`line`, and `first` up to the name), their text sizes, and the widest a line may be.
local TITLE = { last = 22, line = 14, first = 18, size = 13, small = 12, crew = 11, icon = 13, width = 270 }
-- The shield and hull under the panel: your ship's panel's heights and sizes, further apart, clear of
-- the echo meter's notches.
local READOUT = { gap = 25, dx = 80, label = 11, value = 23 }
-- The kinds that have a standing, and shield and hull numbers under the panel.
local HAS_STANDING = { ship = true, station = true }

--- The hologram stand-in: a wireframe per kind, in radii of the panel's
--- figure (y down), with a few lines inside. `round` draws a circle first.
local SILHOUETTES = {
    station = { lines = { { 0, -0.9, 0, 0.9 }, { -0.78, -0.45, 0.78, 0.45 }, { -0.78, 0.45, 0.78, -0.45 } } },
    asteroid = {
        outline = {
            { -0.2, -0.85 }, { 0.45, -0.7 }, { 0.85, -0.15 }, { 0.7, 0.5 }, { 0.15, 0.85 }, { -0.55, 0.7 },
            { -0.85, 0.1 }, { -0.7, -0.5 },
        },
        lines = { { -0.3, -0.2, -0.1, -0.1 }, { 0.2, 0.3, 0.4, 0.35 } },
    },
    planet = {
        round = 0.85,
        lines = { { -0.85, 0, 0.85, 0 }, { -0.7, -0.45, 0.7, -0.45 }, { -0.7, 0.45, 0.7, 0.45 } },
    },
    star = { round = 0.55, rays = true },
    wreck = {
        outline = {
            { -0.15, -0.95 }, { 0.25, -0.95 }, { 0.3, -0.1 }, { 0.05, 0.05 }, { 0.35, 0.2 }, { 0.3, 0.95 },
            { -0.2, 0.95 }, { -0.25, 0.25 }, { 0, 0.1 }, { -0.2, -0.05 },
        },
        lines = { { -0.5, -0.4, -0.25, -0.35 }, { 0.4, 0.5, 0.6, 0.6 } },
    },
    class1 = {
        outline = {
            { 0, -0.95 }, { 0.25, -0.2 }, { 0.85, 0.55 }, { 0.2, 0.45 }, { 0, 0.75 }, { -0.2, 0.45 },
            { -0.85, 0.55 }, { -0.25, -0.2 },
        },
        lines = { { 0, -0.6, 0, 0.5 } },
    },
    class2 = {
        outline = { { -0.18, -0.95 }, { 0.18, -0.95 }, { 0.25, 0.85 }, { -0.25, 0.85 } },
        lines = {
            { -0.55, -0.35, -0.25, -0.35 }, { 0.25, -0.35, 0.55, -0.35 }, { -0.55, 0.25, -0.25, 0.25 },
            { 0.25, 0.25, 0.55, 0.25 },
        },
    },
    class3 = {
        outline = {
            { 0, -0.95 }, { 0.35, -0.6 }, { 0.4, 0.7 }, { 0.2, 0.95 }, { -0.2, 0.95 }, { -0.4, 0.7 },
            { -0.35, -0.6 },
        },
        lines = { { -0.35, -0.2, 0.35, -0.2 }, { -0.4, 0.3, 0.4, 0.3 } },
    },
}
SILHOUETTES.station.outline = {} -- a hexagon, its spokes corner to corner
for i = 0, 5 do
    local a = (i * 60 + 30) * DEG
    SILHOUETTES.station.outline[i + 1] = { 0.9 * math.cos(a), 0.9 * math.sin(a) }
end

--- What a full-scan line is about, as an icon; the words before its colon
--- are left out then.
local function contentIcon(line)
    local key = line:match("^([^:]*):")
    if not key then return nil end
    if key:find("CARGO") then return "crate" end
    if key:find("LOG") or key:find("BLACKBOX") then return "page" end
    if key:find("BLUEPRINT") then return "grid" end
    if key:find("LOADOUT") then return "aim" end
    if key:find("TRADE") then return "bars" end
    return nil
end

--- What the panel shows of the target: the most the sensor has known of it.
--- When it senses less now, what it is stays (shape, colour, name) but the
--- details are as last seen (`stale`): grey, with their age running round
--- inside the ring. Lost (`ghost`), all of it is a memory: grey, with scan
--- lines, a dashed ring. `icon` is its hull icon (`hullIcon`), nil for any
--- other kind.
local function seenOf(target)
    local contact = target and target.contact
    local tier = contact and contact.reading.tier or 0
    local known = contact and contact.known or 0
    local ghost = known >= 2 and tier < 1
    local shown = math.max(tier, known)
    local o = contact and contact.object
    return {
        contact = contact, o = o, icon = o and hullIcon(o), tier = tier, shown = shown, ghost = ghost,
        stale = ghost or (contact ~= nil and contact.stale),
        read = target and math.max(target.read, shown >= 3 and 3 or 0) or 0,
    }
end

--- A tier's look for the echo meter's notches: L3 a filled triangle, L4 one
--- with a bright core.
local function tierIcon(ctx, tier, x, y)
    ctx.painter.shape({ { 0, -1 }, { 0.92, 0.7 }, { -0.92, 0.7 } }, x, y, 5, ctx.style.pale, 0.95, 1.3, 0.8)
    if tier >= 4 then ctx.painter.round("circle", ctx.style.core, 1, x, y + 0.5, 1.6, true) end
end

--- Static: `n` specks scattered over a circle of radius r round x, y,
--- jumping about twelve times a second.
local function staticDots(ctx, x, y, r, n, alpha)
    local rect, pale, clock = ctx.painter.rect, ctx.style.pale, ctx.clock
    for i = 1, n do
        local k = math.sin(i * 91.7 + math.floor(clock * 12) * 13.1) * 43758.5453
        local u, v = k - math.floor(k), math.abs(math.sin(k * 1.7)) % 1
        local rr, a = math.sqrt(u) * r * 0.85, v * 2 * math.pi
        rect(pale, alpha * (0.4 + 0.6 * v), x + math.cos(a) * rr, y + math.sin(a) * rr, 2.5, 2)
    end
end

--- A target that is no contact (not heard, or not yet): static, and a
--- dashed ring that flashes while a scan has nothing to aim at.
local function drawNoContact(ctx)
    local style, x, y, R = ctx.style, PANEL.x, PANEL.y, PANEL.r
    local scanningNothing = ctx.picture.scanning
    ctx.painter.arc(scanningNothing and style.white or style.hud,
        scanningNothing and (0.6 + 0.3 * math.sin(ctx.clock * 8)) or 0.35, 1.2, x, y, R, 0, 360, "line", { 3, 7 })
    staticDots(ctx, x, y, R, 40, 0.55)
end

--- The ring: dashed for a memory; once its shields are known and fresh, an
--- arc as long as they are strong (Field + Arc); else a plain ring. While
--- what's known is old, its age runs round inside it.
local function drawRing(ctx, seen)
    local P, style, x, y, R = ctx.painter, ctx.style, PANEL.x, PANEL.y, PANEL.r
    local shield = seen.read >= 3 and seen.o.shield or nil
    if seen.stale then
        P.arc(style.pale, 0.5, 2, x, y, R - 7, 0, 360 * math.min(1, seen.contact.age / STALE_FULL))
    end
    if seen.ghost then
        P.arc(style.pale, 0.6, 1.3, x, y, R, 0, 360, "line", { 5, 4 })
    elseif shield and not seen.stale then
        TargetHologram.ring(P.X(x), P.Y(y), R * ctx.s, shield, ctx.s, ctx.alpha)
    else
        P.arc(style.hud, 0.6, 1.1, x, y, R, 0, 360, "neon")
    end
end

--- A silhouette (SILHOUETTES) at x, y, `size` pixels to a radius, in colour c.
local function drawSilhouette(P, sil, x, y, size, c, bright)
    if sil.round then
        P.round("circle", c, 0.16 * bright, x, y, sil.round * size)
        P.round("ring", c, bright, x, y, sil.round * size)
    end
    if sil.outline then P.shape(sil.outline, x, y, size, c, bright, 1.6, 0.16 * bright, "neon") end
    for _, l in ipairs(sil.lines or {}) do
        P.line(c, 0.6 * bright, 1.1, x + l[1] * size, y + l[2] * size, x + l[3] * size, y + l[4] * size)
    end
    if not sil.rays then return end
    for d = 0, 315, 45 do
        local a = d * DEG
        P.line(c, 0.6 * bright, 1.1, x + math.cos(a) * 0.65 * size, y + math.sin(a) * 0.65 * size,
            x + math.cos(a) * 0.95 * size, y + math.sin(a) * 0.95 * size)
    end
end

--- No hologram (not a ship or a station, or no mesh yet): a wireframe of
--- what it is, in its colour, brighter at L4.
local function drawWireframe(ctx, seen, col)
    local style, o, ghost, stale, read = ctx.style, seen.o, seen.ghost, seen.stale, seen.read
    local class = "class" .. (seen.icon and seen.icon.group or 1)
    local sil = SILHOUETTES[o.kind] or SILHOUETTES[class] or SILHOUETTES.class2
    local bright = ghost and 0.5 or stale and 0.7 or read >= 4 and 1 or 0.85
    drawSilhouette(ctx.painter, sil, PANEL.x, PANEL.y, PANEL.r * 0.62, ghost and style.pale or col, bright)
    if read >= 4 and not stale then ctx.painter.round("circle", style.core, 0.9, PANEL.x, PANEL.y, 5, true) end
end

--- What it is, as far as it's known: static and a yellow blob at L1 (bigger
--- for several merged), fainter static at L2 (what it is shows over the
--- panel), its hologram at L3 or else its wireframe.
local function drawFigure(ctx, seen, col)
    local P, x, y, R, clock = ctx.painter, PANEL.x, PANEL.y, PANEL.r, ctx.clock
    local ghost, stale = seen.ghost, seen.stale
    if seen.shown == 1 then
        staticDots(ctx, x, y, R, 24, 0.3)
        P.blob(ctx.style.unknown, 1, x + 3 * math.sin(clock * 1.7), y + 2 * math.cos(clock * 1.3),
            seen.contact.reading.count > 1 and MERGED_PANEL_BLOB or PANEL_BLOB)
    elseif seen.read < 3 then
        staticDots(ctx, x, y, R, 24, ghost and 0.12 or stale and 0.16 or 0.22)
    elseif not TargetHologram.draw(ctx.hud, seen.o, P.X(x), P.Y(y), R * ctx.s, ctx.s,
            { ghost = ghost, stale = stale, read = seen.read, clock = clock, frame = ctx.picture.frame,
                alpha = ctx.alpha }) then
        drawWireframe(ctx, seen, col)
    end
end

--- Five bars from bx, by on a log scale (1 MW to 10 GW), lit up to `mw`;
--- grey while what's known is old.
local function drawPowerBars(ctx, mw, stale, bx, by)
    local style = ctx.style
    local lit = clamp(math.floor(math.log10(mw) * 1.25 + 0.5), 1, 5)
    local on, onAlpha = stale and style.pale or style.cyan, stale and 0.45 or 0.9
    for i = 0, 4 do
        ctx.painter.rect(i < lit and on or style.hud, i < lit and onAlpha or 0.2, bx + i * 9, by - 3 - i * 2, 6,
            6 + i * 2)
    end
end

--- Its power draw: a bolt and its bars (drawPowerBars); or for a ship
--- without power, a struck-out bolt.
local function drawPower(ctx, seen)
    local P, style, o, stale = ctx.painter, ctx.style, seen.o, seen.stale
    local bx, by = PANEL.x - 22, PANEL.y + PANEL.r - 26
    if (o.mw or 0) > 0 then
        P.icon("bolt", bx - 12, by - 4, 6, style.pale, stale and 0.5 or 0.9)
        drawPowerBars(ctx, o.mw, stale, bx, by)
    elseif o.kind == "ship" or o.kind == "wreck" then
        P.icon("bolt", bx - 12, by - 4, 6, style.pale, 0.55)
        P.line(style.pale, 0.7, 1.4, bx - 19, by + 3, bx - 5, by - 11)
    end
end

--- What a ship was doing: an icon, bright only while it's seen doing it.
local function drawActivity(ctx, seen)
    local o, stale, style, R = seen.o, seen.stale, ctx.style, PANEL.r
    local act = o.kind == "ship" and ACTIVITY_ICONS[o.activity]
    if act then
        ctx.painter.icon(act, PANEL.x + R * 0.62, PANEL.y - R * 0.62, 8, stale and style.pale or style.white,
            stale and 0.5 or 0.95)
    end
end

--- Scan lines over a remembered picture.
local function drawScanLines(ctx)
    local x, y, R = PANEL.x, PANEL.y, PANEL.r
    for k = -4, 4 do
        local dy = k * R * 0.2
        local half = math.sqrt(R * R - dy * dy) * 0.92
        ctx.painter.line(ctx.style.pale, 0.1, 1, x - half, y + dy, x + half, y + dy)
    end
end

--- The battle group a ship leads, and who flies it and what it does
--- (`brief`), these on one line where they fit, else on two.
---@param P table the painter
---@param brief ShipBriefWords|nil
---@return string[] lines
local function crewLines(P, brief)
    local captain, work = brief and brief.captain and brief.rank .. " " .. brief.captain, brief and brief.work
    local lines = { brief and brief.group }
    if not (captain and work) then
        lines[#lines + 1] = captain or work
        return lines
    end
    local line = captain .. "  ·  " .. work
    if P.textWidth(line, TITLE.crew) <= TITLE.width then
        lines[#lines + 1] = line
    else
        lines[#lines + 1], lines[#lines + 2] = captain, work
    end
    return lines
end

--- Over the panel, where the HUD vision's panel has its title. At L1 the
--- distance. From L2 its icon in its colour and its class, and under them its
--- standing and the distance; from L3 its name instead, with its class moved
--- to the line under it and a ship's faction in place of the standing (its
--- icon's colour), and under that a ship's captain and what it does.
local function drawTitle(ctx, seen, col)
    local P, style, o, x, top = ctx.painter, ctx.style, seen.o, PANEL.x, PANEL.y - PANEL.r
    local distance = SensorText.distance(seen.contact.distance)
    if seen.shown < 2 then
        P.text(distance, x, top - TITLE.last, TITLE.small, style.pale, 0.8, "center")
        return
    end
    local named = seen.read >= 3 and o.name
    local alpha, class = seen.ghost and 0.6 or 0.95, classOf(o, seen.icon, seen.read >= 3)
    local first = named and o.name or class:upper()
    local crew = named and crewLines(P, ctx.target.brief) or {}
    for i, words in ipairs(crew) do
        P.text(words, x, top - TITLE.last - (#crew - i) * TITLE.line, TITLE.crew, style.pale,
            seen.stale and 0.45 or 0.7, "center")
    end
    local under = top - TITLE.last - #crew * TITLE.line
    local w = P.textWidth(first, TITLE.size)
    P.contactIcon(o, x - w / 2 - 12, under - TITLE.first - 4, TITLE.icon, col, alpha, 0.5, seen.icon)
    P.text(first, x, under - TITLE.first, TITLE.size, style.core, alpha, "center")
    local second = {}
    if named then second[#second + 1] = class end
    local faction = named and ctx.target.brief and ctx.target.brief.faction
    if HAS_STANDING[o.kind] then second[#second + 1] = faction or o.standing or "neutral" end
    second[#second + 1] = distance
    P.text(table.concat(second, "  ·  "), x, under, TITLE.small, style.pale, 0.8, "center")
end

--- The target's shield and hull for the numbers under the panel, 0 to 1: as
--- they are while what's known is fresh, else as last seen on this panel,
--- which `hud` keeps per object. Nil where they aren't known (never on the
--- panel while fresh, or the hull can't be read).
local function healthOf(hud, seen)
    local o = seen.o
    hud.healthSeen = hud.healthSeen or setmetatable({}, { __mode = "k" })
    local last = hud.healthSeen[o]
    if seen.stale then
        if last then return last.shield, last.hull end
        return nil, nil
    end
    if not last then
        last = {}
        hud.healthSeen[o] = last
    end
    last.shield, last.hull = o.shield or 0, TargetHologram.hullOf(o)
    return last.shield, last.hull
end

--- A share as a whole percentage; a dash for none known.
local function percent(v) return v and string.format("%d%%", math.floor(v * 100 + 0.5)) or "—" end

--- The shield number's colour and alpha: pale while it has shield, else faint.
local function shieldLook(style, shield, alpha)
    if shield and shield > 0.001 then return style.pale, alpha end
    return style.hud, 0.6 * alpha
end

--- The hull number's colour and alpha: its hologram's colour, blinking below
--- 25 %; grey and steady while what's known is old; faint when not known.
local function hullLook(ctx, hull, stale, alpha)
    if not hull then return ctx.style.hud, 0.6 * alpha end
    if stale then return ctx.style.pale, alpha end
    local blink = hull < 0.25 and math.sin(ctx.clock * 9) <= 0 and 0.45 or 1
    return HologramStyle.hullColor(hull), blink * alpha
end

--- A ship's or a station's shield and hull under the panel, as on your ship's
--- panel, fainter while what's known is old.
local function drawReadouts(ctx, seen)
    local P, style, x = ctx.painter, ctx.style, PANEL.x
    local shield, hull = healthOf(ctx.hud, seen)
    local yl = PANEL.y + PANEL.r + READOUT.gap
    local yv = yl + READOUT.gap
    local alpha = seen.ghost and 0.5 or seen.stale and 0.65 or 1
    P.text("SHIELD", x - READOUT.dx, yl, READOUT.label, style.hud, alpha, "center")
    P.text("HULL", x + READOUT.dx, yl, READOUT.label, style.hud, alpha, "center")
    local c, a = shieldLook(style, shield, alpha)
    P.text(percent(shield), x - READOUT.dx, yv, READOUT.value, c, a, "center")
    c, a = hullLook(ctx, hull, seen.stale, alpha)
    P.text(percent(hull), x + READOUT.dx, yv, READOUT.value, c, a, "center")
end

--- The scan: its progress round the rim, and the echo in a meter under the
--- panel, with a notch for L3 and one for L4.
local function drawEchoMeter(ctx)
    local P, style, target, x, y = ctx.painter, ctx.style, ctx.target, PANEL.x, PANEL.y
    if target.reading or target.progress > 0 then -- fainter while it falls back
        P.arc(style.white, target.reading and 0.95 or 0.5, 2.2, x, y, PANEL.r + 7, 0, target.progress * 360, "neon")
    end
    local MR, m = PANEL.r + ECHO_METER.gap, ECHO_METER
    local function at(snr) return m.from + m.sweep - m.sweep * clamp(math.log10(math.max(1, snr)) / 6, 0, 1) end
    P.arc(style.white, 0.14, 4, x, y, MR, m.from, m.sweep)
    local fillFrom = at(target.echo.snr)
    P.arc(style.white, target.echo.level > 0 and 0.9 or 0.55, 4, x, y, MR, fillFrom, m.from + m.sweep - fillFrom)
    for _, notch in ipairs({ { SensorModel.constants.scanL3Snr, 3 }, { SensorModel.constants.scanL4Snr, 4 } }) do
        local a = at(notch[1]) * DEG
        local sa, ca = math.sin(a), -math.cos(a)
        P.line(style.pale, 0.8, 1.4, x + sa * (MR - 6), y + ca * (MR - 6), x + sa * (MR + 6), y + ca * (MR + 6))
        tierIcon(ctx, notch[2], x + sa * (MR + 15), y + ca * (MR + 15))
    end
end

--- While scanning: chevrons asking to get closer when the echo is too weak
--- to read what's left, and ripples on the right, clear of the title and of
--- what was read, when the target hears the scan.
local function drawScanCues(ctx, seen)
    local P, style, target, clock = ctx.painter, ctx.style, ctx.target, ctx.clock
    if not ctx.picture.scanning then return end
    local x, y, R = PANEL.x, PANEL.y, PANEL.r
    if not target.reading and target.inView and target.read < 4 then
        P.icon("chevrons", x, y + R + ECHO_METER.gap + 24, 9, style.white, 0.5 + 0.45 * math.sin(clock * 6))
    end
    if seen.tier >= 1 and (seen.o.kind == "ship" or seen.o.kind == "station") then
        for k = 0, 1 do
            local ph = (clock * 0.8 + k * 0.5) % 1
            P.arc(style.white, 0.5 * (1 - ph), 1.2, x, y, R + 22 + ph * 26, 54, 72)
        end
    end
end

--- What a full scan read, left of the panel: an icon each, and only the
--- words that matter.
local function drawContents(ctx, seen)
    local P, pale, stale = ctx.painter, ctx.style.pale, seen.stale
    for i, contentLine in ipairs(ctx.target.contents or seen.o.contents or {}) do
        local kind = contentIcon(contentLine)
        local words = kind and contentLine:gsub("^[^:]*:%s*", "") or contentLine
        local ly, lx = PANEL.y - 18 + (i - 1) * 24, PANEL.x - PANEL.r - 22
        if kind then P.icon(kind, lx, ly - 4, 7, pale, stale and 0.6 or 0.95) end
        P.text(words, lx - 14, ly, 13, pale, stale and 0.6 or 0.95, "right")
    end
end

local SensorTargetPanel = {}

--- Draws the target panel for `ctx`: the frame's picture, painter, scale, window
--- size and clock, `ax`, `ay` (the window pixel that 1080p 0, 0 lands on; at its
--- default place, the bottom right corner's) and `hud`, which keeps the hologram's state
--- and the shield and hull last seen.
function SensorTargetPanel.render(ctx)
    local P, seen = ctx.painter, seenOf(ctx.target)
    P.anchor(ctx.ax, ctx.ay)
    P.round("circle", ctx.style.hud, 0.06, PANEL.x, PANEL.y, PANEL.r)
    if seen.shown < 1 then
        drawNoContact(ctx)
        return
    end
    local col = contactColor(seen.o, seen.shown)
    drawRing(ctx, seen)
    drawFigure(ctx, seen, col)
    if seen.read >= 3 then
        drawPower(ctx, seen)
        drawActivity(ctx, seen)
        if HAS_STANDING[seen.o.kind] then drawReadouts(ctx, seen) end
    end
    if seen.ghost then drawScanLines(ctx) end
    drawTitle(ctx, seen, col)
    drawEchoMeter(ctx)
    drawScanCues(ctx, seen)
    if ctx.target.read >= 4 then drawContents(ctx, seen) end
end

--- The panel's centre, which goes to the element's place.
SensorTargetPanel.MIDDLE = { PANEL.x, PANEL.y }

return SensorTargetPanel

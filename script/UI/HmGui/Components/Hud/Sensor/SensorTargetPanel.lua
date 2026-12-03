-- The target panel, at the bottom right: a hologram circle that fills in as
-- the sensor learns more, like the HUD vision's target panel. Static without a
-- contact, a yellow blob at T1, its icon at T2, its hologram (Render/Hologram)
-- with its shields (the ring's lit arc), power and activity at T3: a ship
-- side on, nose up, a station from the front right. Brighter at T4 with what
-- the full scan read beside it, a ship turned to show how it lies relative to
-- you. Anything without a hologram (not a ship or a station, or no mesh yet)
-- shows a wireframe of its kind. A scan's progress runs round the rim; the
-- echo fills a meter under it with a notch for T3 and one for T4; chevrons ask
-- to get closer when it's too weak to read more; ripples show the target hears
-- the scan.

local SensorModel = require("Modules.Sensors.SensorModel")
local SensorText = require("Modules.Sensors.SensorText")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
local TargetHologram = require("UI.HmGui.Components.Hud.Sensor.TargetHologram")

local DEG, STALE_FULL, clamp = Style.DEG, Style.STALE_FULL, Style.clamp
local contactColor, iconName = Style.contactColor, Style.iconName

local PANEL = { x = 1720, y = 858, r = 128 } -- the HUD vision's target panel
local PANEL_ICON, PANEL_BLOB, MERGED_PANEL_BLOB = 84, 36, 46
local ECHO_METER = { from = 158.4, sweep = 43.2, gap = 16 } -- the echo meter's arc under the panel (degrees, 0 = up)

--- The hologram stand-in: a wireframe per kind, in radii of the panel's
--- figure (y down), with a few lines inside. `round` draws a circle first.
local SILHOUETTES = {
    station = { lines = { { 0, -0.9, 0, 0.9 }, { -0.78, -0.45, 0.78, 0.45 }, { -0.78, 0.45, 0.78, -0.45 } } },
    asteroid = {
        outline = { { -0.2, -0.85 }, { 0.45, -0.7 }, { 0.85, -0.15 }, { 0.7, 0.5 }, { 0.15, 0.85 }, { -0.55, 0.7 }, { -0.85, 0.1 }, { -0.7, -0.5 } },
        lines = { { -0.3, -0.2, -0.1, -0.1 }, { 0.2, 0.3, 0.4, 0.35 } },
    },
    planet = { round = 0.85, lines = { { -0.85, 0, 0.85, 0 }, { -0.7, -0.45, 0.7, -0.45 }, { -0.7, 0.45, 0.7, 0.45 } } },
    star = { round = 0.55, rays = true },
    wreck = {
        outline = { { -0.15, -0.95 }, { 0.25, -0.95 }, { 0.3, -0.1 }, { 0.05, 0.05 }, { 0.35, 0.2 }, { 0.3, 0.95 }, { -0.2, 0.95 }, { -0.25, 0.25 }, { 0, 0.1 }, { -0.2, -0.05 } },
        lines = { { -0.5, -0.4, -0.25, -0.35 }, { 0.4, 0.5, 0.6, 0.6 } },
    },
    class1 = {
        outline = { { 0, -0.95 }, { 0.25, -0.2 }, { 0.85, 0.55 }, { 0.2, 0.45 }, { 0, 0.75 }, { -0.2, 0.45 }, { -0.85, 0.55 }, { -0.25, -0.2 } },
        lines = { { 0, -0.6, 0, 0.5 } },
    },
    class2 = {
        outline = { { -0.18, -0.95 }, { 0.18, -0.95 }, { 0.25, 0.85 }, { -0.25, 0.85 } },
        lines = { { -0.55, -0.35, -0.25, -0.35 }, { 0.25, -0.35, 0.55, -0.35 }, { -0.55, 0.25, -0.25, 0.25 }, { 0.25, 0.25, 0.55, 0.25 } },
    },
    class3 = {
        outline = { { 0, -0.95 }, { 0.35, -0.6 }, { 0.4, 0.7 }, { 0.2, 0.95 }, { -0.2, 0.95 }, { -0.4, 0.7 }, { -0.35, -0.6 } },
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

local SensorTargetPanel = {}

--- Draws the target panel for `ctx`: the frame's picture, painter, scale, window
--- size and clock, `ax`, `ay` (the window pixel that 1080p 0, 0 lands on; at its
--- default place, the bottom right corner's) and `hud`, which keeps the hologram's state.
function SensorTargetPanel.render(ctx)
    local P, picture, target, hud = ctx.painter, ctx.picture, ctx.target, ctx.hud
    local style, clock, W, H, s = ctx.style, ctx.clock, ctx.W, ctx.H, ctx.s
    local X, Y, line, rect, round, blob = P.X, P.Y, P.line, P.rect, P.round, P.blob
    local arc, text, textWidth, shape, mapIcon, icon = P.arc, P.text, P.textWidth, P.shape, P.mapIcon, P.icon
    local function anchorHere() P.anchor(ctx.ax, ctx.ay) end

    --- A tier's look for the echo meter's notches: T3 a filled triangle,
    --- T4 one with a bright core.
    local function tierIcon(tier, x, y)
        shape({ { 0, -1 }, { 0.92, 0.7 }, { -0.92, 0.7 } }, x, y, 5, style.pale, 0.95, 1.3, 0.8)
        if tier >= 4 then round("circle", style.core, 1, x, y + 0.5, 1.6, true) end
    end

    local function staticDots(x, y, r, n, alpha)
        for i = 1, n do
            local k = math.sin(i * 91.7 + math.floor(clock * 12) * 13.1) * 43758.5453
            local u, v = k - math.floor(k), math.abs(math.sin(k * 1.7)) % 1
            local rr, a = math.sqrt(u) * r * 0.85, v * 2 * math.pi
            rect(style.pale, alpha * (0.4 + 0.6 * v), x + math.cos(a) * rr, y + math.sin(a) * rr, 2.5, 2)
        end
    end

    ------------------------------------------------------------------
    -- The target panel
    anchorHere()
    do
        local x, y, R = PANEL.x, PANEL.y, PANEL.r
        local contact = target and target.contact
        local tier = contact and contact.reading.tier or 0
        local o = contact and contact.object
        -- What it shows is the most the sensor has known of it. When it senses
        -- less now, what it is stays (shape, colour, name) but the details are
        -- as last seen: grey, with their age running round inside the ring.
        -- Lost, all of it is a memory: grey, with scan lines, a dashed ring.
        local known = contact and contact.known or 0
        local ghost = known >= 2 and tier < 1
        local stale = ghost or (contact ~= nil and contact.stale)
        local shown = math.max(tier, known)
        local read = target and math.max(target.read, shown >= 3 and 3 or 0) or 0
        round("circle", style.hud, 0.06, x, y, R)

        if shown < 1 then
            -- no contact (or no target): static, and a dashed ring that
            -- flashes while a scan has nothing to aim at
            local scanningNothing = picture.scanning and target ~= nil
            arc(scanningNothing and style.white or style.hud,
                scanningNothing and (0.6 + 0.3 * math.sin(clock * 8)) or 0.35, 1.2, x, y, R, 0, 360, "line", { 3, 7 })
            staticDots(x, y, R, 40, 0.55)
        else
            local col = contactColor(o, shown)
            -- the ring: once its shields are known, an arc as long as they are strong (Field + Arc)
            local shield = read >= 3 and o.shield or nil
            if stale then
                arc(style.pale, 0.5, 2, x, y, R - 7, 0, 360 * math.min(1, contact.age / STALE_FULL))
            end
            if ghost then
                arc(style.pale, 0.6, 1.3, x, y, R, 0, 360, "line", { 5, 4 })
            elseif shield and not stale then
                TargetHologram.ring(X(x), Y(y), R * s, shield, s, ctx.alpha)
            else
                arc(style.hud, 0.6, 1.1, x, y, R, 0, 360, "neon")
            end

            -- what it is, as far as it's known
            if shown == 1 then
                staticDots(x, y, R, 24, 0.3)
                blob(style.unknown, 1, x + 3 * math.sin(clock * 1.7), y + 2 * math.cos(clock * 1.3),
                    contact.reading.count > 1 and MERGED_PANEL_BLOB or PANEL_BLOB)
            elseif read < 3 then
                mapIcon(iconName(o), x, y, PANEL_ICON, col, ghost and 0.5 or stale and 0.65 or 0.95, stale and 0.3 or 0.9)
            elseif not TargetHologram.draw(hud, o, picture.frame, X(x), Y(y), R * s, s,
                    { ghost = ghost, stale = stale, read = read, clock = clock, alpha = ctx.alpha }) then
                -- no hologram (not a ship or a station, or no mesh yet): a
                -- wireframe of what it is, in its colour, brighter at T4
                local class = "class" .. math.max(1, SensorModel.shipClass(o))
                local sil = SILHOUETTES[o.kind] or SILHOUETTES[class] or SILHOUETTES.class2
                local hc = ghost and style.pale or col
                local size, bright = R * 0.62, ghost and 0.5 or stale and 0.7 or read >= 4 and 1 or 0.85
                if sil.round then
                    round("circle", hc, 0.16 * bright, x, y, sil.round * size)
                    round("ring", hc, bright, x, y, sil.round * size)
                end
                if sil.outline then shape(sil.outline, x, y, size, hc, bright, 1.6, 0.16 * bright, "neon") end
                for _, l in ipairs(sil.lines or {}) do
                    line(hc, 0.6 * bright, 1.1, x + l[1] * size, y + l[2] * size, x + l[3] * size, y + l[4] * size)
                end
                if sil.rays then
                    for d = 0, 315, 45 do
                        local a = d * DEG
                        line(hc, 0.6 * bright, 1.1, x + math.cos(a) * 0.65 * size, y + math.sin(a) * 0.65 * size,
                            x + math.cos(a) * 0.95 * size, y + math.sin(a) * 0.95 * size)
                    end
                end
                if read >= 4 and not stale then round("circle", style.core, 0.9, x, y, 5, true) end
            end
            if read >= 3 then
                -- its power draw: five bars on a log scale (1 MW to 10 GW), or a struck-out bolt with none
                local bx, by = x - 22, y + R - 26
                if (o.mw or 0) > 0 then
                    icon("bolt", bx - 12, by - 4, 6, style.pale, stale and 0.5 or 0.9)
                    local lit = clamp(math.floor(math.log10(o.mw) * 1.25 + 0.5), 1, 5)
                    for i = 0, 4 do
                        rect(i < lit and (stale and style.pale or style.cyan) or style.hud,
                            i < lit and (stale and 0.45 or 0.9) or 0.2, bx + i * 9, by - 3 - i * 2, 6, 6 + i * 2)
                    end
                elseif o.kind == "ship" or o.kind == "wreck" then
                    icon("bolt", bx - 12, by - 4, 6, style.pale, 0.55)
                    line(style.pale, 0.7, 1.4, bx - 19, by + 3, bx - 5, by - 11)
                end
                local act = o.kind == "ship" and ({ thrust = "flame", firing = "aim", cloak = "eyeOff" })[o.activity]
                -- what it was doing: bright only while it's seen doing it
                if act then icon(act, x + R * 0.62, y - R * 0.62, 8, stale and style.pale or style.white, stale and 0.5 or 0.95) end
            end
            if ghost then -- scan lines over the remembered picture
                for k = -4, 4 do
                    local dy = k * R * 0.2
                    local half = math.sqrt(R * R - dy * dy) * 0.92
                    line(style.pale, 0.1, 1, x - half, y + dy, x + half, y + dy)
                end
            end

            -- the name (once it's known) with its icon, and the distance, where
            -- the HUD vision's panel has its title
            if read >= 3 and o.name then
                local w = textWidth(o.name, 13)
                mapIcon(iconName(o), x - w / 2 - 12, y - R - 44, 13, col, ghost and 0.6 or 0.95, 0.5)
                text(o.name, x, y - R - 40, 13, style.core, ghost and 0.6 or 0.95, "center")
            end
            text(SensorText.distance(contact.distance), x, y - R - 22, 12, style.pale, 0.8, "center")

            -- the scan: progress round the rim, the echo in a meter under it (a notch for T3 and one for T4)
            if target.reading then
                arc(style.white, 0.95, 2.2, x, y, R + 7, 0, target.progress * 360, "neon")
            end
            local MR, m = R + ECHO_METER.gap, ECHO_METER
            local function at(snr) return m.from + m.sweep - m.sweep * clamp(math.log10(math.max(1, snr)) / 6, 0, 1) end
            arc(style.white, 0.14, 4, x, y, MR, m.from, m.sweep)
            local fillFrom = at(target.echo.snr)
            arc(style.white, target.echo.level > 0 and 0.9 or 0.55, 4, x, y, MR, fillFrom, m.from + m.sweep - fillFrom)
            for _, notch in ipairs({ { SensorModel.constants.scanT3Snr, 3 }, { SensorModel.constants.scanT4Snr, 4 } }) do
                local a = at(notch[1]) * DEG
                local sa, ca = math.sin(a), -math.cos(a)
                line(style.pale, 0.8, 1.4, x + sa * (MR - 6), y + ca * (MR - 6), x + sa * (MR + 6), y + ca * (MR + 6))
                tierIcon(notch[2], x + sa * (MR + 15), y + ca * (MR + 15))
            end
            -- too weak to read what's left: get closer
            if picture.scanning and not target.reading and target.read < 4 then
                icon("chevrons", x, y + MR + 24, 9, style.white, 0.5 + 0.45 * math.sin(clock * 6))
            end
            -- the target hears the scan
            if picture.scanning and tier >= 1 and (o.kind == "ship" or o.kind == "station") then
                for k = 0, 1 do
                    local ph = (clock * 0.8 + k * 0.5) % 1
                    arc(style.white, 0.5 * (1 - ph), 1.2, x, y, R + 22 + ph * 26, -54, 108)
                end
            end

            -- what a full scan read, left of the panel: an icon each, and only the words that matter
            if target.read >= 4 then
                for i, contentLine in ipairs(o.contents or {}) do
                    local kind = contentIcon(contentLine)
                    local words = kind and contentLine:gsub("^[^:]*:%s*", "") or contentLine
                    local ly, lx = y - 18 + (i - 1) * 24, x - R - 22
                    if kind then icon(kind, lx, ly - 4, 7, style.pale, stale and 0.6 or 0.95) end
                    text(words, lx - 14, ly, 13, style.pale, stale and 0.6 or 0.95, "right")
                end
            end
        end
    end
end

return SensorTargetPanel

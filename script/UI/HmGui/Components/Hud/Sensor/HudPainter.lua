-- Drawing at 1080p places: lines, arcs, round shapes, text and map icons, each
-- placed in window pixels through a scale (window pixels per 1080p pixel) and
-- an anchor (the window pixel that 1080p 0, 0 lands on). A painter defines its
-- stroke looks under names of its own, because their widths follow its scale.
-- A frame's alpha fades everything drawn in it.
--
--   local p = HudPainter.new()
--   p.beginFrame(scale, alpha)        -- once a frame; alpha 1 by default
--   p.anchor(ax, ay)               -- before drawing from another anchor
--   p.line(color, alpha, width, x0, y0, x1, y1)

local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
local HullIconDefs = require("Shared.Definitions.HullIconDefs")

local DEG, iconTexture = Style.DEG, Style.iconTexture
local hullIcon, iconName = Style.hullIcon, Style.iconName
local ICON_FILL, GLOW_FILL, FONT, FONT_MIN = Style.ICON_FILL, Style.GLOW_FILL, Style.FONT, Style.FONT_MIN
local SCALED_LOOK_PARAMS = { coreWidth = true, glowWidth = true, haloWidth = true }
local NO_OUTLINE = Color(0, 0, 0, 0)
local WAVE = 38 -- half the angle a radio wave spans, degrees
local SHAPE_GAIN = 1.6 -- how much brighter than its colour HmGui's circle and triangle shaders draw a shape
-- Where a hull size icon's diamonds sit (`HullIconDefs`), and the least gap between them in window pixels,
-- so small icons don't blur into one
local CLUSTERS, CLUSTER_GAP_MIN = HullIconDefs.clusters, 2
-- The least diamond, in window pixels: on the smallest icons it wins over the gap's floor, which would eat it
local DIAMOND_MIN = 2

local painterCount = 0 -- each painter defines its looks under its own names

local HudPainter = {}

---@return table painter its drawing functions, and `beginFrame`, `anchor`, `X` and `Y`
function HudPainter.new()
    painterCount = painterCount + 1
    local lookPrefix = string.format("sensorHud%d.", painterCount)
    local lookNames, definedScale = {}, nil
    local style = Style.STYLE

    local function defineLooks(scale)
        if definedScale == scale then return end
        definedScale = scale
        for key, values in pairs(style.looks) do
            local scaled = {}
            for param, value in pairs(values) do
                scaled[param] = SCALED_LOOK_PARAMS[param] and value * scale or value
            end
            lookNames[key] = lookPrefix .. key
            UICore.Look.define(lookNames[key], scaled)
        end
    end

    local s, ax, ay, fade = 1, 0, 0, 1
    local function X(x) return ax + x * s end
    local function Y(y) return ay + y * s end
    -- The colour of what is being drawn (`color`), and of a text's halo: the drawing calls copy them.
    local ink, haloInk = Color(0, 0, 0, 0), Color(0, 0, 0, 0)
    --- Colour `c` (an RGB list) at `alpha`, times the frame's alpha; with a `gain`, each channel is that
    --- many times brighter, up to 1. The same Color each time, good until the next call.
    local function color(c, alpha, gain)
        local r, g, b = c[1], c[2], c[3]
        if gain then r, g, b = math.min(1, gain * r), math.min(1, gain * g), math.min(1, gain * b) end
        ink.r, ink.g, ink.b, ink.a = r, g, b, math.max(0, (alpha or 1) * fade)
        return ink
    end

    -- Shapes, at 1080p places.
    --- A stroke from one place to another, bent `bend` degrees on the
    --- way (positive = clockwise). Its box holds the stroke with room to
    --- spare: the bulge of the bend (the arc's sagitta) and its width.
    local function line(c, alpha, width, x0, y0, x1, y1, look, bend, dash)
        local pad = width
        local half = math.abs(bend or 0) * DEG / 2
        if half > 1e-4 then
            local chord = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
            pad = pad + chord / (2 * math.sin(half)) * (1 - math.cos(half))
        end
        local left, top = X(math.min(x0, x1) - pad), Y(math.min(y0, y1) - pad)
        local w = (math.abs(x1 - x0) + 2 * pad) * s
        local h = (math.abs(y1 - y0) + 2 * pad) * s
        Gui:strokePlaced(color(c, alpha), left, top, w, h, (X(x0) - left) / w, (Y(y0) - top) / h,
            (X(x1) - left) / w, (Y(y1) - top) / h, bend or 0, width * s, lookNames[look or "line"])
        if dash then
            Gui:setStrokeDash(dash[1] * s, dash[2] * s, (dash[3] or 0) * s)
        else
            Gui:setStrokeRoundCaps(true)
        end
    end

    local function polyline(c, alpha, width, points, look, dash)
        for i = 1, #points - 1 do
            local a, b = points[i], points[i + 1]
            line(c, alpha, width, a[1], a[2], b[1], b[2], look, 0, dash)
        end
    end

    local function triangle(c, alpha, x0, y0, x1, y1, x2, y2)
        local left, top = X(math.min(x0, x1, x2)), Y(math.min(y0, y1, y2))
        local w = math.max(1, (math.max(x0, x1, x2) - math.min(x0, x1, x2)) * s)
        local h = math.max(1, (math.max(y0, y1, y2) - math.min(y0, y1, y2)) * s)
        Gui:triangle(color(c, alpha), (X(x0) - left) / w, (Y(y0) - top) / h, (X(x1) - left) / w,
            (Y(y1) - top) / h, (X(x2) - left) / w, (Y(y2) - top) / h, false)
        Gui:setFixedSize(w, h)
        Gui:setPosition(left, top)
    end

    --- A rectangle from x, y (its top left), `w` by `h`; `gain` brightens its colour (see `color`).
    local function rect(c, alpha, x, y, w, h, gain)
        Gui:rect()
        Gui:setBackgroundColor(color(c, alpha, gain))
        Gui:setFixedSize(math.max(1, w * s), math.max(1, h * s))
        Gui:setPosition(X(x), Y(y))
    end

    --- A round shape (`Gui:circle` or `ring`) of radius r around x, y.
    local function round(shape, c, alpha, x, y, r, glow)
        Gui[shape](Gui, color(c, alpha), glow == true)
        Gui:setFixedSize(2 * r * s, 2 * r * s)
        Gui:setPosition(X(x) - r * s, Y(y) - r * s)
    end

    --- An unresolved signal: a soft blob, brightest in the middle (two
    --- soft-edged discs and a glowing core on top of each other).
    local function blob(c, alpha, x, y, r)
        round("circle", c, 0.25 * alpha, x, y, r)
        round("circle", c, 0.4 * alpha, x, y, 0.55 * r)
        round("circle", c, 0.9 * alpha, x, y, 0.25 * r, true)
    end

    --- An arc of radius r round x, y, from `start` degrees (0 = up,
    --- clockwise) over `sweep` degrees.
    local function arc(c, alpha, width, x, y, r, start, sweep, look, dash)
        Gui:arc(color(c, alpha), width * s, start, sweep)
        Gui:setFixedSize(2 * r * s, 2 * r * s)
        Gui:setPosition(X(x) - r * s, Y(y) - r * s)
        Gui:setStrokeLook(lookNames[look or "line"])
        if dash then Gui:setStrokeDash(dash[1] * s, dash[2] * s, (dash[3] or 0) * s) end
    end

    --- Radio waves on both sides of x, y, `r` out: the mark of a contact that another ship of the
    --- player's tells of.
    local function waves(c, alpha, x, y, r)
        arc(c, alpha, 1.5, x, y, r, 90 - WAVE, 2 * WAVE)
        arc(c, alpha, 1.5, x, y, r, 270 - WAVE, 2 * WAVE)
    end

    local fonts = {} -- by size in window pixels
    local function font(size)
        local px = math.max(FONT_MIN, math.floor(size * s + 0.5))
        local f = fonts[px]
        if not f then
            f = Cache.Font(FONT, px)
            fonts[px] = f
        end
        return f
    end

    --- Text with a dark halo, its baseline at y; align "left", "right" or "center".
    local function text(str, x, y, size, c, alpha, align)
        local w, h = 700 * s, size * 1.6 * s
        local left = X(x)
        if align == "right" then left = left - w elseif align == "center" then left = left - w / 2 end
        Gui:beginStackContainer()
        Gui:setClipping(false)
        Gui:setFixedSize(w, h)
        Gui:setPosition(left, Y(y) - size * 1.15 * s)
        local halo = style.halo -- fainter text, fainter halo
        haloInk.r, haloInk.g, haloInk.b, haloInk.a = halo.r, halo.g, halo.b, halo.a * alpha
        Gui:textOutlined(str, font(size), color(c, alpha), NO_OUTLINE, haloInk)
        local horizontal = align == "right" and AlignHorizontal.Right
            or align == "center" and AlignHorizontal.Center or AlignHorizontal.Left
        Gui:setAlignment(horizontal, AlignVertical.Center)
        Gui:endContainer()
    end

    --- A text's width at 1080p.
    local function textWidth(str, size) return font(size):getSize2(str).x / s end

    --- A closed outline of glyph-radii points round x, y at `size`, filled
    --- (a fan from its centre) when `fill` > 0.
    local function shape(points, x, y, size, c, alpha, width, fill, look, dash)
        local pts = {}
        for _, p in ipairs(points) do pts[#pts + 1] = { x + p[1] * size, y + p[2] * size } end
        if fill and fill > 0 then
            for i = 1, #pts do
                local a, b = pts[i], pts[i % #pts + 1]
                triangle(c, fill, x, y, a[1], a[2], b[1], b[2])
            end
        end
        pts[#pts + 1] = pts[1]
        polyline(c, alpha, width, pts, look, dash)
    end

    --- A texture over a square `box` wide, centred on x, y, tinted `c`.
    local function image(tex, x, y, box, c, alpha)
        Gui:image(tex)
        Gui:setImageColor(color(c, alpha))
        Gui:setImageSmooth(true)
        Gui:setFixedSize(box * s, box * s)
        Gui:setPosition(X(x) - box * s / 2, Y(y) - box * s / 2)
    end

    --- A map icon centred on x, y, its longer side `size`, tinted `c`;
    --- `glow` (0 to 1) draws its soft glow under it.
    local function mapIcon(name, x, y, size, c, alpha, glow)
        if glow and glow > 0 then
            image(iconTexture(name .. "-glow"), x, y, size / GLOW_FILL, c, 0.8 * glow * alpha)
        end
        image(iconTexture(name), x, y, size / ICON_FILL, c, alpha)
    end

    --- A straight stroke with flat ends from x0, y0 to x1, y1, `width` wide, in Color `col` (from
    --- `color`): a turned rectangle.
    local function bar(col, width, x0, y0, x1, y1)
        local left, top = X(math.min(x0, x1) - width), Y(math.min(y0, y1) - width)
        local w = (math.abs(x1 - x0) + 2 * width) * s
        local h = (math.abs(y1 - y0) + 2 * width) * s
        Gui:strokeBetween(col, (X(x0) - left) / w, (Y(y0) - top) / h, (X(x1) - left) / w,
            (Y(y1) - top) / h, 0, width * s)
        Gui:setFixedSize(w, h)
        Gui:setPosition(left, top)
    end

    --- A diamond `d` tall and as wide, centred on x, y: a square on its corner, one stroke from the
    --- middle of its top left side to the middle of its bottom right one (two triangles would leave a
    --- seam), drawn SHAPE_GAIN brighter to match the circle and triangle shaders.
    local function diamond(x, y, d, c, alpha)
        bar(color(c, alpha, SHAPE_GAIN), d / math.sqrt(2), x - d / 4, y - d / 4, x + d / 4, y + d / 4)
    end

    --- A hull size icon ({ count, group }, from `SensorHudStyle.hullIcon`): `count` diamonds packed
    --- in a cluster about `size` tall at six, centred on x, y so it sits where the contact is.
    local function hull(icon, x, y, size, c, alpha)
        local step, d = HullIconDefs.measure(size, CLUSTER_GAP_MIN / s, DIAMOND_MIN / s)
        for _, p in ipairs(CLUSTERS[icon.count] or CLUSTERS[1]) do
            diamond(x + p[1] * step, y + p[2] * step, d, c, alpha)
        end
    end

    --- A contact's icon centred on x, y, its longer side `size`: a ship's or wreck's hull size icon,
    --- else its map icon (with its soft glow, `glow` 0 to 1). `icon` is the contact's `hullIcon` when
    --- the caller has it already; without it, it is looked up here.
    local function contactIcon(o, x, y, size, c, alpha, glow, icon)
        icon = icon or hullIcon(o)
        if icon then
            hull(icon, x, y, size, c, alpha)
        else
            mapIcon(iconName(o), x, y, size, c, alpha, glow)
        end
    end

    --- Small icons in a box of size `z` round x, y, by name; their strokes
    --- `w` wide.
    local ICONS = {
        bolt = function(x, y, z, c, alpha, w)
            polyline(c, alpha, w, {
                { x + 0.15 * z, y - z }, { x - 0.45 * z, y + 0.1 * z }, { x, y + 0.1 * z }, { x - 0.15 * z, y + z },
                { x + 0.45 * z, y - 0.1 * z }, { x, y - 0.1 * z }, { x + 0.15 * z, y - z },
            })
        end,
        crate = function(x, y, z, c, alpha, w)
            shape({ { -0.8, -0.6 }, { 0.8, -0.6 }, { 0.8, 0.7 }, { -0.8, 0.7 } }, x, y, z, c, alpha, w)
            line(c, alpha, w, x - 0.8 * z, y - 0.15 * z, x + 0.8 * z, y - 0.15 * z)
            line(c, alpha, w, x, y - 0.6 * z, x, y + 0.7 * z)
        end,
        page = function(x, y, z, c, alpha, w)
            shape({ { -0.6, -0.85 }, { 0.6, -0.85 }, { 0.6, 0.85 }, { -0.6, 0.85 } }, x, y, z, c, alpha, w)
            for _, v in ipairs({ -0.4, 0, 0.4 }) do
                line(c, alpha, w, x - 0.35 * z, y + v * z, x + 0.35 * z, y + v * z)
            end
        end,
        grid = function(x, y, z, c, alpha, w)
            shape({ { -0.8, -0.8 }, { 0.8, -0.8 }, { 0.8, 0.8 }, { -0.8, 0.8 } }, x, y, z, c, alpha, w)
            for _, v in ipairs({ -0.27, 0.27 }) do
                line(c, alpha, w, x + v * z, y - 0.8 * z, x + v * z, y + 0.8 * z)
                line(c, alpha, w, x - 0.8 * z, y + v * z, x + 0.8 * z, y + v * z)
            end
        end,
        aim = function(x, y, z, c, alpha, w)
            round("ring", c, alpha, x, y, 0.6 * z)
            for _, d in ipairs({ { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } }) do
                line(c, alpha, w, x + d[1] * 0.3 * z, y + d[2] * 0.3 * z, x + d[1] * z, y + d[2] * z)
            end
        end,
        bars = function(x, y, z, c, alpha)
            for i, hgt in ipairs({ 0.5, 1, 0.75 }) do
                rect(c, alpha, x + (i - 2) * 0.55 * z - 0.18 * z, y + 0.8 * z - hgt * 1.6 * z, 0.36 * z, hgt * 1.6 * z)
            end
        end,
        flame = function(x, y, z, c, alpha, w)
            line(c, alpha, w, x, y - z, x, y + z, "line", 140)
            line(c, alpha, w, x, y + z, x, y - z, "line", 140)
        end,
        eyeOff = function(x, y, z, c, alpha, w)
            line(c, alpha, w, x - z, y, x + z, y, "line", 80)
            line(c, alpha, w, x + z, y, x - z, y, "line", 80)
            line(c, alpha, w, x - 0.8 * z, y + 0.8 * z, x + 0.8 * z, y - 0.8 * z)
        end,
        ping = function(x, y, z, c, alpha, w)
            arc(c, alpha, w, x, y + z, 0.45 * z, -48, 96)
            arc(c, alpha, w, x, y + z, 0.85 * z, -48, 96)
        end,
        chevrons = function(x, y, z, c, alpha, w)
            polyline(c, alpha, w, { { x - 0.7 * z, y - 0.05 * z }, { x, y - 0.7 * z }, { x + 0.7 * z, y - 0.05 * z } })
            polyline(c, alpha, w, { { x - 0.7 * z, y + 0.6 * z }, { x, y - 0.05 * z }, { x + 0.7 * z, y + 0.6 * z } })
        end,
    }

    --- A small icon (ICONS) in a box of size `z` round x, y; none for an
    --- unknown name.
    local function icon(kind, x, y, z, c, alpha)
        local draw = ICONS[kind]
        if draw then draw(x, y, z, c, alpha, 1.4) end
    end

    return {
        --- Starts a frame at `scale` window pixels per 1080p pixel, everything
        --- in it at `alpha` (default 1).
        beginFrame = function(scale, alpha)
            s, fade = scale, alpha or 1
            defineLooks(scale)
        end,
        --- 1080p places from here on start at window pixel x, y.
        anchor = function(x, y) ax, ay = x, y end,
        X = X, Y = Y,
        line = line, polyline = polyline, triangle = triangle, rect = rect, round = round, blob = blob,
        arc = arc, waves = waves, text = text, textWidth = textWidth, shape = shape, mapIcon = mapIcon, icon = icon,
        hull = hull, contactIcon = contactIcon,
    }
end

return HudPainter

-- What a mod's HUD element draws with (HudMods): a painter for each element,
-- ready at its place, size and fade, and the HUD's colours.
--
-- The painter (`draw(view, p)`'s `p`) takes places and sizes in reference
-- pixels from the element's home at size 1, as its manifest's `box` has them:
-- it moves them to the element's place, scales them by its size (its text size
-- for a line of text) and the window, and fades its colours by how much the
-- element shows. Colours are Colors: an option's, `Colors.hud`, or a new
-- `Color(r, g, b, a)`. It draws with the built-in sensor HUD's painter
-- (Sensor/HudPainter), so a mod's lines, rings and text look like the HUD's.
--
--   p.line(color, width, x0, y0, x1, y1, bend)   -- bend: degrees, clockwise; 0 or nil straight
--   p.polyline(color, width, { { x, y }, ... })
--   p.rect(color, x, y, w, h)
--   p.circle(color, x, y, r)
--   p.ring(color, x, y, r)
--   p.arc(color, width, x, y, r, start, sweep)   -- degrees: 0 up, clockwise
--   p.triangle(color, x0, y0, x1, y1, x2, y2)
--   p.text(text, x, y, size, color, align)       -- its baseline at y; "left", "center" or "right"
--   p.textWidth(text, size)
--   p.icon(name, x, y, size, color)              -- bolt, crate, page, grid, aim, bars, flame, ...

local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local SensorHudStyle = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local HudModKit = {}

local function rgbOf(color, where)
    if type(color) ~= "cdata" then error(where .. ": a colour is a Color", 3) end
    return { color.r, color.g, color.b }, color.a
end

--- A painter for one element (see the top): `beginFrame(view, k)` readies it for a
--- frame at `k` window pixels per reference pixel; `api` is what the element's
--- `draw` gets.
---@return { beginFrame: fun(view: HudView, k: number), api: table }
function HudModKit.painter()
    local hp = HudPainter.new()
    local api = {}
    function api.line(color, width, x0, y0, x1, y1, bend)
        local c, a = rgbOf(color, "line")
        hp.line(c, a, width, x0, y0, x1, y1, "line", bend or 0)
    end
    function api.polyline(color, width, points)
        local c, a = rgbOf(color, "polyline")
        hp.polyline(c, a, width, points)
    end
    function api.rect(color, x, y, w, h)
        local c, a = rgbOf(color, "rect")
        hp.rect(c, a, x, y, w, h)
    end
    function api.circle(color, x, y, r)
        local c, a = rgbOf(color, "circle")
        hp.round("circle", c, a, x, y, r)
    end
    function api.ring(color, x, y, r)
        local c, a = rgbOf(color, "ring")
        hp.round("ring", c, a, x, y, r)
    end
    function api.arc(color, width, x, y, r, start, sweep)
        local c, a = rgbOf(color, "arc")
        hp.arc(c, a, width, x, y, r, start, sweep)
    end
    function api.triangle(color, x0, y0, x1, y1, x2, y2)
        local c, a = rgbOf(color, "triangle")
        hp.triangle(c, a, x0, y0, x1, y1, x2, y2)
    end
    function api.text(text, x, y, size, color, align)
        local c, a = rgbOf(color, "text")
        hp.text(tostring(text), x, y, size, c, a, align or "left")
    end
    function api.textWidth(text, size) return hp.textWidth(tostring(text), size) end
    function api.icon(name, x, y, size, color)
        local c, a = rgbOf(color, "icon")
        hp.icon(name, x, y, size, c, a)
    end
    return {
        beginFrame = function(view, k)
            hp.beginFrame(k, view.alpha)
            hp.anchor(view.x, view.y)
        end,
        api = api,
    }
end

local function colorOf(rgb, a) return (Color(rgb[1], rgb[2], rgb[3], a or 1)) end

--- The HUD's colours, as a mod's element type gets them (`Colors`): new
--- Colors each call, so code that changes one changes only its own element
--- type's (which its elements share).
---@return table<string, Color>
function HudModKit.colors()
    local style = SensorHudStyle.STYLE
    local colors = {
        hud = colorOf(style.hud), cyan = colorOf(style.cyan), pale = colorOf(style.pale),
        white = colorOf(style.white), dim = colorOf(style.pale, 0.35), warning = colorOf(style.unknown),
        danger = colorOf(style.standing.hostile), good = colorOf(style.standing.owned),
    }
    for name, rgb in pairs(style.standing) do colors[name] = colors[name] or colorOf(rgb) end
    return colors
end

return HudModKit

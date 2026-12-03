local DrawEx = require("UI.DrawEx")

-- The look of the map's panels, buttons and text: the docked station screens' style (their palette,
-- type, chamfered glass panels, panel heads and button looks: `UI/HmGui/Views/Gameplay/Docked/Style`),
-- drawn immediately (Imm) over the map, since the map's overlay follows the hologram each frame. Sizes
-- are design pixels of a 1920 x 1080 screen, times `scale`.

local MapStyle = {}

---@param hex string "rrggbb"
---@return number[] r, g, b
local function rgb(hex)
    return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255 }
end

-- The docked layouts' palette: deep-space ground, glass panels, a blue hologram accent, green for
-- up, red for down, amber for warnings. Each { r, g, b, a }.
MapStyle.Color = {
    Void = { 0.039, 0.055, 0.075, 1 },
    Panel = { 0.067, 0.102, 0.137, 0.9 },
    Raise = { 0.114, 0.165, 0.216, 1 },
    Line = { 150 / 255, 180 / 255, 214 / 255, 0.24 },
    Line2 = { 176 / 255, 204 / 255, 236 / 255, 0.5 },
    Line3 = { 150 / 255, 180 / 255, 214 / 255, 0.09 },
    Ink = { 0.89, 0.918, 0.949, 1 },
    Ink2 = { 0.635, 0.694, 0.765, 1 },
    Ink3 = { 0.443, 0.506, 0.604, 1 },
    Holo = { 0.29, 0.639, 1.0, 1 },
    HoloDim = { 0.29, 0.639, 1.0, 0.14 },
    Cyan = { 0.373, 0.89, 1.0, 1 },
}
for name, hex in pairs({ Up = "14a38b", Down = "e0484f", UpInk = "4fd6b8", DownInk = "ff8288", Warn = "fab219" }) do
    local c = rgb(hex)
    MapStyle.Color[name] = { c[1], c[2], c[3], 1 }
end

-- Unageo for words, Share Tech Mono for numbers.
MapStyle.Font = {
    Regular = "Unageo-Regular",
    Medium = "Unageo-Medium",
    Semibold = "Unageo-Semibold",
    Number = "ShareTechMono",
}

-- The panels' cut top-left corner, design pixels.
local CHAMFER = 15

-- The design scale: 1 at 1920 x 1080.
MapStyle.scale = 1

---Sets the design scale for a window `w` x `h`.
function MapStyle.setWindow(w, h)
    MapStyle.scale = math.max(0.6, math.min(w / 1920, h / 1080))
end

local ink = Color(1, 1, 1, 1)
---A reused Color of `c` ({ r, g, b, a }), its alpha times `alpha`.
function MapStyle.color(c, alpha)
    ink.r, ink.g, ink.b, ink.a = c[1], c[2], c[3], (c[4] or 1) * (alpha or 1)
    return ink
end

---Text in a box: `ax` 0 left, 0.5 centre, 1 right; centred vertically. Sizes in design pixels.
function MapStyle.text(s, size, x, y, w, h, c, alpha, face, ax)
    local k = MapStyle.scale
    DrawEx.TextAdditive(face or MapStyle.Font.Medium, s, math.floor(size * k + 0.5), x, y, w, h,
        c[1], c[2], c[3], (c[4] or 1) * (alpha or 1), ax or 0, 0.5)
end

---A glass panel with its top-left corner cut off, its border and the cut's brighter edge.
function MapStyle.panel(x, y, w, h, alpha)
    local C, cut = MapStyle.Color, CHAMFER * MapStyle.scale
    alpha = alpha or 1
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Panel, alpha))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(C.Line, alpha))
    DrawEx.SimpleTri(x, y, x + cut, y, x, y + cut, MapStyle.color(C.Void, alpha))
    DrawEx.SimpleLine(x, y + cut, x + cut, y, MapStyle.color(C.Line2, alpha), 1)
end

---A panel's head: its title in capitals and a dim note after it, over a rule. Returns the y under it.
function MapStyle.head(x, y, w, title, note, accent)
    local C, k = MapStyle.Color, MapStyle.scale
    local h = 34 * k
    MapStyle.text(title:upper(), 15, x + 14 * k, y, w, h, accent or C.Ink, 1, MapStyle.Font.Semibold)
    if note and note ~= "" then
        local font = Cache.Font(MapStyle.Font.Semibold, math.floor(15 * k + 0.5))
        local tw = font:getSize(title:upper()).z
        MapStyle.text(note, 12, x + 14 * k + tw + 10 * k, y, w, h, C.Ink3, 1, MapStyle.Font.Regular)
    end
    DrawEx.SimpleRect(x + 1, y + h, w - 2, 1, MapStyle.color(C.Line))
    return y + h + 6 * k
end

-- Button looks: text, ground, hover ground, border.
MapStyle.Button = {
    Plain = { text = MapStyle.Color.Ink, ground = { 0, 0, 0, 0 }, hover = MapStyle.Color.Raise, border = MapStyle.Color.Line2 },
    Selected = { text = MapStyle.Color.Cyan, ground = MapStyle.Color.HoloDim, hover = { 0.29, 0.639, 1.0, 0.22 }, border = MapStyle.Color.Holo },
}

---A button: its ground (or hover ground), border and text centred.
function MapStyle.button(x, y, w, h, title, look, hover, size)
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(hover and look.hover or look.ground))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(look.border))
    MapStyle.text(title, size or 13, x, y, w, h, look.text, 1, MapStyle.Font.Medium, 0.5)
end

---A label and a value on one line: the label dim, the value right-aligned (numbers in the number face).
function MapStyle.row(x, y, w, h, label, value, c)
    local C = MapStyle.Color
    MapStyle.text(label, 13, x, y, w * 0.55, h, C.Ink2, 1, MapStyle.Font.Regular)
    local numeric = tostring(value):match("^[%d%.,%s%%+%-−]+[%a%%]*$") ~= nil
    MapStyle.text(tostring(value), 13, x + w * 0.35, y, w * 0.65, h, c or C.Ink, 1,
        numeric and MapStyle.Font.Number or MapStyle.Font.Medium, 1)
end

return MapStyle

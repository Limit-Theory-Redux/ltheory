local DrawEx = require("UI.DrawEx")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

-- The map's panels, buttons and text in the docked screens' style (`Docked/Style`: its palette, type,
-- button looks and chamfered panels), drawn immediately (Imm) over the map, which follows the
-- hologram every frame: the immediate counterparts of that module's HmGui pieces. Sizes are design
-- pixels of a 1920 x 1080 screen, times `scale`. Colours are `Color`s or { r, g, b, a } arrays.

local MapStyle = {}

MapStyle.Color = Style.Color
MapStyle.Font = Style.Font
MapStyle.Button = Style.Button

-- The design scale: 1 at 1920 x 1080.
MapStyle.scale = 1

---Sets the design scale for a window `w` x `h`.
function MapStyle.setWindow(w, h)
    MapStyle.scale = math.max(0.6, math.min(w / 1920, h / 1080))
end

---r, g, b, a of a `Color` or an { r, g, b, a } array (alpha 1 when it has none).
local function rgba(c)
    if type(c) == "table" then return c[1], c[2], c[3], c[4] or 1 end
    return c.r, c.g, c.b, c.a
end

local ink = Color(1, 1, 1, 1)
---A reused Color of `c`, its alpha times `alpha`.
function MapStyle.color(c, alpha)
    local r, g, b, a = rgba(c)
    ink.r, ink.g, ink.b, ink.a = r, g, b, a * (alpha or 1)
    return ink
end

---Text in a box: `ax` 0 left, 0.5 centre, 1 right; centred vertically. Sizes in design pixels.
function MapStyle.text(s, size, x, y, w, h, c, alpha, face, ax)
    local r, g, b, a = rgba(c)
    DrawEx.TextAdditive(face or Style.Font.Medium, s, math.floor(size * MapStyle.scale + 0.5), x, y, w, h,
        r, g, b, a * (alpha or 1), ax or 0, 0.5)
end

local outline, halo = Color(0, 0, 0, 0.85), Color(0, 0, 0, 0.55)

---The font of `face` at `size` design pixels.
function MapStyle.font(face, size)
    return Cache.Font(face, math.max(8, math.floor(size * MapStyle.scale + 0.5)))
end

---Outlined text at (x, y) (its baseline), `ax` 0 left, 0.5 centred, 1 right.
function MapStyle.outlined(text, face, size, x, y, r, g, b, a, ax)
    local font = MapStyle.font(face, size)
    a = a * DrawEx.GetAlpha()
    ink.r, ink.g, ink.b, ink.a = r, g, b, a
    outline.a, halo.a = 0.85 * a, 0.55 * a
    local shift = ax and ax > 0 and font:getSize2(text).x * ax or 0
    font:drawOutlined(text, x - shift, y, ink, outline, halo)
end

-- A text without its last character (UTF-8).
local function shorter(text)
    return (text:gsub("[%z\1-\127\194-\244][\128-\191]*$", ""))
end

---`text` on one line of at most `w` pixels at `size` in `face`: cut to it with "…" when it is longer.
---@return string
function MapStyle.fit(text, face, size, w)
    local font = MapStyle.font(face, size)
    if font:getSize2(text).x <= w then return text end
    while #text > 0 and font:getSize2(text .. "…").x > w do text = shorter(text) end
    return (text:gsub("%s+$", "")) .. "…"
end

---`text` broken into lines of at most `w` pixels at `size` in `face`: at its own line breaks, between words, and
---inside a word that is wider than a line. With `max`, into that many at most: the last then ends in "…".
---@return string[]
function MapStyle.wrap(text, face, size, w, max)
    local font = MapStyle.font(face, size)
    local lines = {}
    for own in text:gmatch("[^\n]+") do
        local line = ""
        for word in own:gmatch("%S+") do
            local try = #line > 0 and (line .. " " .. word) or word
            if #line > 0 and font:getSize2(try).x > w then
                lines[#lines + 1] = line
                try = word
            end
            while font:getSize2(try).x > w do
                local head = shorter(try)
                while #head > 0 and font:getSize2(head).x > w do head = shorter(head) end
                if #head == 0 then break end
                lines[#lines + 1] = head
                try = try:sub(#head + 1)
            end
            line = try
        end
        if #line > 0 then lines[#lines + 1] = line end
    end
    if max and #lines > max then
        lines[max] = MapStyle.fit(lines[max] .. " " .. lines[max + 1], face, size, w)
        if lines[max]:sub(-3) ~= "…" then lines[max] = MapStyle.fit(lines[max] .. "…", face, size, w) end
        for i = #lines, max + 1, -1 do lines[i] = nil end
    end
    return lines
end

---Lines of text in boxes `h` high, one under the other; see `MapStyle.text`.
---@param lines string[]
function MapStyle.lines(lines, size, x, y, w, h, c, alpha, face, ax)
    for i, line in ipairs(lines) do
        MapStyle.text(line, size, x, y + (i - 1) * h, w, h, c, alpha, face, ax)
    end
end

---A glass panel with its top-left corner cut off, its border and the cut's brighter edge.
function MapStyle.panel(x, y, w, h, alpha)
    local C, cut = Style.Color, Style.CHAMFER * MapStyle.scale
    alpha = alpha or 1
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Panel, alpha))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(C.Line, alpha))
    DrawEx.SimpleTri(x, y, x + cut, y, x, y + cut, MapStyle.color(C.Void, alpha))
    DrawEx.SimpleLine(x, y + cut, x + cut, y, MapStyle.color(C.Line2, alpha), 1)
end

---A panel's head: its title in capitals and a dim note after it, over a rule. Returns the y under it.
function MapStyle.head(x, y, w, title, note, accent)
    local C, F, k = Style.Color, Style.Font, MapStyle.scale
    local h = 34 * k
    MapStyle.text(title:upper(), 15, x + 14 * k, y, w, h, accent or C.Ink, 1, F.Semibold)
    if note and note ~= "" then
        local font = Cache.Font(F.Semibold, math.floor(15 * k + 0.5))
        local tw = font:getSize(title:upper()).z
        MapStyle.text(note, 12, x + 14 * k + tw + 10 * k, y, w, h, C.Ink3, 1, F.Regular)
    end
    DrawEx.SimpleRect(x + 1, y + h, w - 2, 1, MapStyle.color(C.Line))
    return y + h + 6 * k
end

---A button in one of `Docked/Style`'s looks: its ground (or hover ground), border and text centred.
function MapStyle.button(x, y, w, h, title, look, hover, size)
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(hover and look.hover or look.ground))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(look.border))
    MapStyle.text(title, size or 13, x, y, w, h, look.text, 1, Style.Font.Medium, 0.5)
end

---A panel's close button: a small cross in an `s` x `s` square at `x`, `y`, brighter under the pointer.
---@return boolean hover Whether the pointer is over it
function MapStyle.close(x, y, s)
    local mp = Input:mouse():position()
    local hover = mp.x >= x and mp.x <= x + s and mp.y >= y and mp.y <= y + s
    if hover then DrawEx.SimpleRect(x, y, s, s, MapStyle.color(Style.Color.Line, 0.6)) end
    local cx, cy, r = x + s * 0.5, y + s * 0.5, s * 0.22
    local c = MapStyle.color(hover and Style.Color.Ink or Style.Color.Ink3)
    local lw = math.max(1, math.floor(1.5 * MapStyle.scale + 0.5))
    DrawEx.SimpleLine(cx - r, cy - r, cx + r, cy + r, c, lw)
    DrawEx.SimpleLine(cx - r, cy + r, cx + r, cy - r, c, lw)
    return hover
end

---A label and a value on one line: the label dim, the value right-aligned (numbers in the number face).
function MapStyle.row(x, y, w, h, label, value, c)
    local C, F = Style.Color, Style.Font
    MapStyle.text(label, 13, x, y, w * 0.55, h, C.Ink2, 1, F.Regular)
    local numeric = tostring(value):match("^[%d%.,%s%%+%-−]+[%a%%]*$") ~= nil
    MapStyle.text(tostring(value), 13, x + w * 0.35, y, w * 0.65, h, c or C.Ink, 1,
        numeric and F.Number or F.Medium, 1)
end

-- A jump gate's state as the map shows it: its name and colour (as its lights').
MapStyle.GateStates = {
    active = { name = "Working", color = { 0.55, 0.78, 1.0 } },
    damaged = { name = "Damaged, working", color = { 1.0, 0.55, 0.38 } },
    building = { name = "Being built", color = { 1.0, 0.72, 0.35 } },
    closed = { name = "Closed", color = { 0.95, 0.3, 0.26 } },
    derelict = { name = "Derelict", color = { 0.5, 0.52, 0.58 } },
}

return MapStyle

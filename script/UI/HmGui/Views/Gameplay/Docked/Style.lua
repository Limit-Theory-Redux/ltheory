-- The look of the docked station screens and the pieces they are drawn from: the palette and type of
-- the docked layouts, chamfered panels, labels, chips, buttons, the currency mark and small charts.
-- Everything here is raw HmGui, called while a screen draws (between Gui:beginGui and Gui:endGui).
-- Sizes are design pixels of a 1920 x 1080 screen; the docked screen's root container scales them to
-- the window (Gui:setScale).
--
-- Interaction is immediate: a clickable piece begins its container, asks `Style.hover()` whether the
-- mouse was over it in the last frame's layout, and reports a click when the left button went down
-- there this frame.

local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")

local Style = {}

---@param hex string "rrggbb"
---@param alpha number|nil
---@return Color
local function rgb(hex, alpha)
    return Color(tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
        tonumber(hex:sub(5, 6), 16) / 255, alpha or 1)
end

Style.rgb = rgb

-- The docked layouts' palette: deep-space ground, glass panels, a blue hologram accent, green for
-- money in and up, red for money out and down, amber for warnings, violet for where a mission
-- points and gold for its end.
Style.Color = {
    Void = rgb("0a0e13"),
    Rail = rgb("0d141b"),
    Panel = rgb("111a23", 0.96),
    PanelHi = rgb("17222e"),
    Raise = rgb("1d2a37"),
    Line = Color(150 / 255, 180 / 255, 214 / 255, 0.24),
    Line2 = Color(176 / 255, 204 / 255, 236 / 255, 0.5),
    Line3 = Color(150 / 255, 180 / 255, 214 / 255, 0.09),
    Ink = rgb("e3eaf2"),
    Ink2 = rgb("a2b1c3"),
    Ink3 = rgb("71819a"),
    Holo = rgb("4aa3ff"),
    HoloDim = rgb("4aa3ff", 0.14),
    Cyan = rgb("5fe3ff"),
    Up = rgb("14a38b"),
    Down = rgb("e0484f"),
    UpInk = rgb("4fd6b8"),
    DownInk = rgb("ff8288"),
    UpDim = rgb("14a38b", 0.18),
    DownDim = rgb("e0484f", 0.18),
    Warn = rgb("fab219"),
    WarnDim = rgb("fab219", 0.12),
    Go = rgb("2c7a4c"),
    GoHi = rgb("46a368"),
    -- Missions: violet marks what a mission asks for, gold its end.
    Mission = rgb("b48cff"),
    Gold = rgb("f2c46d"),
    GoldDim = rgb("f2c46d", 0.16),
    Clear = Color(0, 0, 0, 0),
}

-- Unageo for words, Share Tech Mono for numbers, Font Awesome (solid) for icons.
Style.Font = {
    Regular = "Unageo-Regular",
    Medium = "Unageo-Medium",
    Semibold = "Unageo-Semibold",
    Italic = "Unageo-Regular-Italic",
    Number = "ShareTechMono",
    Icon = "fa-solid-900",
}

-- Font Awesome code points.
Style.Icon = {
    Warning = "\u{f071}",
    CaretUp = "\u{f0d8}",
    CaretDown = "\u{f0d7}",
    AnglesUp = "\u{f102}",
    AnglesDown = "\u{f103}",
    Bolt = "\u{f0e7}",
    ChartLine = "\u{f201}",
    Truck = "\u{f0d1}",
    Check = "\u{f00c}",
    Ship = "\u{f21a}",
    Cube = "\u{f1b2}",
    Cubes = "\u{f1b3}",
    Info = "\u{f05a}",
    ArrowUp = "\u{f062}",
    ArrowDown = "\u{f063}",
    CaretRight = "\u{f0da}",
    XMark = "\u{f00d}",
    Plus = "\u{f067}",
    Play = "\u{f04b}",
    Stop = "\u{f04d}",
    Copy = "\u{f0c5}",
    Course = "\u{f124}",
    Ban = "\u{f05e}",
    Trash = "\u{f1f8}",
    Bars = "\u{f0c9}",
    Pencil = "\u{f303}",
    User = "\u{f007}",
    Star = "\u{f005}",
    Building = "\u{f1ad}",
    Crosshairs = "\u{f05b}",
    Flag = "\u{f024}",
    Handshake = "\u{f2b5}",
    Book = "\u{f02d}",
    Search = "\u{f002}",
    Rocket = "\u{f135}",
    Anchor = "\u{f13d}",
    ChevronLeft = "\u{f053}",
    ChevronRight = "\u{f054}",
}

-- Colours told apart in charts, one a series (a station's line), in this order.
Style.Series = {
    rgb("3987e5"), rgb("d95926"), rgb("199e70"), rgb("c98500"),
    rgb("d55181"), rgb("8d6be0"), rgb("4fb3bf"), rgb("a3a63a"),
}

local CHAMFER = 15 -- the panels' cut top-left corner, pixels
Style.CHAMFER = CHAMFER

------------------------------------------------------------------------------
-- Numbers

---1234567 -> "1,234,567"; -42 -> "−42" (a real minus sign).
---@param n number
---@return string
function Style.thousands(n)
    local negative = n < 0
    local s = tostring(math.floor(math.abs(n) + 0.5))
    local grouped = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (negative and "−" or "") .. grouped
end

---A change as a signed number: "+1,200", "−80".
---@param n number
---@return string
function Style.signed(n)
    if n > 0 then return "+" .. Style.thousands(n) end
    return Style.thousands(n)
end

---A ratio as a percentage with one decimal: 0.0213 -> "2.1%".
---@param ratio number
---@return string
function Style.percent(ratio)
    return string.format("%.1f%%", math.abs(ratio) * 100)
end

---A mass in kilograms: "380 kg" below a tonne, "1.2 t" from a tonne up.
---@param kg number
---@return string
function Style.mass(kg)
    if math.abs(kg) < 1000 then return Style.thousands(kg) .. " kg" end
    return string.format("%.1f t", kg / 1000)
end

---Game units as real distance: "850 m", "12,300 km"; a dash for none.
---@param units number
---@return string
function Style.distance(units)
    if units == math.huge then return "-" end
    local metres = units / ScaleConfig:toGameUnits(1, "starSystem")
    if metres < 10000 then return Style.thousands(math.floor(metres)) .. " m" end
    return Style.thousands(math.floor(metres / 1000)) .. " km"
end

---Economy seconds as a day of the game and a time: "D3 · 14:05" (the game starts on day 1); with
---`dayOnly`, "D3".
---@param seconds number
---@param dayOnly boolean|nil
---@return string
function Style.when(seconds, dayOnly)
    seconds = math.max(0, math.floor(seconds))
    local day = math.floor(seconds / 86400) + 1
    if dayOnly then return string.format("D%d", day) end
    return string.format("D%d · %02d:%02d", day, math.floor(seconds / 3600) % 24, math.floor(seconds / 60) % 60)
end

------------------------------------------------------------------------------
-- Basic pieces

---Adds a text.
---@param text string
---@param size number
---@param color Color|nil
---@param face string|nil a `Style.Font` name; Medium by default
function Style.text(text, size, color, face)
    Gui:text(text, Cache.Font(face or Style.Font.Medium, size), color or Style.Color.Ink)
end

---Adds a text in a box `width` wide (and `height` high), placed in the box by `h` (left by default),
---centred vertically. Text past the box's edge is clipped.
---@param text string
---@param width number|nil nil: as wide as the text
---@param size number
---@param color Color|nil
---@param face string|nil
---@param h AlignHorizontal|nil
---@param height number|nil
function Style.cell(text, width, size, color, face, h, height)
    Gui:beginStackContainer()
    if width then Gui:setFixedWidth(width) end
    if height then Gui:setFixedHeight(height) end
    Style.text(text, size, color, face)
    Gui:setAlignment(h or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---Adds a text that takes what its row leaves and asks for no width (see `Style.rect`): a long one is
---cut at the row's edge rather than widening the row.
---@param text string
---@param size number
---@param color Color|nil
---@param face string|nil
function Style.cutText(text, size, color, face)
    Gui:beginStackContainer()
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Style.text(text, size, color, face)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---Adds a text broken into lines no wider than `width`, between words.
---@param text string
---@param size number
---@param color Color|nil
---@param face string|nil
---@param width number
function Style.wrapped(text, size, color, face, width)
    Style.text(text, size, color, face)
    Gui:setMaxWidth(width)
    Gui:setTextWrap(true)
    Gui:setTextAlign(AlignHorizontal.Left)
end

---Adds what an empty list or choice shows in its place: dim text, broken into lines no wider than
---`width` when one is given.
---@param text string
---@param width number|nil
---@param size number|nil 13 by default
function Style.placeholder(text, width, size)
    if width then
        Style.wrapped(text, size or 13, Style.Color.Ink3, Style.Font.Regular, width)
    else
        Style.text(text, size or 13, Style.Color.Ink3, Style.Font.Regular)
    end
end

---Adds an icon (a `Style.Icon`).
---@param icon string
---@param size number
---@param color Color|nil
function Style.icon(icon, size, color)
    Style.text(icon, size, color, Style.Font.Icon)
end

---Adds a filled rectangle; a nil size stretches along that axis.
---@param width number|nil
---@param height number|nil
---@param color Color
function Style.rect(width, height, color)
    Gui:rect()
    -- A rect has no content to measure, so HmGui gives it a minimum of 20 pixels a side unless its size
    -- is fixed. A stretching side is fixed at 0, which stretching overrides, so it asks for no room.
    Gui:setFixedSize(width or 0, height or 0)
    if not width then Gui:setHorizontalAlignment(AlignHorizontal.Stretch) end
    if not height then Gui:setVerticalAlignment(AlignVertical.Stretch) end
    Gui:setBackgroundColor(color)
end

---The room a border `width` pixels wide takes, in design pixels, at `scale` (screen pixels per design
---pixel; the current container's by default): HmGui draws a border in whole screen pixels, at least
---one, so at a scale under 1 it takes more than its width. Count it where a border sits outside a
---fixed size.
---@param width number
---@param scale number|nil
---@return number
function Style.borderSize(width, scale)
    scale = scale or Gui:containerScale()
    return math.max(1, math.floor(width * scale + 0.5)) / scale
end

---Adds a horizontal rule across the parent.
---@param color Color|nil
function Style.rule(color)
    Style.rect(nil, 1, color or Style.Color.Line3)
end

---Adds empty space: `width` x `height` pixels (nil: none along that axis).
---@param width number|nil
---@param height number|nil
function Style.gap(width, height)
    Gui:rect()
    Gui:setFixedSize(width or 0, height or 0)
    Gui:setBackgroundColor(Style.Color.Clear)
end

---Adds space that takes what the parent's other children leave along its layout's direction. It asks
---for no room of its own (see `Style.rect`), so it never widens its parent.
function Style.fill()
    Gui:rect()
    Gui:setFixedSize(0, 0)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(Style.Color.Clear)
end

------------------------------------------------------------------------------
-- Interaction

---Whether the mouse was over the widget just begun (or just added), in the last frame's layout.
---@return boolean
function Style.hover()
    return Gui:isMouseOver(FocusType.Mouse)
end

---Whether the left mouse button went down this frame.
---@return boolean
function Style.pressed()
    return Input:mouse():isPressed(MouseControl.Left)
end

---Whether the widget under the mouse was clicked this frame: `pressed`, with the sound of a click.
---@param moment ScreenMoment|nil What the click does; "click" when nil
---@return boolean
function Style.clicked(moment)
    if not Style.pressed() then return false end
    ScreenEvents:report(moment or "click")
    return true
end

------------------------------------------------------------------------------
-- Panels

---Sets the size of the widget just begun: a number is pixels, nil stretches along that axis and false
---leaves it the size of its content.
---@param width number|false|nil
---@param height number|false|nil
local function sizeOrStretch(width, height)
    if width then
        Gui:setFixedWidth(width)
    elseif width == nil then
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    end
    if height then
        Gui:setFixedHeight(height)
    elseif height == nil then
        Gui:setVerticalAlignment(AlignVertical.Stretch)
    end
end

Style.sizeOrStretch = sizeOrStretch

---Begins a panel: a bordered glass box with its top-left corner cut off, whose children fill its
---width, top to bottom. `width` and `height` are pixels, nil to take what the parent leaves, or false
---to fit the content. End it with `Style.endPanel`.
---@param width number|false|nil
---@param height number|false|nil
function Style.beginPanel(width, height)
    Gui:beginStackContainer()
    sizeOrStretch(width, height)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(Style.Color.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(Style.Color.Line)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
end

---Ends a panel begun with `Style.beginPanel`: its cut corner is drawn over it, in the ground's colour
---with a brighter edge.
function Style.endPanel()
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(CHAMFER, CHAMFER)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:triangle(Style.Color.Void, 0, 0, 1, 0, 0, 1, false)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:line(Style.Color.Line2, 0, 1, 1, 0, false)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:endContainer()
    Gui:endContainer()
end

---A panel's head: its title in capitals (or what a function in its place adds), a dim note after it,
---and room on the right for whatever `right` adds (a total, a toggle), over a rule.
---@param title string|fun()
---@param note string|nil
---@param right function|nil adds the head's right-hand content
function Style.panelHead(title, note, right)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(44)
    Gui:setPadding(20, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if type(title) == "function" then title() else Style.text(title:upper(), 15, nil, Style.Font.Semibold) end
    if note and note ~= "" then Style.text(note, 12, Style.Color.Ink3, Style.Font.Regular) end
    Style.fill()
    if right then right() end
    Gui:endContainer()
    Style.rule(Style.Color.Line)
end

---A row of column headings, in small dim capitals. `columns` lists `{ text, width, align }`; a nil
---width stretches.
---@param columns { [1]: string, [2]: number|nil, [3]: AlignHorizontal|nil }[]
---@param paddingX number|nil
function Style.columnHeads(columns, paddingX)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(paddingX or 16, 0)
    for _, column in ipairs(columns) do
        Gui:beginStackContainer()
        sizeOrStretch(column[2], 30)
        Style.text(column[1]:upper(), 11, Style.Color.Ink3, Style.Font.Medium)
        Gui:setAlignment(column[3] or AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    Gui:endContainer()
    Style.rule()
end

------------------------------------------------------------------------------
-- Lists

-- Each list by its id: the rows scrolled past, how many rows it has and how many it has room for.
local lists = {}
-- Rows a wheel notch scrolls; the height of a list's foot.
local WHEEL_ROWS = 3
local LIST_FOOT_H = 30

---Begins a list of `count` rows, each `rowH` high with its rule; add rows `first` to `last`, then end
---it with `Style.endList`. The list takes the height its parent leaves (or `rows` rows' worth) and asks
---for none, so a long list never makes the screen grow: the rows that fit show, and the wheel scrolls
---through the rest while the mouse is over it.
---@param id string the list's own name, under which its scroll is kept
---@param count integer
---@param rowH number
---@param rows integer|nil the most rows shown; nil: as many as fit
---@return integer first, integer last
function Style.beginList(id, count, rowH, rows)
    local list = lists[id] or { scroll = 0 }
    lists[id] = list
    Gui:beginVerticalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if rows then
        Gui:setFixedHeight(math.min(count, rows) * rowH)
        list.room = rows
    else
        -- Fixed at 0, which stretching overrides (see `Style.rect`): it takes what is left and asks for
        -- nothing. Its height is last frame's, none on its first, when every row is added (and clipped).
        Gui:setFixedHeight(0)
        Gui:setVerticalAlignment(AlignVertical.Stretch)
        local height = Gui:containerSize().y / Gui:containerScale()
        list.room = height > 0 and math.max(1, math.floor(height / rowH)) or count
    end
    if list.room < count and Gui:isMouseOver(FocusType.Scroll) then
        local wheel = Input:mouse():scroll().y
        if wheel > 0 then
            list.scroll = list.scroll - WHEEL_ROWS
        elseif wheel < 0 then
            list.scroll = list.scroll + WHEEL_ROWS
        end
    end
    list.scroll = math.max(0, math.min(count - list.room, list.scroll))
    list.count = count
    return list.scroll + 1, math.min(count, list.scroll + list.room)
end

---Forgets where a list was scrolled to: it shows from its first row next.
---@param id string
function Style.resetList(id) lists[id] = nil end

---Scrolls a list as little as it takes for a row to show.
---@param id string
---@param index integer
function Style.showRow(id, index)
    local list = lists[id]
    if not (list and list.room) then return end
    list.scroll = math.max(index - list.room, math.min(index - 1, list.scroll))
end

---Ends a list begun with `Style.beginList`. When not every row shows, a foot under it says which do,
---with buttons to page through them. A list one of its own rows reset (`Style.resetList`: what it does
---closed the page) has none.
---@param id string
function Style.endList(id)
    Gui:endContainer()
    local list = lists[id]
    if not list or list.room >= list.count then return end
    local last = math.min(list.count, list.scroll + list.room)
    Style.rule()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(LIST_FOOT_H)
    Gui:setPadding(16, 0)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local shown = string.format("%d–%d of %d · the wheel scrolls", list.scroll + 1, last, list.count)
    Style.text(shown, 11, Style.Color.Ink3, Style.Font.Regular)
    Style.fill()
    if Style.iconButton(Style.Icon.ArrowUp, 24, list.scroll > 0 and Style.Button.Plain or Style.Button.Off) then
        list.scroll = math.max(0, list.scroll - list.room)
    end
    if Style.iconButton(Style.Icon.ArrowDown, 24, last < list.count and Style.Button.Plain or Style.Button.Off) then
        list.scroll = list.scroll + list.room
    end
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- Chips and buttons

---Adds a small chip: an optional icon and a text on a tinted ground with a border of `color`.
---@param text string
---@param color Color the text, icon and border
---@param ground Color|nil the fill; clear by default
---@param icon string|nil a `Style.Icon`
---@param size number|nil the text size; 12 by default
function Style.chip(text, color, ground, icon, size)
    size = size or 12
    Gui:beginHorizontalContainer()
    Gui:setPadding(7, 3)
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(ground or Style.Color.Clear)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(color)
    if icon then Style.icon(icon, size - 2, color) end
    Style.text(text, size, color, Style.Font.Medium)
    Gui:endContainer()
end

---Adds a price change as a chip: green with an up caret for a rise, red with a down caret for a fall,
---grey for none.
---@param ratio number|nil the change as a fraction; nil shows a dash
function Style.changeChip(ratio)
    Gui:beginHorizontalContainer()
    Gui:setPadding(6, 3)
    Gui:setSpacing(4)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if not ratio then
        Style.text("–", 12, Style.Color.Ink3, Style.Font.Number)
    elseif ratio > 0.0005 then
        Gui:setBackgroundColor(Style.Color.UpDim)
        Style.icon(Style.Icon.CaretUp, 10, Style.Color.UpInk)
        Style.text(Style.percent(ratio), 12, Style.Color.UpInk, Style.Font.Number)
    elseif ratio < -0.0005 then
        Gui:setBackgroundColor(Style.Color.DownDim)
        Style.icon(Style.Icon.CaretDown, 10, Style.Color.DownInk)
        Style.text(Style.percent(ratio), 12, Style.Color.DownInk, Style.Font.Number)
    else
        Gui:setBackgroundColor(Style.Color.Line3)
        Style.text("0.0%", 12, Style.Color.Ink2, Style.Font.Number)
    end
    Gui:endContainer()
end

---@class DockedButtonLook
---@field text Color
---@field ground Color
---@field hover Color
---@field border Color

-- Button looks: plain (a line around), primary (green, for the action a screen is for), sell (red,
-- for selling goods), selected (a toggle that is on), and off (shown but not usable).
local Ink, Clear = Style.Color.Ink, Style.Color.Clear
Style.Button = {
    Plain = { text = Ink, ground = Clear, hover = Style.Color.Raise, border = Style.Color.Line2 },
    Primary = { text = rgb("dff7e8"), ground = rgb("2c7a4c", 0.35), hover = rgb("46a368", 0.5),
        border = rgb("46a368") },
    Sell = { text = rgb("ffe3e4"), ground = rgb("e0484f", 0.2), hover = rgb("e0484f", 0.34),
        border = Style.Color.Down },
    Selected = { text = Style.Color.Cyan, ground = Style.Color.HoloDim, hover = rgb("4aa3ff", 0.22),
        border = Style.Color.Holo },
    Off = { text = Style.Color.Ink3, ground = Clear, hover = Clear, border = Style.Color.Line },
}

---Adds a button with a text; returns true when it was clicked this frame. A button with the `Off`
---look never reports a click.
---@param title string
---@param width number|nil nil: as wide as its text and padding
---@param height number
---@param look DockedButtonLook|nil `Style.Button.Plain` by default
---@param size number|nil the text size; 13 by default
---@return boolean clicked
function Style.button(title, width, height, look, size)
    look = look or Style.Button.Plain
    Gui:beginStackContainer()
    if width then Gui:setFixedWidth(width) else Gui:setPadding(14, 0) end
    Gui:setFixedHeight(height)
    local hover = look ~= Style.Button.Off and Style.hover()
    if hover then ScreenEvents:hover(title) end
    Gui:setBackgroundColor(hover and look.hover or look.ground)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(look.border)
    Style.text(title, size or 13, look.text, Style.Font.Medium)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Style.clicked((look == Style.Button.Primary or look == Style.Button.Sell) and "confirm" or nil)
end

---Adds a button with an icon; returns true when it was clicked this frame.
---@param icon string a `Style.Icon`
---@param size number the button's side
---@param look DockedButtonLook|nil `Style.Button.Plain` by default
---@return boolean clicked
function Style.iconButton(icon, size, look)
    look = look or Style.Button.Plain
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    local hover = look ~= Style.Button.Off and Style.hover()
    Gui:setBackgroundColor(hover and look.hover or look.ground)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(look.border)
    Style.icon(icon, math.floor(size * 0.45), look.text)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Style.clicked()
end

---Adds a row of joined toggle buttons, one chosen. `options` lists `{ value, label, off }` (`off`: shown
---but not choosable). Returns the value clicked this frame, or nil.
---@param options { [1]: any, [2]: string, [3]: boolean|nil }[]
---@param current any
---@param width number|nil each button's width; nil fits its text
---@param height number|nil 28 by default
---@return any|nil
function Style.segmented(options, current, width, height)
    local clicked = nil
    Gui:beginHorizontalContainer()
    for _, option in ipairs(options) do
        local look = Style.Button.Plain
        if option[3] then look = Style.Button.Off elseif option[1] == current then look = Style.Button.Selected end
        if Style.button(option[2], width, height or 28, look, 12) then clicked = option[1] end
    end
    Gui:endContainer()
    return clicked
end

---Adds a number in a field-like box, `width` pixels wide.
---@param value number
---@param width number
function Style.valueBox(value, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 30)
    Gui:setBackgroundColor(Style.Color.Void)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(Style.Color.Line)
    Style.text(Style.thousands(value), 15, Style.Color.Ink, Style.Font.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

-- The slider being dragged (its id), until the left button comes up.
local dragging = nil
local SLIDER_H, THUMB = 18, 12

---Adds a slider `width` pixels wide for a whole number from `min` to `max`: a track filled up to the
---value, with a thumb. Pressed and dragged, it follows the mouse, past its ends too, until the button
---comes up. Returns the new value while it moves, else nil.
---@param id string names the slider, to follow its drag from frame to frame
---@param value number
---@param min number
---@param max number
---@param width number
---@return number|nil
function Style.slider(id, value, min, max, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, SLIDER_H)
    -- Where the slider was last frame in screen pixels, and this frame's screen pixels per design pixel.
    local pos, scale = Gui:containerPos(), Gui:containerScale()
    if Style.hover() and Style.pressed() then dragging = id end
    if dragging == id and not Input:mouse():isDown(MouseControl.Left) then dragging = nil end
    local moved, at = nil, nil
    if dragging == id and max > min then
        at = math.max(0, math.min(1, (Input:mouse():position().x - pos.x) / (scale * width)))
        local new = math.floor(min + at * (max - min) + 0.5)
        if new ~= value then
            moved, value = new, new
            ScreenEvents:report("step")
        end
    end
    -- While dragged, the thumb and the fill are at the cursor; the value snaps to its whole steps.
    local share = at or max > min and math.max(0, math.min(1, (value - min) / (max - min))) or 1
    Style.rect(nil, 4, Style.Color.Raise)
    Gui:setVerticalAlignment(AlignVertical.Center)
    Gui:rect()
    Gui:setFixedSize(width * share, 4)
    Gui:setBackgroundColor(Style.Color.Holo)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:rect()
    Gui:setFixedSize(THUMB, THUMB)
    Gui:setBackgroundColor(dragging == id and Style.Color.Cyan or Style.Color.Holo)
    Gui:setMarginLeft(math.max(0, math.min(width - THUMB, width * share - THUMB / 2)))
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    return moved
end

------------------------------------------------------------------------------
-- The currency mark and money

---Adds the currency mark (an L with two bars across its stem), `size` pixels high.
---@param size number
---@param color Color
function Style.currency(size, color)
    local thickness = math.max(1.2, size * 0.11)
    Gui:beginStackContainer()
    Gui:setFixedSize(size * 0.62, size)
    Gui:setVerticalAlignment(AlignVertical.Center)
    local strokes = {
        { 0.32, 0.08, 0.32, 0.92 }, -- the stem
        { 0.32, 0.92, 0.95, 0.92 }, -- the foot
        { 0.05, 0.56, 0.62, 0.40 }, -- the bars
        { 0.05, 0.74, 0.62, 0.58 },
    }
    for _, s in ipairs(strokes) do
        Gui:strokeBetween(color, s[1], s[2], s[3], s[4], 0, thickness)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    end
    Gui:endContainer()
end

---Adds an amount of money: the currency mark and the number.
---@param amount number
---@param size number
---@param color Color|nil
function Style.money(amount, size, color)
    color = color or Style.Color.Ink
    Gui:beginHorizontalContainer()
    Gui:setSpacing(math.max(3, size * 0.25))
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.currency(size * 0.8, color)
    Style.text(Style.thousands(amount), size, color, Style.Font.Number)
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- Charts

---Adds a small line chart of `values`, `width` x `height` pixels, scaled between their lowest and
---highest; green when the last value is at or above the first, red below.
---@param values number[]
---@param width number
---@param height number
function Style.sparkline(values, width, height)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    local n = #values
    if n >= 2 then
        local low, high = math.huge, -math.huge
        for _, v in ipairs(values) do low, high = math.min(low, v), math.max(high, v) end
        local span = math.max(high - low, 1e-6)
        local color = values[n] >= values[1] and Style.Color.Up or Style.Color.Down
        local function y(v) return 0.9 - 0.8 * (v - low) / span end
        for i = 2, n do
            Gui:strokeBetween(color, (i - 2) / (n - 1), y(values[i - 1]), (i - 1) / (n - 1), y(values[i]), 0, 1.5)
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        end
    end
    Gui:endContainer()
end

---Adds a balance bar `width` pixels wide: a thin track with a marker at `balance` (0 = all supply,
---0.5 = even, 1 = all demand), orange towards demand and blue towards supply, with a stub from the
---middle to the marker.
---@param balance number|nil nil: no orders, an empty track
---@param width number
function Style.balanceBar(balance, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 10)
    Gui:setVerticalAlignment(AlignVertical.Center)
    Style.rect(nil, 4, Style.Color.Line3)
    Gui:setVerticalAlignment(AlignVertical.Center)
    if balance then
        local b = math.max(0, math.min(1, balance))
        local color = b >= 0.5 and rgb("d95926") or rgb("3987e5")
        local from, to = math.min(0.5, b), math.max(0.5, b)
        if to - from > 0.01 then
            Gui:rect()
            Gui:setFixedSize(width * (to - from), 4)
            Gui:setBackgroundColor(Color(color.r, color.g, color.b, 0.55))
            Gui:setMarginLeft(width * from)
            Gui:setVerticalAlignment(AlignVertical.Center)
        end
        Gui:rect()
        Gui:setFixedSize(3, 10)
        Gui:setBackgroundColor(color)
        Gui:setMarginLeft(math.max(0, width * b - 1.5))
        Gui:setVerticalAlignment(AlignVertical.Center)
    end
    Gui:endContainer()
end

return Style

-- The docked screen's frame, its look, and the pieces its tabs are built of
-- (StationTabs draws the tabs with them):
--
--   +--------------------------------------------------------------------+
--   | STATION NAME  [SYSTEM] [OWNER] [KIND]       WALLET | SHIP  [UNDOCK]  |  header
--   +--------------------------------------------------------------------+
--   | HANGAR  MARKET  FACTORY  SHIP FITTING  NEARBY  BOUNTY      [REPAIR] |  tabs
--   +--------------------------------------------------------------------+
--   |                                                                    |
--   |   the tab: its own panels, laid out over the whole of this area    |
--   |                                                                    |
--   +--------------------------------------------------------------------+
--
-- Near-black panels with hairline borders, teal for what you act on (the
-- current tab, the main button, a selected row), soft teal for values and
-- the ship, headings in capitals, numbers in mono. Laid out at 1920 x
-- 1080 and scaled to the window (`StationFrame.scale`). Drawn straight with
-- Gui, so borders and colours are exact.

local Cache = require("Render.Cache")
local RichText = require("UI.HmGui.Components.Hud.RichText")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")

local Sfx = require("Shared.Audio.Sfx")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local Motion = require("UI.HmGui.Components.Motion")
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")
local ScrollBar = require("UI.HmGui.Components.ScrollBar")

local StationFrame = {}

--- The palette: the Edge look (UI/HmGui/Styles/EdgeStyle), the same
--- tokens as the HUD. Colour means something or is absent: ACCENT is what
--- you act on, VALUE a figure worth reading, GAIN and WARN profit and
--- trouble, ERROR a failed action. What kind a thing is (a crew, a module)
--- is told by its icon, not a colour.
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local EC = EdgeStyle.color
StationFrame.type = EdgeStyle.type
StationFrame.MIN_EFFECTIVE_PX = EdgeStyle.MIN_EFFECTIVE_PX
StationFrame.C = {
    BG = EC.bgDeep,             -- the screen
    HEAD = EC.bgSolid,          -- the header bar
    PANEL = EC.none,            -- a panel: open, on the screen
    TILE = EC.panel,            -- a stat tile, a field
    SELECT = EC.tealWash,       -- a selected row, a pressed button
    HOVER = EC.hover,           -- a row under the cursor
    RULE = EC.hair,             -- a panel's border, a rule
    ROW_RULE = EC.hairSoft,     -- between rows
    EDGE = EC.edge,             -- a button's or a field's border
    DASH = EC.edgeBright,       -- an empty slot's border
    TEXT = EC.text,
    SUB = EC.sub,
    DIM = EC.dim,
    ACCENT = EC.teal,           -- what you act on
    ACCENT_HI = EC.accentHi,
    VALUE = EC.value,           -- a figure worth reading, the ship
    WARN = EC.hostile,          -- hostile, damaged, short
    ERROR = EC.error,           -- a failed action
    GAIN = EC.friendly,         -- profit, done, friendly
    NONE = EC.none,
}
local C = StationFrame.C

--- The fonts: Roboto for headings and body, FiraMono for tabular figures and keys.
local F = {
    HEAD = "RobotoMedium",
    HEAD_SEMI = "Roboto",
    BODY = "Roboto",
    BODY_SEMI = "RobotoMedium",
    MONO = "FiraMono",
    MONO_MED = "FiraMonoMedium",
}
StationFrame.F = F

-- Row densities: a compact row holds one line, a card row a name over a
-- detail line (with an icon or badge beside them)
StationFrame.COMPACT = 32
StationFrame.CARD = 64

--- The scale: the layout is drawn for 1920 x 1080
---@return number
function StationFrame.scale()
    return math.max(0.6, math.min(2.0, Window:width() / 1920, Window:height() / 1080))
end

local u = 1 -- the scale of the frame being drawn
--- Design pixels to screen pixels
---@param n number
---@return integer
local function px(n) return math.floor(n * u + 0.5) end
StationFrame.px = px

------------------------------------------------------------------------------
-- Words and numbers

---@param n number
---@return string 1,234,567
local function grouped(n)
    n = tonumber(n) or 0
    local neg = n < 0
    local s = tostring(math.floor(math.abs(n) + 0.5))
    s = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (neg and "-" or "") .. s
end
StationFrame.grouped = grouped

--- Compact credit formatting ("9,500 cr", "102k cr", "1.25M cr")
---@param n number
---@return string
function StationFrame.credits(n)
    return PlayerWallet.format(n or 0)
end

--- A count, compact: "950", "9,500", "102k", "1.25M"
---@param n number
---@return string
function StationFrame.compact(n)
    return PlayerWallet.formatNumber(n or 0)
end

--- Signed compact credit formatting ("+102k cr", "-12.5k cr")
---@param n number
---@return string
function StationFrame.creditsSigned(n)
    n = tonumber(n) or 0
    return (n >= 0 and "+" or "") .. PlayerWallet.format(n)
end

--- Full-precision grouped credit formatting ("9,500 cr", "125,400 cr")
---@param n number
---@return string
function StationFrame.creditsExact(n)
    return grouped(n or 0) .. " cr"
end

--- Cargo hold / item volume formatting ("400 m³", "1,200 m³")
---@param n number
---@return string
function StationFrame.volume(n)
    return grouped(n or 0) .. " m³"
end

--- Signed cargo hold volume delta formatting ("+400 m³", "-150 m³")
---@param n number
---@return string
function StationFrame.volumeSigned(n)
    n = tonumber(n) or 0
    return (n >= 0 and "+" or "") .. grouped(n) .. " m³"
end

--- Hourly rate formatting for a value ("40 /h", "+2.5% /h")
---@param value string|number
---@return string
function StationFrame.perHour(value)
    local s = type(value) == "number" and grouped(value) or tostring(value or 0)
    return s .. " /h"
end

--- Compact hourly credit rate ("9,500 cr/h", "102k cr/h", "0 cr/h")
---@param n number
---@return string
function StationFrame.creditsPerHour(n)
    return PlayerWallet.formatNumber(n or 0) .. " cr/h"
end

--- Signed compact hourly credit rate ("+102k cr/h", "-12.5k cr/h")
---@param n number
---@return string
function StationFrame.creditsPerHourSigned(n)
    n = tonumber(n) or 0
    return (n >= 0 and "+" or "") .. PlayerWallet.formatNumber(n) .. " cr/h"
end

--- Resolve a scaled `Cache.Font` matching `StationFrame.txt`'s effective size clamping.
---@param name string the font
---@param size number|string design size or semantic role from `StationFrame.type`
---@return Font
local function resolveFont(name, size)
    local base = type(size) == "string" and (StationFrame.type[size] or StationFrame.type.body) or size
    ---@cast base number
    local design = math.max(StationFrame.type.caption, base)
    return Cache.Font(name, math.max(StationFrame.MIN_EFFECTIVE_PX, px(design)))
end
StationFrame.font = resolveFont

--- Truncate `s` to fit within `width` design pixels in `fontName` at `size`
--- (or semantic role from `StationFrame.type`), appending "…" when truncated.
---@param s string|nil
---@param width number design pixels
---@param fontName? string font name from `StationFrame.F` (default `F.BODY`)
---@param size? number|string design size or semantic role (default `StationFrame.type.body`)
---@return string
function StationFrame.truncate(s, width, fontName, size)
    local text = tostring(s or "")
    if text == "" or not width or width <= 0 then return "" end
    local font = resolveFont(fontName or F.BODY, size or StationFrame.type.body)
    return EdgeStyle.truncate(text, font, px(width))
end

--- Truncate `s` with `EdgeStyle.truncate` while preserving `prefix` and `suffix`
--- within `width` design pixels.
---@param prefix string
---@param s string|nil
---@param suffix string
---@param width number design pixels
---@param fontName? string font name from `StationFrame.F` (default `F.BODY`)
---@param size? number|string design size or semantic role (default `StationFrame.type.body`)
---@return string
function StationFrame.truncateAffix(prefix, s, suffix, width, fontName, size)
    if not width or width <= 0 then return "" end
    local text = tostring(s or "")
    local font = resolveFont(fontName or F.BODY, size or StationFrame.type.body)
    local fixedW = math.ceil(font:getSize(prefix .. suffix).z)
    local availW = math.max(0, px(width) - fixedW)
    return prefix .. EdgeStyle.truncate(text, font, availW) .. suffix
end

--- Format a station action failure message with an optional reason.
--- When `reason` is missing or blank, returns a plain fallback sentence.
---@param prefix string
---@param reason string|nil
---@return string
function StationFrame.failureText(prefix, reason)
    local detail = type(reason) == "string" and reason:match("^%s*(.-)%s*$") or ""
    if detail ~= "" then
        return prefix .. ": " .. detail
    end
    return prefix .. ". Action unavailable."
end

local Copy = require("Shared.Copy")

--- Format a count with its singular or plural noun ("1 stack", "0 stacks", "3 rounds").
---@param n number
---@param singular string
---@param plural? string
---@return string
function StationFrame.plural(n, singular, plural)
    return Copy.plural(n, singular, plural)
end

local ItemTiers = require("Shared.Definitions.ItemTiers")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")

--- An item's colour by its tier (color-blind-safe 5-tier palette)
---@param item ItemRef|nil ItemDefinition, FittingDefinition, or item id
---@return Color
function StationFrame.itemColor(item)
    return ItemTiers.colorOf(item)
end

--- Two letters for an item's badge: its words' initials, or its first two
---@param name string
---@return string
function StationFrame.itemCode(name)
    ---@type string[]
    local words = {}
    for w in tostring(name):gmatch("[%a%d]+") do words[#words + 1] = w end
    if #words >= 2 then return (words[1]:sub(1, 1) .. words[2]:sub(1, 1)):upper() end
    return tostring(name):sub(1, 2):upper()
end

------------------------------------------------------------------------------
-- Pieces

--- Text in a font at a design size (or semantic role from `StationFrame.type`).
--- (names in it -- systems, stations, factions, items -- are links: RichText)
---@param value string|number
---@param name string the font
---@param size number|string
---@param color Color|nil
local function txt(value, name, size, color)
    RichText.text(value, resolveFont(name, size), color or C.TEXT)
end
StationFrame.txt = txt

--- A small upper-case label: what a value or a section is
---@param value string
---@param color Color|nil
local function kicker(value, color)
    txt(tostring(value):upper(), F.BODY_SEMI, StationFrame.type.label, color or C.DIM)
end
StationFrame.label = kicker

--- The units a figure can end with: shown smaller and dim after it.
local UNITS = {
    cr = true, u = true, t = true, kg = true, ["m³"] = true, km = true, m = true,
    s = true, min = true, h = true, d = true, days = true, ["/h"] = true, ["/min"] = true,
    ["u/h"] = true, ["cr/u"] = true, ["cr/h"] = true, x = true, jump = true, jumps = true,
}

--- A figure and its unit ("9,500 cr", "+12.5k cr", "40 u", "1.2M m³"):
--- the number, then the unit. Nil for any other text.
---@param value string|number
---@return string|nil number, string|nil unit
local function splitUnit(value)
    if type(value) ~= "string" then return nil, nil end
    local num, unit = value:match("^([%+%-]?%d[%d,%.]*[kMB%%]?)%s+(%S+)$")
    if not num or not UNITS[unit] then return nil, nil end
    return num, unit
end

--- A figure in a font at a design size: its unit, if it has one, smaller
--- and dim after it (`splitUnit`); any other text as it is.
---@param value string|number
---@param name string the font
---@param size number
---@param color Color|nil
local function figureTxt(value, name, size, color)
    local num, unit = splitUnit(value)
    if not num or not unit then
        txt(value, name, size, color)
        return
    end
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setSpacing(px(math.max(2, size * 0.25)))
    txt(num, name, size, color)
    txt(unit, F.BODY, math.max(StationFrame.type.caption, math.floor(size * 0.72 + 0.5)), C.DIM)
    Gui:endContainer()
end
StationFrame.figureTxt = figureTxt

--- Text in a box of a fixed design width, aligned in it; a figure's unit
--- shows dim after it (`figureTxt`).
---@param width number
---@param value string|number
---@param name string
---@param size number
---@param color? Color
---@param align? AlignHorizontal
function StationFrame.cell(width, value, name, size, color, align)
    Gui:beginStackContainer()
    Gui:setFixedWidth(px(width))
    Gui:setClipping(true)
    figureTxt(value, name, size, color)
    Gui:setAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

--- `color`, lit for a moment when `value` changes (keyed by `label`)
---@param label string
---@param value number|string|boolean|nil
---@param color Color
---@return Color
local function flashed(label, value, color)
    local k = Motion.flash(Motion.key("sf." .. tostring(label)), value)
    return Motion.mix(color, C.ACCENT_HI, k * 0.85)
end
local cell = StationFrame.cell

--- A horizontal rule as wide as its parent
---@param color? Color
---@param thickness? number
function StationFrame.rule(color, thickness)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setFixedHeight(thickness or 1)
    Gui:setBackgroundColor(color or C.RULE)
    Gui:endContainer()
end
local rule = StationFrame.rule

--- A gap
---@param w? number
---@param h? number
function StationFrame.gap(w, h)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(w or 1), px(h or 1))
    Gui:endContainer()
end

--- Whether the last-begun box was clicked (call right after beginning it)
-- A button's flash as it is pressed (Motion.press)
local PRESS_FILL = EC.pressFill
local PRESS_EDGE = EC.pressEdge

---@param hover boolean
---@return boolean
local function clicked(hover)
    -- (not through a scroll bar: a press on one is the bar's)
    return hover and Input:mouse():isPressed(MouseControl.Left) and not ScrollBar.anyHovered()
end

-- Sort keys of text columns: A to Z first (numbers start highest first)
local TEXT_SORT = { name = true, kind = true, item = true, target = true, where = true, request = true,
    station = true, role = true }

--- How far a hold has come, as a fill over part of the current container
--- (sized as laid out last frame).
---@param progress number 0..1
---@param color Color
---@param up boolean it rises from the bottom, else it runs left to right
local function holdFill(progress, color, up)
    local size = Gui:containerSize()
    local w, h = size.x / Gui:containerScale(), size.y / Gui:containerScale()
    Gui:beginStackContainer()
    Gui:setFixedSize(up and w or w * progress, up and h * progress or h)
    Gui:setPosition(0, up and h * (1 - progress) or 0)
    Gui:setBackgroundColor(color)
    Gui:endContainer()
end

--- A key cap: `key` in mono in a hairline box (the shortcut beside what it
--- does). It fills up as the key is held (`progress`, 0..1).
---@param key string
---@param size number|nil
---@param progress number|nil
---@param fill Color|nil
function StationFrame.keycap(key, size, progress, fill)
    local held = (progress or 0) > 0
    Gui:beginStackContainer()
    Gui:setPadding(px(5), px(1))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(held and (fill or C.ACCENT) or C.DASH)
    if held then holdFill(progress or 0, EdgeStyle.alpha(fill or C.ACCENT, 0.45), true) end
    txt(key, F.MONO, size or StationFrame.type.mono, held and C.TEXT or C.DIM)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

-- Keyboard navigation. One list has the keys: the one the mouse last moved
-- over, else the first drawn (Tab passes them to the next). Up and down move
-- a cursor down its rows (held, they repeat), Page up / down by a page,
-- Home and End to the ends, and Enter does what a click on the row does.
-- Q and E step through the tabs. The cursor shows once a key moves it and
-- hides when the mouse moves.
---@class (exact) StationNav
---@field list string|nil the list with the keys
---@field cursor table<string, integer> each list's cursor row
---@field delta integer rows to move this frame
---@field side integer cards to move this frame, in a row of them (left and right)
---@field page integer pages to move this frame
---@field enter boolean
---@field tab integer tabs to step this frame
---@field cycle integer lists to step this frame (Tab)
---@field shown boolean whether the cursor shows
---@field mouseMoved boolean
---@field mx number|nil
---@field my number|nil
---@field held integer|nil the key repeating
---@field repeatAt number
local nav = { cursor = {}, delta = 0, side = 0, page = 0, enter = false, tab = 0, cycle = 0, shown = false,
    mouseMoved = false, repeatAt = 0 }
-- Scrolling lists: each list's first row shown
---@type table<string, integer>
local scrolls = {}
---@type table<string, string>
local scrollResetKeys = {}
-- The lists begun and not yet ended (innermost last), for `endList` (and
-- for `row`, which counts its rows)
---@class (exact) StationOpenList
---@field id string
---@field total integer
---@field visible integer
---@field first integer
---@field maxFirst integer
---@field length number
---@field keyed boolean
---@field cursor integer
---@field row integer
---@type StationOpenList[]
local openLists = {}
-- The lists drawn this frame and last, in order
---@type string[]
local listsNow = {}
---@type string[]
local listsLast = {}

--- Read the keys, once a frame, before the tab draws.
local function readNav()
    listsLast, listsNow = listsNow, {}
    nav.delta, nav.side, nav.page, nav.enter, nav.tab, nav.cycle = 0, 0, 0, false, 0, 0
    local m = Input:mouse():position()
    nav.mouseMoved = nav.mx ~= nil and (math.abs(m.x - nav.mx) + math.abs(m.y - (nav.my or 0))) > 3
    nav.mx, nav.my = m.x, m.y
    if nav.mouseMoved then nav.shown = false end
    -- A list gone (another tab): the keys go to the first one drawn
    if nav.list then
        local still = false
        for _, id in ipairs(listsLast) do if id == nav.list then still = true end end
        if not still then nav.list = nil end
    end
    -- Typing, a menu or a question up: the keys are theirs
    if require("UI.HmGui.Components.Default.TextView").typing() or require("UI.HmGui.Views.Gameplay.ContextMenu").isOpen()
        or (Meridian and Meridian.confirmationShowing and Meridian:confirmationShowing()) then
        nav.held = nil
        return
    end
    local now = Motion.now()
    ---@param key Button
    ---@param by integer
    ---@return integer
    local function step(key, by)
        if Input:isPressed(key) then
            nav.held, nav.repeatAt = key, now + 0.35
            return by
        end
        if nav.held == key and Input:isDown(key) and now >= nav.repeatAt then
            nav.repeatAt = now + 0.055
            return by
        end
        return 0
    end
    nav.delta = step(Button.KeyboardUp, -1) + step(Button.KeyboardDown, 1)
    nav.side = step(Button.KeyboardLeft, -1) + step(Button.KeyboardRight, 1)
    nav.page = step(Button.KeyboardPageUp, -1) + step(Button.KeyboardPageDown, 1)
    if Input:isPressed(Button.KeyboardHome) then nav.delta = -1e6 end
    if Input:isPressed(Button.KeyboardEnd) then nav.delta = 1e6 end
    -- (not Alt + Enter: that is the full screen)
    nav.enter = (Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardNumpadEnter))
        and not Input:isKeyboardAltDown()
    if Input:isPressed(Button.KeyboardTab) then nav.cycle = Input:isKeyboardShiftDown() and -1 or 1 end
    nav.tab = (Input:isPressed(Button.KeyboardQ) and -1 or 0) + (Input:isPressed(Button.KeyboardE) and 1 or 0)
    if nav.delta ~= 0 or nav.side ~= 0 or nav.page ~= 0 or nav.cycle ~= 0 or (nav.enter and nav.list) then nav.shown = true end
    -- Tab: the next list (of those drawn last frame) has the keys
    if nav.cycle ~= 0 and #listsLast > 0 then
        local at = 0
        for i, id in ipairs(listsLast) do if id == nav.list then at = i end end
        if at == 0 then at = nav.cycle > 0 and 0 or 1 end
        nav.list = listsLast[(at - 1 + nav.cycle) % #listsLast + 1]
        Sfx.play("ui_hover", 0.6)
    end
end

-- Failed actions: the reason shows in red beside the button that was
-- clicked, for a few seconds. Buttons are told apart by their order in
-- the frame and their label.
local FAIL_SECONDS = 4.5
local frameNo, buttonNo = 0, 0
---@type { frame: integer, index: integer, label: string }|nil
local lastClick = nil
---@type { index: integer, label: string, text: string, at: TimeStamp }|nil
local failure = nil

--- Show `text` in red next to the button clicked this frame (if any).
---@param text string
function StationFrame.failed(text)
    if lastClick and lastClick.frame == frameNo then
        Sfx.play("ui_error", 0.7, 0.15)
        failure = { index = lastClick.index, label = lastClick.label, text = text, at = TimeStamp.Now() }
    end
end

---@param index integer
---@param label string
---@return string|nil
local function failureFor(index, label)
    if not failure or failure.index ~= index or failure.label ~= label then return nil end
    if TimeStamp.Now():getDifference(failure.at) > FAIL_SECONDS then
        failure = nil
        return nil
    end
    return failure.text
end

-- Words kept in capitals when a label is put in sentence case
local ACRONYMS = {
    ai = "AI", hq = "HQ", xl = "XL", id = "ID", ok = "OK", eta = "ETA",
    ii = "II", iii = "III", iv = "IV",
}

---@param sp string
---@param unit string
---@return string
local function stripNumericUnit(sp, unit)
    local clean = unit:match("^([^%)%,%;%!%?]+)")
    if clean and UNITS[clean] then return "" end
    return sp .. unit
end

---@param tok string
---@return string
local function lowerSentenceToken(tok)
    if tok:find("^%d") then return tok end
    local low = tok:lower()
    return ACRONYMS[low] or low
end

---@param pre string
---@param c string
---@return string
local function capitalizeLeading(pre, c)
    return pre .. c:upper()
end

--- A label written in capitals, in sentence case ("THIS BASE (3)" ->
--- "This base (3)", "WAR" -> "War", "PACT 5k cr" -> "Pact 5k cr"):
--- capitals are for the small section labels only (`label`, `columns`,
--- `pair`). Genuine mixed-case text is left as is.
---@param s string
---@return string
function StationFrame.sentence(s)
    s = tostring(s or "")
    if not s:find("%u") then return s end
    local probe = s:gsub("[%+%-%(]?%d[%d,%.]*[kMB]?(%s*)(%S*)", stripNumericUnit)
    if probe:find("%l") then return s end
    local out = s:gsub("[%d%a]+", lowerSentenceToken)
    return (out:gsub("^(%W*)(%l)", capitalizeLeading))
end

-- Hold-to-confirm: the button pressed and held (its key), and since when
---@type { key: string, at: number, fired: boolean }|nil
local holding = nil

--- How far a hold button is held (0..1), and whether it went off this
--- frame. A press starts it, letting go or leaving the button stops it.
---@param key string
---@param hover boolean
---@return number progress, boolean fired, boolean tapped let go early
local function holdState(key, hover)
    local mouse = Input:mouse()
    if hover and mouse:isPressed(MouseControl.Left) then
        holding = { key = key, at = Motion.now(), fired = false }
        Sfx.play("ui_click", 0.4)
    end
    if not holding or holding.key ~= key then return 0, false, false end
    if not mouse:isDown(MouseControl.Left) or not hover then
        local early = not holding.fired
        holding = nil
        return 0, false, early
    end
    if holding.fired then return 1, false, false end
    local held = (Motion.now() - holding.at) / Config.ui.general.holdToConfirm
    if held >= 1 then
        holding.fired = true
        return 1, true, false
    end
    return held, false, false
end

---@type { text: string, at: number, x?: number, y?: number }|nil
local holdPopup = nil
---@type string|nil
local lastActiveTab = nil

--- A button. opts: kind "primary" (accent fill), "outline" (accent edge),
--- "on" (selected: accent on slate), "danger" (destructive: error red),
--- else plain; width, height, size,
--- enabled; hold (held for a moment to go off, filling up: for what
--- is hard to take back); popupHold (show hold hint as a floating popup
--- instead of shifting adjacent controls; defaults to true when `hold` is
--- enabled unless explicitly set to false). Returns whether it was clicked
--- (or held through).
--- A label in capitals is shown in sentence case (`sentence`).
---@param label string
---@param opts? UIStationButtonOpts
---@return boolean
function StationFrame.button(label, opts)
    opts = opts or {}
    local enabled = opts.enabled ~= false
    local usePopupHold = opts.popupHold == true or (opts.hold == true and opts.popupHold ~= false)
    buttonNo = buttonNo + 1
    local index = buttonNo
    local why = not usePopupHold and failureFor(index, label) or nil
    if why then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(12))
    end
    Gui:beginStackContainer()
    if opts.width then Gui:setFixedWidth(px(opts.width)) end
    Gui:setFixedHeight(px(opts.height or 34))
    ---@type number
    local pad
    if opts.pad ~= nil then
        pad = math.max(0, opts.pad)
        if opts.width then
            pad = math.min(pad, math.max(0, math.floor((opts.width - 1) / 2)))
        end
    elseif opts.width then
        pad = math.min(14, math.max(0, math.floor(opts.width / 8)))
    else
        pad = 14
    end
    Gui:setPadding(px(pad), 0)
    local hover = enabled and Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
    -- Pressed: it lights up, and pulses brighter as it is clicked
    local glow = enabled and Motion.press("sf.button|" .. label, hover and not opts.hold) or 0
    ---@type Color
    local color
    if opts.kind == "primary" then
        Gui:setBackgroundColor(enabled
            and Motion.mix(hover and EdgeStyle.alpha(EC.teal, 0.34) or EdgeStyle.alpha(EC.teal, 0.20), PRESS_FILL, glow)
            or C.SELECT)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(enabled and Motion.mix(hover and C.ACCENT_HI or C.ACCENT, PRESS_EDGE, glow) or C.RULE)
        color = enabled and C.TEXT or C.DIM
    elseif opts.kind == "outline" then
        Gui:setBackgroundColor(enabled
            and Motion.mix(hover and C.SELECT or C.NONE, PRESS_FILL, glow)
            or C.NONE)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(enabled
            and Motion.mix(hover and C.ACCENT_HI or C.ACCENT, PRESS_EDGE, glow)
            or C.RULE)
        color = enabled and C.ACCENT or C.DIM
    elseif opts.kind == "danger" then
        Gui:setBackgroundColor(enabled
            and Motion.mix(
                hover and EdgeStyle.alpha(C.ERROR, 0.24)
                    or EdgeStyle.alpha(C.ERROR, 0.10),
                EdgeStyle.alpha(C.ERROR, 0.45), glow)
            or C.NONE)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(enabled
            and Motion.mix(
                hover and C.ERROR or EdgeStyle.alpha(C.ERROR, 0.65),
                C.ERROR, glow)
            or C.RULE)
        color = enabled and C.ERROR or C.DIM
    else
        local on = opts.kind == "on"
        Gui:setBackgroundColor(Motion.mix((on or hover) and C.SELECT or C.NONE, PRESS_FILL, glow * 0.8))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(Motion.mix((on and enabled) and C.ACCENT or C.DASH, PRESS_EDGE, glow))
        color = not enabled and C.DIM or (on and C.ACCENT or C.TEXT)
    end
    ---@param size number
    local function labelText(size)
        local font = opts.font or F.BODY_SEMI
        if opts.plain then
            Gui:text(label, Cache.Font(font, math.max(StationFrame.MIN_EFFECTIVE_PX, px(size))), color)
        else
            txt(StationFrame.sentence(label), font, size, color)
        end
    end
    ---@type number
    local progress = 0
    local fired, tapped = false, false
    if opts.hold and enabled then
        progress, fired, tapped = holdState(index .. "|" .. label, hover)
        -- Held on the keyboard instead (its key): that shows too
        if opts.keyHeld then progress = math.max(progress, opts.keyHeld) end
    end
    -- How far it is held: its key cap fills up, or without one the button
    local holdColor = opts.kind == "danger" and C.ERROR or C.ACCENT_HI
    if progress > 0 and not opts.key then
        holdFill(progress, EdgeStyle.alpha(holdColor, 0.45), false)
        color = C.TEXT -- (it reads over the fill)
    end
    if opts.key then
        -- the label, and its key cap after it
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setSpacing(px(8))
        labelText(math.max(StationFrame.type.caption, opts.size or StationFrame.type.body))
        StationFrame.keycap(opts.key, StationFrame.type.mono, progress, holdColor)
        Gui:endContainer()
    else
        labelText(math.max(12, opts.size or 13))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end
    Gui:endContainer()
    if why then
        txt(why, F.BODY_SEMI, 13, C.ERROR)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    ---@type boolean
    local wasClicked
    if opts.hold then
        wasClicked = fired
        if tapped and not fired then
            if usePopupHold then
                local mp = Input:mouse():position()
                holdPopup = { text = "Hold to confirm", at = Motion.now(), x = mp and mp.x or nil, y = mp and mp.y or nil }
            else
                lastClick = { frame = frameNo, index = index, label = label }
                StationFrame.failed("Hold to confirm")
            end
        end
    else
        wasClicked = clicked(hover)
    end
    if fired then
        Sfx.play("ui_confirm", 0.6)
        holdPopup = nil
    end
    if wasClicked then
        if not opts.hold then Sfx.play("ui_click", 0.7) end
        lastClick = { frame = frameNo, index = index, label = label }
        if why then failure = nil end
    end
    return wasClicked
end
local button = StationFrame.button

--- A segmented switch: the options side by side in one hairline frame,
--- the current one lit. Returns the id clicked (not the current one), if
--- any. In place of a button that names its state ("MODE: DEPOSIT").
---@class (exact) StationOptionItem
---@field id string
---@field label string

---@param options StationOptionItem[] { id, label }
---@param current string
---@param opts { height?: number, size?: number, pad?: number }|nil { height, size, pad }
---@return string|nil
function StationFrame.segmented(options, current, opts)
    opts = opts or {}
    local picked = nil
    Gui:beginHorizontalContainer()
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.EDGE)
    for i, o in ipairs(options) do
        local on = o.id == current
        Gui:beginStackContainer()
        Gui:setFixedHeight(px(opts.height or 26))
        Gui:setPadding(px(opts.pad or 10), 0)
        local hover = not on and Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(on and C.SELECT or (hover and C.HOVER or C.NONE))
        txt(o.label, F.BODY_SEMI, opts.size or 12, on and C.ACCENT or (hover and C.TEXT or C.DIM))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        if i < #options then
            Gui:beginStackContainer()
            Gui:setFixedWidth(1)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
            Gui:setBackgroundColor(C.RULE)
            Gui:endContainer()
        end
        if clicked(hover) then
            Sfx.play("ui_hover", 0.75)
            picked = o.id
        end
    end
    Gui:endContainer()
    return picked
end

--- A row of filter chips; returns the one clicked, if any.
---@param list StationOptionItem[] { id, label }
---@param current string
---@return string|nil
---@param width number|nil each button's
function StationFrame.filters(list, current, width)
    local picked = nil
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(20))
    for _, f in ipairs(list) do
        local on = f.id == current
        Gui:beginStackContainer()
        if width then Gui:setFixedWidth(px(width)) end
        Gui:setFixedHeight(px(28))
        local hover = Gui:isMouseOver(FocusType.Mouse)
        txt(f.label, F.BODY_SEMI, 13, (on or hover) and C.TEXT or C.DIM)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        if on then
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
            Gui:setFixedHeight(1)
            Gui:setBackgroundColor(C.ACCENT)
            Gui:endContainer()
        end
        Gui:endContainer()
        if clicked(hover) and not on then
            Sfx.play("ui_hover", 0.75)
            picked = f.id
        end
    end
    Gui:endContainer()
    return picked
end

--- A small bordered chip of text
---@param value string|number
---@param color Color|nil
local function chip(value, color)
    Gui:beginStackContainer()
    Gui:setPadding(px(10), px(3))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.EDGE)
    txt(value, F.MONO, 13, color or C.SUB)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end
StationFrame.chip = chip

-- Item pictures, res/tex2d/item/<id>.png (made by tools/art/item_renders.py),
-- by item id: the texture, or false where an item has none.
-- Items whose rendered icon is byte-identical to another item share one PNG
-- (and one cached GPU texture) through this alias table.
---@type table<integer, integer>
local ITEM_ICON_ALIASES = {
    [32] = 31,   -- Riftwing Impeller -> Pulse Drive
    [64] = 31,   -- Wingbeat Thruster -> Pulse Drive
    [89] = 29,   -- Cogitator Core Mk II -> Cogitator Core
    [90] = 87,   -- Pulse Drive Mk II -> Wingbeat Thruster Mk II
    [93] = 66,   -- Mining Laser Mk II -> Mining Laser Mk I
    [105] = 104, -- Sunwell Collector Mk II -> Sunwell Collector
    [159] = 79,  -- Starfold Drive Mk II -> Starfold Drive
    [164] = 61,  -- Capacitor Shield Relay -> Aegis Cell
    [167] = 61,  -- Adaptive Shield Hardener -> Aegis Cell
    [168] = 85,  -- Adaptive Shield Hardener Mk II -> Aegis Cell Mk II
    [171] = 78,  -- Drone Control Unit -> Huntsman Triangulator
    [184] = 161, -- Sublight Thruster Assembly -> Overclocked Thruster Manifold
    [188] = 61,  -- Shield Emitter Matrix -> Aegis Cell
    [191] = 165, -- Ballistic Overcharger -> Tracking Computer
    [194] = 193, -- Overclocked Target Painter -> Long-Sight Optics Array
    [196] = 170, -- Microwarp Accelerator -> Warp Core Stabilizer
    [197] = 143, -- Slipstream Spool Coils -> Superconductor Coil
    [198] = 31,  -- Featherweight Composite Frame -> Pulse Drive
    [199] = 61,  -- Aegis Bastion Field -> Aegis Cell
    [202] = 61,  -- Overcharged Shield Capacitor -> Aegis Cell
    [203] = 153, -- Strip-Mining Overcharger -> Ore Stripper Co-Processor
    [204] = 78,  -- Deep-Core Survey Suite -> Huntsman Triangulator
    [206] = 162, -- Expanded Freight Frame -> Bulkhead Cargo Racks
    [249] = 169, -- Mirage Shroud -> ECM Chaff Pod
    [250] = 248, -- Aether Sightline -> Maelstrom Anchor
    [251] = 248, -- Fury Conduit -> Maelstrom Anchor
    [252] = 31,  -- Aegis Bastion -> Pulse Drive
    [254] = 192, -- Siege Gyro-Stabilizer -> Heavy Gyrostabilizer
    [256] = 153, -- Vortex Siphon Booster -> Ore Stripper Co-Processor
    [257] = 153, -- Salvage Disassembler Rig -> Ore Stripper Co-Processor
    [258] = 165, -- Graviton Tether Array -> Tracking Computer
    [259] = 61,  -- Repair Transfer Drone Bay -> Aegis Cell
    [260] = 78,  -- Sensor Relay Beacon -> Huntsman Triangulator
    [261] = 31,  -- Interdiction Pulse Generator -> Pulse Drive
    [262] = 77,  -- Cloaking Field Array -> Farseer Array
    [263] = 165, -- Siege Bastion Matrix -> Tracking Computer
    [266] = 79,  -- Deep-Space Fold Core -> Starfold Drive
    [267] = 153, -- Orbital Foundry Core -> Ore Stripper Co-Processor
}

local itemTextures = {} ---@type table<integer, Tex2D|false>

--- The rendered picture of an item, or nil when it has none.
---@param item ItemDefinition|nil
---@return Tex2D|nil
function StationFrame.itemTexture(item)
    if not item then return nil end
    local tex = itemTextures[item.id]
    if tex == nil then
        local iconId = ITEM_ICON_ALIASES[item.id] or item.id
        local name = "item/" .. iconId
        tex = Resource.Exists(ResourceType.Tex2D, name) and (Cache.Texture(name, true) --[[@as Tex2D]]) or false
        itemTextures[item.id] = tex
    end
    return tex or nil
end

--- An item's picture `size` design pixels square, or its kind's line icon
--- where it has no picture.
---@param item ItemDefinition|nil
---@param size number design pixels
function StationFrame.itemIcon(item, size)
    local tex = StationFrame.itemTexture(item)
    if tex then
        Gui:image(tex)
        Gui:setFixedSize(px(size), px(size))
    else
        LineIcon.draw(StationFrame.iconKind(item), px(size - 4), C.SUB)
    end
end

--- An item's picture in a hairline square, neutral (`iconBadge` for an item)
---@param itemOrId ItemRef|nil
---@param size number|nil design pixels (default 32)
function StationFrame.itemBadge(itemOrId, size)
    local d = size or 32
    Gui:beginStackContainer()
    Gui:setFixedSize(px(d), px(d))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.EDGE)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    StationFrame.itemIcon(ItemTiers.resolveItem(itemOrId), d - 2)
    Gui:endContainer()
end

--- An item badge: its picture in a frame of its tier's colour
---@param item ItemDefinition|nil
---@param size? number
function StationFrame.badge(item, size)
    local color = StationFrame.itemColor(item)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(size or 36), px(size or 36))
    Gui:setBackgroundColor(EdgeStyle.alpha(color, 0.14))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(color)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    StationFrame.itemIcon(item, math.floor((size or 36) * 0.9))
    Gui:endContainer()
end
local badge = StationFrame.badge

--- A letter badge in a colour (a slot kind)
---@param value string|number
---@param color Color
---@param size? number
function StationFrame.letter(value, color, size)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(size or 32), px(size or 32))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(color)
    txt(value, F.MONO_MED, 13, color)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

--- A kind's icon in a hairline square (what a row is: a crew, a module),
--- neutral: the icon tells the kind, not a colour.
---@param name string a LineIcon name
---@param size number|nil design pixels (default 32)
---@param color Color|nil the icon's tint (default SUB)
function StationFrame.iconBadge(name, size, color)
    local d = size or 32
    Gui:beginStackContainer()
    Gui:setFixedSize(px(d), px(d))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.EDGE)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    LineIcon.draw(name, px(d * 0.58), color or C.SUB)
    Gui:endContainer()
end

--- Two lines of text led by a kind's icon (`twoLine` with an icon).
---@param width number|nil design width, icon included
---@param icon string a LineIcon name
---@param top string
---@param bottom string|nil
---@param topFont string|nil
function StationFrame.iconLine(width, icon, top, bottom, topFont)
    local ICON, GAP = 22, 10
    Gui:beginHorizontalContainer()
    if width then Gui:setFixedWidth(px(width)) end
    Gui:setSpacing(px(GAP))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    LineIcon.draw(icon, px(ICON), C.SUB)
    StationFrame.twoLine(width and (width - ICON - GAP) or nil, top, bottom, C.TEXT, topFont)
    Gui:endContainer()
end

--- A label over a value
---@param label string
---@param value string|number
---@param valueColor? Color
---@param align? AlignHorizontal
---@param size? number
function StationFrame.stat(label, value, valueColor, align, size)
    Gui:beginVerticalContainer()
    Gui:setChildrenAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(4))
    kicker(label, C.DIM)
    figureTxt(value, F.MONO, size or 18, flashed(label, value, valueColor or C.TEXT))
    Gui:endContainer()
end

--- A tile: a label over a value, in a dark box
---@param width number|nil
---@param label string
---@param value string|number
---@param color? Color
function StationFrame.tile(width, label, value, color)
    Gui:beginVerticalContainer()
    if width then Gui:setFixedWidth(px(width)) end
    Gui:setPadding(px(14), px(12))
    Gui:setSpacing(px(4))
    Gui:setBackgroundColor(C.TILE)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.RULE)
    kicker(label, C.DIM)
    figureTxt(value, F.MONO, 18, flashed(label, value, color or C.TEXT))
    Gui:endContainer()
end

--- A bar: a share filled, in a dark trough; a change in it eases in
---@param width number|nil
---@param height number|nil
---@param frac number|nil
---@param color? Color
function StationFrame.bar(width, height, frac, color)
    frac = Motion.ease(Motion.key("sf.bar"), math.max(0, math.min(1, frac or 0)))
    Gui:beginStackContainer()
    if width then Gui:setFixedWidth(px(width)) else Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top) end
    Gui:setFixedHeight(px(height or 4))
    Gui:setBackgroundColor(EC.track)
    if frac > 0 then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
        Gui:setPercentWidth(math.max(0.5, frac * 100))
        Gui:setBackgroundColor(color or C.VALUE)
        Gui:endContainer()
    end
    Gui:endContainer()
end

--- Begin a panel of a fixed design size (nil: as its content); end it with
--- `endPanel`. opts: accent (an amber border), pad, spacing, fill (bg).
---@param width? number
---@param height? number
---@param opts? UIStationPanelOpts
function StationFrame.panel(width, height, opts)
    opts = opts or {}
    Gui:beginVerticalContainer()
    if width then Gui:setFixedWidth(px(width)) end
    if height then Gui:setFixedHeight(px(height)) end
    Gui:setBackgroundColor(opts.fill or C.PANEL)
    if opts.accent then
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.ACCENT)
    end
    local pad = opts.pad
    if pad then Gui:setPadding(px(pad), px(opts.padY or pad)) end
    if opts.spacing then Gui:setSpacing(px(opts.spacing)) end
end
function StationFrame.endPanel()
    Gui:endContainer()
end

--- A panel's title bar: a heading, a note beside it, and room on the right
--- (`right`, a function drawing into it).
---@param title string
---@param note? string
---@param right? fun()
---@param size? number
function StationFrame.titleBar(title, note, right, size)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(14), px(12))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(16))
    -- Capitals in: sentence case ("HANGAR" -> "Hangar"); a name keeps its
    -- own ("The Solaevane Concord")
    if not title:find("%l") then title = title:sub(1, 1):upper() .. title:sub(2):lower() end
    txt(title, F.BODY_SEMI, size and size - 1 or 18, C.TEXT)
    if note then txt(note, F.BODY, 13, C.DIM) end
    Gui:endContainer()
    if right then
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(px(8))
        right()
        Gui:endContainer()
    end
    Gui:endContainer()
    rule()
end

--- A table's column heads. cols: { { width, label, align, sortKey } }
--- When `sortState` ({ key, asc }) is passed, columns with a 4th `sortKey`
--- element are clickable and display ▲ / ▼ when active.
---@param cols UIStationColumnDef[]
---@param padX? number
---@param sortState? UISortState
function StationFrame.columns(cols, padX, sortState)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setPadding(px(padX or 14), px(8))
    Gui:setSpacing(px(16))
    for _, c in ipairs(cols) do
        local sortKey = sortState and c[4]
        if sortState and sortKey then
            local active = sortState.key == sortKey
            local label = tostring(c[2]):upper() .. (active and (sortState.asc and " ▲" or " ▼") or "")
            local align = c[3] or AlignHorizontal.Left
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(c[1]))
            Gui:setPadding(0, px(2))
            Gui:setChildrenAlignment(align, AlignVertical.Center)
            local hover = Gui:isMouseOver(FocusType.Mouse)
            if hover then Gui:setBackgroundColor(C.HOVER) end
            txt(label, F.BODY_SEMI, StationFrame.type.label, active and C.VALUE or (hover and C.TEXT or C.DIM))
            Gui:setAlignment(align, AlignVertical.Center)
            Gui:endContainer()
            if clicked(hover) then
                Sfx.play("ui_click", 0.5)
                if sortState.key == sortKey then
                    sortState.asc = not sortState.asc
                else
                    sortState.key = sortKey
                    sortState.asc = TEXT_SORT[sortKey] == true
                end
            end
        else
            cell(c[1], tostring(c[2]):upper(), F.BODY_SEMI, StationFrame.type.label, C.DIM, c[3])
        end
    end
    Gui:endContainer()
    rule()
end

------------------------------------------------------------------------------
-- Searching and sorting, the same for every list: a search box over the
-- list (`search`, its words matched with `matches`), and sortable column
-- heads (`columns` with a sort key in a column's 4th slot, the state from
-- `sorter`, the rows put in order by `sortRows`). Both are remembered per
-- list for the session, so a list keeps its order between visits.
------------------------------------------------------------------------------

---@class (exact) StationSort: UISortState
---@field key string the column sorted on
---@field asc boolean

---@type table<string, StationSort>
local sorts = {}

--- A list's sort (made the first time with `key` and `asc`, then kept).
---@param id string
---@param key string
---@param asc boolean|nil (default: A to Z for text keys, highest first else)
---@return StationSort
function StationFrame.sorter(id, key, asc)
    local s = sorts[id]
    if not s then
        if asc == nil then asc = TEXT_SORT[key] == true end
        s = { key = key, asc = asc }
        sorts[id] = s
    end
    return s
end

--- Put `rows` in `sort`'s order, in place: `by` gives each sort key's value
--- of a row (a number, or a lower-cased string); `tie` breaks ties (a name).
---@generic T
---@param rows T[]
---@param sort StationSort
---@param by table<string, fun(row: T): (number|string)>
---@param tie (fun(row: T): string)|nil
---@return T[]
function StationFrame.sortRows(rows, sort, by, tie)
    local get = by[sort.key]
    local n = #rows
    if not get or n < 2 then return rows end
    ---@type integer[]
    local order = {}
    ---@type (number|string)[]
    local keys = {}
    ---@type string[]
    local ties = {}
    local copy = { rows[1] }
    for i = 1, n do
        local r = rows[i]
        order[i] = i
        copy[i] = r
        keys[i] = get(r)
        if tie then ties[i] = tie(r) end
    end
    table.sort(order, function(a, b)
        local va, vb = keys[a], keys[b]
        if va == vb then
            if tie then return ties[a] < ties[b] end
            return false
        end
        if sort.asc then return va < vb end
        return va > vb
    end)
    for i = 1, n do rows[i] = copy[order[i]] end
    return rows
end

--- A one-line text box (`width` design pixels): `onTyped` hears each change
--- (TextEntry.text, in the station's look).
---@param id string
---@param value string
---@param width number
---@param onTyped fun(s: string)
---@return TextEntryField
function StationFrame.textField(id, value, width, onTyped)
    return TextEntry.text(id, value, {
        width = px(width), size = px(13), color = C.TEXT, selection = C.SELECT,
    }, function(typed)
        Sfx.tick()
        onTyped(typed)
    end)
end

--- A list's search box: `hint` inside it while empty, a cross to clear it
--- (TextEntry.search, in the station's look). Returns what to look for,
--- trimmed and lower-cased ("" for everything).
---@param id string
---@param width number|nil design pixels (default 200)
---@param hint string|nil (default "Search")
---@return string
function StationFrame.search(id, width, hint)
    return TextEntry.search(id, {
        width = px(width or 200), height = px(28), hint = hint,
        font = Cache.Font(F.BODY, px(12)), size = px(13), pad = px(6),
        colors = {
            box = C.TILE, edge = C.RULE, edgeOn = C.VALUE, hint = C.DIM, text = C.TEXT,
            select = C.SELECT, cross = C.SUB, crossOn = C.TEXT,
        },
        onTyped = Sfx.tick,
    })
end

--- What a list's search box holds (as `search` returns it) without drawing
--- it: for filtering before the box is drawn.
---@param id string
---@return string
function StationFrame.query(id)
    return TextEntry.query(id)
end

--- Empty a list's search box.
---@param id string
function StationFrame.clearSearch(id)
    TextEntry.clearSearch(id)
end

--- Whether any of the texts holds `query` (from `search`; "" matches all).
---@param query string
---@param ... string|nil
---@return boolean
function StationFrame.matches(query, ...)
    if query == "" then return true end
    for i = 1, select("#", ...) do
        local s = select(i, ...)
        if s and s:lower():find(query, 1, true) then return true end
    end
    return false
end

--- Whether the mouse is inside the current container (as laid out last frame).
local function mouseInside()
    local pos, size = Gui:containerPos(), Gui:containerSize()
    local m = Input:mouse():position()
    return m.x >= pos.x and m.y >= pos.y and m.x < pos.x + size.x and m.y < pos.y + size.y
end

--- One line of the list being drawn, counted for the keyboard's cursor (a
--- row counts itself; a line drawn without `row`, a section's head, calls
--- this): whether the cursor is on it, and whether Enter was pressed there.
---@return boolean keyed, boolean enter
function StationFrame.navSlot()
    local list = openLists[#openLists]
    if not list then return false, false end
    list.row = list.row + 1
    local keyed = list.keyed and nav.shown and list.row == list.cursor
    return keyed, keyed and nav.enter
end

--- Begin a table row: returns hovered, clicked. `selected` lights it (and
--- an amber bar on its left). End it with `endRow`.
---@param height number
---@param selected? boolean
---@param padX? number
---@param spacing? number
---@return boolean hovered, boolean clicked
function StationFrame.row(height, selected, padX, spacing)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setFixedHeight(px(height))
    local hover = Gui:isMouseOver(FocusType.Mouse)
    -- An [Item] link in the row takes the hover from it: pointing at the
    -- name is still pointing at the row, and a click on it picks the row
    if not hover and ItemTooltip.linkHeldMouse() then hover = mouseInside() end
    -- On the list's scroll bar (which lies over the rows' right edge), or
    -- dragging it: the bar lights, not the row
    if ScrollBar.anyHovered() then hover = false end
    -- The keyboard's cursor, in the list with the keys
    local keyed, enter = StationFrame.navSlot()
    local mouseOver = hover
    if keyed then
        hover = true
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.ACCENT)
    end
    Gui:setBackgroundColor(selected and C.SELECT or (hover and C.HOVER or C.NONE))
    if selected then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
        Gui:setFixedWidth(px(3))
        Gui:setBackgroundColor(C.ACCENT)
        Gui:endContainer()
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setPadding(px(padX or 14), 0)
    Gui:setSpacing(px(spacing or 16))
    if enter then
        Sfx.play("ui_click", 0.6)
        return hover, true
    end
    return hover, clicked(mouseOver)
end
function StationFrame.endRow()
    Gui:endContainer()
    Gui:endContainer()
    rule(C.ROW_RULE)
end

--- A name with a smaller line under it
---@param width number|nil
---@param top string|number
---@param bottom? string
---@param topColor? Color
---@param topFont? string
---@param align? AlignHorizontal
function StationFrame.twoLine(width, top, bottom, topColor, topFont, align)
    Gui:beginVerticalContainer()
    if width then
        Gui:setFixedWidth(px(width))
        Gui:setClipping(true)
    end
    if align then Gui:setChildrenAlignment(align, AlignVertical.Center) end
    Gui:setSpacing(px(1))
    txt(top, topFont or F.BODY, 14, topColor or C.TEXT)
    if bottom and bottom ~= "" then txt(bottom, F.BODY, 12, C.DIM) end
    Gui:endContainer()
end

--- Two-line item cell with a tier-colored hoverable `[Item]` link on top
--- and a muted subtitle underneath.
---@param width number|nil design width
---@param itemOrId ItemRef|nil
---@param bottom string|nil subtitle
---@param maxChars integer|nil
---@param noIcon boolean|nil true where a badge already leads the row
function StationFrame.itemTwoLine(width, itemOrId, bottom, maxChars, noIcon)
    -- (no icon where a badge already leads the row)
    local ICON, GAP = noIcon and 0 or 26, noIcon and 0 or 10
    Gui:beginHorizontalContainer()
    if width then Gui:setFixedWidth(px(width)) end
    Gui:setSpacing(px(GAP))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if not noIcon then StationFrame.itemIcon(ItemTiers.resolveItem(itemOrId), ICON) end
    Gui:beginVerticalContainer()
    if width then Gui:setFixedWidth(px(width - ICON - GAP)) end
    Gui:setSpacing(px(1))
    ItemTooltip.link(itemOrId, { font = F.BODY_SEMI, size = px(14), maxChars = maxChars })
    if bottom and bottom ~= "" then txt(bottom, F.BODY, 12, C.DIM) end
    Gui:endContainer()
    Gui:endContainer()
end

local RESOURCE_GROUPS = {
    ["Ore"] = true, ["Raw Materials"] = true, ["Refined Materials"] = true,
    ["Gases"] = true, ["Waste"] = true,
}

--- Which icon an item gets (a LineIcon): "module", "ship", "resource" or
--- "cargo".
---@param item ItemDefinition|nil
---@return string
function StationFrame.iconKind(item)
    if not item then return "cargo" end
    if item.group == "Module" or item.group == "Weapon" then return "module" end
    if item.group == "Ship Hull" or (item.group == "Constructs" and item.displayName:find("Hull$")) then return "ship" end
    if RESOURCE_GROUPS[item.group] then return "resource" end
    return "cargo"
end

-- Scrolling lists: the first row each list shows, moved by the wheel while
-- the cursor is over it or by dragging the scroll bar on its right edge.
local BAR_W, BAR_HIT = 4, 16 -- the scroll bar's width, and how wide a strip takes a press
local STRIP_WHEEL = 3 -- how many cards a notch of the wheel moves a row of them

--- Open a scrolling list in the container just begun: its wheel, keys and
--- scroll bar. `length` is its height (a row's width) in pixels; `across`
--- for a row of cards, which the left and right keys move along too.
--- `over`: the mouse is where the wheel moves it.
---@param id string
---@param total integer
---@param visible integer
---@param length number
---@param over boolean
---@param across? boolean
---@return integer first
local function openList(id, total, visible, length, over, across)
    local state = { first = scrolls[id] or 1 }
    local maxFirst = math.max(1, total - visible + 1)
    if over then
        local wheel = Input:mouse():value(MouseControl.ScrollY)
        -- (a trackpad's sideways swipe moves a row too)
        if across and math.abs(wheel) <= 0.01 then wheel = -Input:mouse():value(MouseControl.ScrollX) end
        if math.abs(wheel) > 0.01 then
            local by = math.max(1, math.floor(math.abs(wheel))) * (across and math.min(STRIP_WHEEL, visible) or 1)
            state.first = state.first - (wheel > 0 and 1 or -1) * by
        end
    end
    -- The keys: the first list drawn has them unless another does, and the
    -- mouse moving over one gives them to it
    listsNow[#listsNow + 1] = id
    if not nav.list or (over and nav.mouseMoved) then nav.list = id end
    local keyed = nav.list == id
    local cursorState = { cursor = nav.cursor[id] or state.first }
    local delta = across and nav.delta + nav.side or nav.delta
    if keyed and total > 0 then
        local before = cursorState.cursor
        cursorState.cursor = math.max(1, math.min(total, cursorState.cursor + delta + nav.page * visible))
        if cursorState.cursor ~= before then Sfx.play("ui_hover", 0.5, 0.03) end
        -- keep it in view
        if nav.shown and (delta ~= 0 or nav.page ~= 0) then
            if cursorState.cursor < state.first then state.first = cursorState.cursor end
            if cursorState.cursor > state.first + visible - 1 then state.first = cursorState.cursor - visible + 1 end
        end
    end
    local cursor = math.max(1, math.min(math.max(1, total), cursorState.cursor))
    nav.cursor[id] = cursor
    local first = math.max(1, math.min(state.first, maxFirst))
    if maxFirst > 1 then
        local pos, size = Gui:containerPos(), Gui:containerSize()
        local hit = px(BAR_HIT) * Gui:containerScale()
        local x, y, w, h = pos.x + size.x - hit, pos.y, hit, size.y
        if across then x, y, w, h = pos.x, pos.y + size.y - hit, size.x, hit end
        local f = ScrollBar.drag("station:" .. id, x, y, w, h,
            (first - 1) / (maxFirst - 1), visible / total, across)
        if f then first = 1 + math.floor(f * (maxFirst - 1) + 0.5) end
    end
    scrolls[id] = first
    openLists[#openLists + 1] = { id = id, total = total, visible = visible, first = first, maxFirst = maxFirst,
        length = length, keyed = keyed, cursor = cursor, row = first - 1 }
    return first
end

--- Begin a list `visible` rows high (of `rowHeight`); returns the first and
--- last index to draw. End it with `endList`. With more rows than fit, a
--- scroll bar shows on its right edge.
---@param id string
---@param total integer
---@param visible integer
---@param rowHeight number
---@param resetKey? string
---@return integer first, integer last
function StationFrame.list(id, total, visible, rowHeight, resetKey)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    local height = px(visible * rowHeight)
    Gui:setFixedHeight(height)
    if resetKey ~= nil and scrollResetKeys[id] ~= resetKey then
        scrollResetKeys[id] = resetKey
        scrolls[id] = 1
        nav.cursor[id] = 1
    end
    local first = openList(id, total, visible, height, Gui:isMouseOver(FocusType.Scroll))
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    return first, math.min(total, first + visible - 1)
end

local ARROW_W, ARROW_GAP = 64, 10 -- a card row's arrows, and the space to its cards

--- One end's arrow of a row of cards: which way it goes and how many cards
--- are past that end (dim, when there are none). Clicking it moves the row
--- by a page.
---@param id string the row's
---@param way integer -1 back, 1 on
---@param hidden integer how many cards are past this end
---@param page integer how many it moves by
---@param height number design px
local function stripArrow(id, way, hidden, page, height)
    local live = hidden > 0
    Gui:beginStackContainer()
    Gui:setFixedSize(px(ARROW_W), px(height))
    local hover = live and Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and EdgeStyle.alpha(EC.teal, 0.34) or (live and EdgeStyle.alpha(EC.teal, 0.16) or C.NONE))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(live and C.ACCENT or C.RULE)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(px(8))
    Gui:beginStackContainer()
    Gui:setFixedSize(px(22), px(32))
    local x, tip = way < 0 and 1 or 0, way < 0 and 0 or 1
    Gui:triangle(live and C.ACCENT_HI or C.RULE, x, 0, tip, 0.5, x, 1, false)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:endContainer()
    if live then
        txt(hidden, F.BODY_SEMI, 18, C.TEXT)
        txt("more", F.BODY, 13, C.SUB)
    end
    Gui:endContainer()
    Gui:endContainer()
    if clicked(hover) then
        Sfx.play("ui_click", 0.6)
        scrolls[id] = math.max(1, (scrolls[id] or 1) + way * page) -- (openList keeps it in range)
    end
end

--- Begin a row of cards `cardW` wide across `width`; returns the first and
--- last index to draw. The wheel moves it, and where more cards than fit,
--- an arrow at each end says how many are past it and a scroll bar runs
--- along the bottom. Each card calls `navSlot`. End it with `endStrip`.
---@param id string
---@param total integer
---@param cardW number
---@param width number
---@param height number
---@param gap number
---@return integer first, integer last
function StationFrame.strip(id, total, cardW, width, height, gap)
    ---@type integer
    local visible = math.max(1, math.floor((width + gap) / (cardW + gap)))
    local inner = width
    local arrows = total > visible
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(ARROW_GAP))
    local over = Gui:isMouseOver(FocusType.Scroll) -- (the arrows too)
    if arrows then
        inner = width - 2 * (ARROW_W + ARROW_GAP)
        visible = math.max(1, math.floor((inner + gap) / (cardW + gap)))
        stripArrow(id, -1, math.min(scrolls[id] or 1, total - visible + 1) - 1, visible, height)
    end
    Gui:beginStackContainer()
    Gui:setFixedSize(px(inner), px(height))
    Gui:setClipping(true)
    local first = openList(id, total, visible, px(inner), over, true)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(px(gap))
    -- (with one more, cut at the edge, where there is room for some of it)
    local part = inner - visible * (cardW + gap) > 24 and 1 or 0
    return first, math.min(total, first + visible - 1 + part)
end

---@param height number design px, as `strip` was given
function StationFrame.endStrip(height)
    Gui:endContainer()
    local l = table.remove(openLists)
    if l and l.maxFirst > 1 then
        ScrollBar.draw(l.length, px(BAR_W), (l.first - 1) / (l.maxFirst - 1), l.visible / l.total,
            ScrollBar.dragging("station:" .. l.id), ScrollBar.hovered("station:" .. l.id), true)
    end
    Gui:endContainer()
    if l and l.maxFirst > 1 then stripArrow(l.id, 1, l.maxFirst - l.first, l.visible, height) end
    Gui:endContainer()
end

--- End a list begun with `list`, with its scroll bar if it has more rows than fit.
function StationFrame.endList()
    Gui:endContainer()
    local l = table.remove(openLists)
    if l and l.maxFirst > 1 then
        ScrollBar.draw(px(BAR_W), l.length, (l.first - 1) / (l.maxFirst - 1), l.visible / l.total,
            ScrollBar.dragging("station:" .. l.id), ScrollBar.hovered("station:" .. l.id))
    end
    Gui:endContainer()
end
--- A line under a list saying how many more there are past it, if any
---@param total integer
---@param last integer
---@param padX? number
function StationFrame.more(total, last, padX)
    if total > last then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(padX or 20), px(6))
        txt(string.format("%d more below", total - last), F.BODY, 12, C.DIM)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end
end

--- A total line at a panel's foot: a label on the left, a value on the right
---@param label string
---@param value string|number
---@param color? Color
function StationFrame.footer(label, value, color)
    rule()
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(12))
    txt(label, F.MONO, 14, C.DIM)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    txt(value, F.MONO, 14, color or C.VALUE)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
end

--- Lines of text wrapped to fit a width in pixels at a font, measured, and
--- remembered (the same text at the same width wraps the same every frame)
---@type table<string, string[]>
local wrapped = {}
local wrappedCount = 0
---@param value string
---@param font string
---@param sizePx integer
---@param widthPx integer
---@return string[]
local function wrapLines(value, font, sizePx, widthPx)
    local key = font .. "|" .. sizePx .. "|" .. widthPx .. "|" .. value
    local hit = wrapped[key]
    if hit then return hit end
    local f = Cache.Font(font, sizePx)
    ---@type string[]
    local lines = {}
    local line = ""
    for word in value:gmatch("%S+") do
        ---@type string
        local try = #line > 0 and (line .. " " .. word) or word
        if #line > 0 and f:getSize(try).z > widthPx then
            lines[#lines + 1] = line
            line = word
        else
            line = try
        end
    end
    if #line > 0 then lines[#lines + 1] = line end
    -- A bounded memory: start over now and then
    wrappedCount = wrappedCount + 1
    if wrappedCount > 400 then wrapped, wrappedCount = {}, 1 end
    wrapped[key] = lines
    return lines
end

--- Text that wraps at a design width (measured, so it fills the width)
---@param width number design width
---@param value string|number
---@param size number|nil design size (14)
---@param color Color|nil
---@param font string|nil (F.BODY)
function StationFrame.para(width, value, size, color, font)
    font = font or F.BODY
    local sizePx = math.max(StationFrame.MIN_EFFECTIVE_PX, px(math.max(StationFrame.type.caption, size or 14)))
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(3))
    for _, l in ipairs(wrapLines(tostring(value), font, sizePx, px(width))) do
        Gui:text(l, Cache.Font(font, sizePx), color or C.SUB)
    end
    Gui:endContainer()
end

--- A fact on a line: a small label on the left, its value on the right, the
--- width of a panel's content (so every fact's value lines up on the right)
---@param width number design width
---@param label string
---@param value string
---@param color Color|nil the value's
function StationFrame.pair(width, label, value, color)
    Gui:beginStackContainer()
    Gui:setFixedWidth(px(width))
    txt(tostring(label):upper(), F.BODY_SEMI, StationFrame.type.label, C.DIM)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    figureTxt(value, F.BODY_SEMI, 14, flashed(label, value, color or C.TEXT))
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
end

--- A row of stat tiles of one width, `perRow` to a row, as many rows as it
--- takes, so their columns line up. stats: { { label, value, color } }
---@param width number design width of the whole grid
---@param stats { [1]: string, [2]: string, [3]?: Color|nil }[]
---@param perRow integer
function StationFrame.tiles(width, stats, perRow)
    local gapW = 12
    -- A tile's border sits outside its fixed width: a pixel each side
    local tileW = math.floor((width - gapW * (perRow - 1)) / perRow - 2 / u)
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(gapW))
    for start = 1, #stats, perRow do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(gapW))
        for i = start, math.min(#stats, start + perRow - 1) do
            StationFrame.tile(tileW, stats[i][1], stats[i][2], stats[i][3])
        end
        Gui:endContainer()
    end
    Gui:endContainer()
end

--- A panel's body: padded, stacked, the panel's width less its padding
--- (`StationFrame.BODY_PAD` each side). End it with `endBody`.
StationFrame.BODY_PAD = 24
---@param spacing number|nil
function StationFrame.body(spacing)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(StationFrame.BODY_PAD), px(18))
    Gui:setSpacing(px(spacing or 14))
end
function StationFrame.endBody()
    Gui:endContainer()
end

--- A figure inline, for a title bar's right side: a small label, its value
---@param label string
---@param value string
---@param color Color|nil the value's
function StationFrame.figure(label, value, color)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(6))
    kicker(label, C.DIM)
    figureTxt(value, F.BODY_SEMI, 13, flashed(label, value, color or C.TEXT))
    Gui:endContainer()
    StationFrame.gap(10, 1)
end

--- A section's heading inside a panel's body: a title, and a note after it
---@param title string sentence case
---@param note string|nil
function StationFrame.heading(title, note)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(12))
    txt(title, F.BODY_SEMI, 15, C.TEXT)
    if note then txt(note, F.BODY, 13, C.DIM) end
    Gui:endContainer()
end

--- Design widths of `n` buttons side by side with a gap that, borders and
--- all, fill exactly `width` (the last takes what rounding leaves)
---@param width number design width
---@param n integer
---@param gap number|nil design gap (10)
---@return number[]
function StationFrame.split(width, n, gap)
    gap = gap or 10
    -- A button's border sits outside its fixed width: a pixel each side
    local edge = 2 / u
    local each = math.floor((width - gap * (n - 1)) / n - edge)
    ---@type number[]
    local out = {}
    for i = 1, n do out[i] = each end
    out[n] = width - gap * (n - 1) - (each + edge) * (n - 1) - edge
    return out
end

--- What an empty list says: a line on what is missing and a hint at how
--- to fill it, padded into the list's space
---@param width number|nil design width of the panel (default 520)
---@param title string
---@param hint string|nil
---@param icon string|nil a LineIcon name, dim beside it
function StationFrame.empty(width, title, hint, icon)
    local w = width or 520
    Gui:beginHorizontalContainer()
    Gui:setPadding(px(24), px(22))
    Gui:setSpacing(px(14))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    if icon then
        Gui:beginStackContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        LineIcon.draw(icon, px(26), C.DASH)
        Gui:endContainer()
    end
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(6))
    txt(title, F.BODY_SEMI, 15, C.SUB)
    if hint then StationFrame.para(w - 48 - (icon and 40 or 0), hint, 13, C.DIM) end
    Gui:endContainer()
    Gui:endContainer()
end

--- The stepper's geometry, the same for every stepper so they line up
--- when stacked: segment width, value width, height (design pixels)
StationFrame.STEP_W, StationFrame.STEP_VALUE_W, StationFrame.STEP_H = 52, 132, 40

--- One segment of a stepper: a label, lit under the cursor; returns clicked
---@param label string
---@param width number
---@return boolean
local function segment(label, width)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(width), px(StationFrame.STEP_H))
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and C.SELECT or C.NONE)
    txt(label, F.MONO, 13, hover and C.ACCENT or C.SUB)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    local wasClicked = clicked(hover)
    if wasClicked then Sfx.tick() end
    return wasClicked
end

--- A thin vertical rule a stepper's height
local function divider()
    Gui:beginStackContainer()
    Gui:setFixedSize(1, px(StationFrame.STEP_H))
    Gui:setBackgroundColor(C.RULE)
    Gui:endContainer()
end

--- A number stepper: one hairline box of equal segments, [-10|-1| value |+1|+10],
--- the value right-aligned in the middle; returns the new value. Every
--- stepper has the same geometry (STEP_W, STEP_VALUE_W), so two stacked
--- line up segment for segment.
---@param value integer
---@param steps { [1]: string, [2]: integer }[] { label, delta } on either side (negatives first)
---@param field UIComponent|TextEntryField|nil a UIComponent to render in the middle (a text field)
---@return integer
function StationFrame.stepper(value, steps, field)
    local result = value
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.DASH)
    for _, st in ipairs(steps) do
        if st[2] < 0 then
            if segment(st[1], StationFrame.STEP_W) then result = result + st[2] end
            divider()
        end
    end
    Gui:beginStackContainer()
    Gui:setFixedSize(px(StationFrame.STEP_VALUE_W), px(StationFrame.STEP_H))
    Gui:setBackgroundColor(C.TILE)
    Gui:setPadding(px(12), 0)
    if field then
        field:render()
    else
        txt(grouped(value), F.MONO, 16, C.TEXT)
    end
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    for _, st in ipairs(steps) do
        if st[2] > 0 then
            divider()
            if segment(st[1], StationFrame.STEP_W) then result = result + st[2] end
        end
    end
    Gui:endContainer()
    return result
end

------------------------------------------------------------------------------
-- The active ship: who, how it is, and its hold (the Hangar tab's right side)

--- opts: station, selected (item id picked in the hold), onPick(itemId),
--- rows (how many hold rows fit)
---@param width number
---@param height number
---@param opts? UIStationActiveShipOpts
function StationFrame.activeShip(width, height, opts)
    opts = opts or {}
    local game = Meridian
    StationFrame.panel(width, height)

    -- Who
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(18))
    Gui:setSpacing(px(12))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(12))
    txt("ACTIVE SHIP", F.BODY_SEMI, 12, C.VALUE)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(width - 160), 1)
    Gui:setBackgroundColor(C.RULE)
    Gui:endContainer()
    Gui:endContainer()
    local ship = PlayerFleet:active()
    txt(ship and ship.name or "No ship", F.HEAD, 28, C.TEXT)
    txt(PlayerFleet.classLine(ship), F.BODY, 14, C.DIM)
    txt(PlayerFleet.describe(ship), F.MONO, 12, C.SUB)

    local entity = game.playerShip
    local CoreComponents = require("Modules.Core.Components")
    local ConstructComponents = require("Modules.Constructs.Components")
    local valid = entity ~= nil and entity:isValid()
    local health = valid and entity and entity:get(CoreComponents.Health)
    local defense = valid and entity and entity:get(ConstructComponents.Defense)
    local loadout = valid and entity and entity:get(ConstructComponents.Loadout)
    ---@param cur number
    ---@param max number|nil
    ---@return string
    local function pct(cur, max)
        if not max or max <= 0 then return "—" end
        return string.format("%d%%", math.floor(100 * cur / max + 0.5))
    end
    local fitted = 0
    if loadout then
        for _ in pairs(loadout.weapons or {}) do fitted = fitted + 1 end
        for _ in pairs(loadout.modules or {}) do fitted = fitted + 1 end
    end
    local tileW = math.floor((width - 40 - 24) / 3)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(12))
    StationFrame.tile(tileW, "HULL", health and pct(health:getCurrentHealth(), health:getMaxHealth()) or "—",
        health and health:getCurrentHealth() < health:getMaxHealth() and C.WARN or C.TEXT)
    StationFrame.tile(tileW, "SHIELDS", defense and pct(defense:getCurrentShield(), defense:getMaxShield()) or "—")
    StationFrame.tile(tileW, "FITTED", tostring(fitted))
    Gui:endContainer()
    Gui:endContainer()
    rule()

    -- The hold
    local used, capacity = PlayerCargo:getLoad()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(10))
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    txt("CARGO HOLD", F.HEAD, 17, C.TEXT)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    txt(grouped(used), F.MONO, 14, C.TEXT)
    txt(" / " .. grouped(capacity) .. " m³", F.MONO, 14, C.DIM)
    Gui:endContainer()
    Gui:endContainer()
    local frac = capacity > 0 and used / capacity or 0
    StationFrame.bar(nil, 2, frac, frac > 0.9 and C.WARN or C.ACCENT)
    Gui:endContainer()
    rule()
    local nameW = width - 40 - 44 - 90 - 80 - 48
    local holdSort = StationFrame.sorter("hold", "name")
    StationFrame.columns({
        { 36, "" },
        { nameW, "ITEM", nil, "name" },
        { 90, "QTY", AlignHorizontal.Right, "units" },
        { 80, "VOLUME", AlignHorizontal.Right, "mass" },
    }, nil, holdSort)

    local rawRows = PlayerCargo:list()
    ---@type { item: ItemDefinition, units: integer }[]
    local rows = {}
    local value = 0
    for i, row in ipairs(rawRows) do
        rows[i] = row
        local quote = opts.station and MarketSystem:quote(opts.station, row.item.id)
        value = value + (quote and (quote.bid or quote.last) or 0) * row.units
    end
    ---@param row UIStockRow
    ---@return string
    local function name(row) return string.lower(row.item.displayName or "") end
    StationFrame.sortRows(rows, holdSort, {
        name = name,
        ---@param row UIStockRow
        ---@return integer
        units = function(row) return row.units or 0 end,
        ---@param row UIStockRow
        ---@return number
        mass = function(row) return (row.item.volume or row.item.mass or 0) * row.units end,
    }, name)
    local visible = math.max(1, opts.rows or 6)
    local first, last = StationFrame.list("hold", #rows, visible, StationFrame.CARD)
    if #rows == 0 then
        StationFrame.empty(width, "The hold is empty",
            "Buy goods on the Market, or mine and salvage out there: what you carry shows here.", "cargo")
    end
    for i = first, last do
        local row = rows[i]
        local _, click = StationFrame.row(StationFrame.CARD, opts.selected == row.item.id)
        badge(row.item, 36)
        StationFrame.itemTwoLine(nameW, row.item, row.item.group, 26, true)
        cell(90, grouped(row.units), F.MONO, 14, C.TEXT, AlignHorizontal.Right)
        cell(80, grouped((row.item.volume or row.item.mass or 0) * row.units) .. " m³", F.MONO, 14, C.SUB, AlignHorizontal.Right)
        StationFrame.endRow()
        if click and opts.onPick then opts.onPick(row.item.id) end
    end
    StationFrame.endList()
    StationFrame.more(#rows, last)
    StationFrame.footer("CARGO VALUE HERE", PlayerWallet.format(value))

    StationFrame.endPanel()
end

------------------------------------------------------------------------------
-- The header and the tab strip

local HEADER_H, TABS_H = 96, 44
local PAD = 64

--- A thin vertical rule, `h` design pixels tall
---@param h number
local function vrule(h)
    Gui:beginStackContainer()
    Gui:setFixedSize(1, px(h))
    Gui:setBackgroundColor(C.RULE)
    Gui:endContainer()
end

---@param args UIStationHeaderArgs
local function header(args)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setFixedHeight(px(HEADER_H))
    Gui:setPadding(px(PAD), 0)
    Gui:setBackgroundColor(C.HEAD)

    -- Left: docked where, and whose it is
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(px(28))
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(4))
    kicker("Docked", C.ACCENT)
    txt(args.title or "Station", F.BODY_SEMI, 24, C.TEXT)
    Gui:endContainer()
    for _, f in ipairs(args.facts or {}) do
        vrule(40)
        Gui:beginVerticalContainer()
        Gui:setSpacing(px(4))
        kicker(f.label)
        txt(f.value, F.BODY, 14, f.color or C.SUB)
        Gui:endContainer()
    end
    Gui:endContainer()

    -- Right: the wallet, the hold, the way out
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setSpacing(px(28))
    -- Credits, cargo and ship: one figure each, the same way, so they line up
    local dispCredits, creditTint, deltaText, deltaCol = UIJuice.walletDisplay(PlayerWallet:get())
    local used, capacity = PlayerCargo:getLoad()
    local ship = PlayerFleet:active()
    ---@param label string
    ---@param drawValue fun()
    ---@param note? string
    ---@param noteColor? Color
    local function figure(label, drawValue, note, noteColor)
        Gui:beginVerticalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(px(4))
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(8))
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        if note and noteColor then txt(note, F.BODY_SEMI, StationFrame.type.caption, noteColor) end
        kicker(label)
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        drawValue()
        Gui:endContainer()
        Gui:endContainer()
    end
    figure("Credits", function()
        txt(PlayerWallet.format(dispCredits), F.BODY_SEMI, 18, creditTint or C.TEXT)
    end, deltaText, deltaCol)
    figure("Cargo", function()
        txt(grouped(used), F.BODY_SEMI, 18, C.TEXT)
        txt(" / " .. grouped(capacity) .. " m³", F.BODY_SEMI, 18, C.DIM)
    end)
    figure("Ship", function()
        txt(ship and ship.name or "—", F.BODY_SEMI, 18, C.TEXT)
    end)
    if args.onSetHome then
        local homeLabel = args.isHome and "HOME STATION" or "SET HOME"
        if button(homeLabel, { height = 36, size = 13, pad = 14, kind = args.isHome and "on" or nil }) then
            args.onSetHome()
        end
    end
    if button("UNDOCK", { height = 36, size = 13, pad = 14, hold = true, popupHold = true,
        key = args.undockKey, keyHeld = args.undockHeld }) and args.onUndock then
        args.onUndock()
    end
    Gui:endContainer()

    Gui:endContainer()
end

---@param args UIStationTabStripArgs
local function tabStrip(args)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setFixedHeight(px(TABS_H))
    Gui:setPaddingEx(px(PAD - 14), 0, px(PAD), 0)

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    -- Q and E step through the tabs: their caps at the strip's ends
    Gui:beginStackContainer()
    Gui:setMarginEx(px(14), 0, px(2), 0)
    StationFrame.keycap("Q", StationFrame.type.mono)
    Gui:endContainer()
    local tabCount = #(args.tabs or {})
    local tabPad = tabCount >= 12 and 10 or 14
    local divMargin = tabCount >= 12 and 4 or 6
    for _, tab in ipairs(args.tabs or {}) do
        local active = tab.id == args.active
        if tab.divider then
            -- Between groups: a short rule
            Gui:beginStackContainer()
            Gui:setFixedSize(1, px(TABS_H * 0.4))
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginEx(px(divMargin), 0, px(divMargin), 0)
            Gui:setBackgroundColor(C.RULE)
            Gui:endContainer()
        end
        Gui:beginStackContainer()
        Gui:setFixedHeight(px(TABS_H))
        Gui:setPadding(px(tabPad), 0)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        txt(tab.label, F.BODY_SEMI, 13, active and C.TEXT or (hover and C.SUB or C.DIM))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        if active then
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
            Gui:setFixedHeight(px(2))
            Gui:setBackgroundColor(C.ACCENT)
            Gui:endContainer()
        end
        Gui:endContainer()
        if clicked(hover) and not active and args.onTab then
            Sfx.play("ui_hover", 0.75)
            holdPopup = nil
            args.onTab(tab.id)
        end
    end
    Gui:beginStackContainer()
    Gui:setMarginEx(px(2), 0, 0, 0)
    StationFrame.keycap("E", StationFrame.type.mono)
    Gui:endContainer()
    Gui:endContainer()

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setSpacing(px(8))
    for _, action in ipairs(args.actions or {}) do
        if button(action.label, { enabled = action.enabled, height = 32, size = 12, key = action.key })
            and action.callback then
            action.callback()
        end
    end
    Gui:endContainer()

    Gui:endContainer()
end

------------------------------------------------------------------------------

--- The main area's size, in design pixels: what a tab lays itself out in.
---@return number width, number height
function StationFrame.area()
    local sw, sh = Window:width() / u, Window:height() / u
    return math.floor(sw - 2 * PAD), math.floor(sh - HEADER_H - TABS_H - 2 - 36 - 32)
end

---@class (exact) StationDrawArgs: UIStationHeaderArgs, UIStationTabStripArgs
---@field body? fun(width: number, height: number)

--- Draw the docked screen.
---@param args StationDrawArgs { title, facts = {{label, value, color}}, tabs = {{id, label}},
---   active, onTab(id), actions = {{label, enabled, callback, key}}, onUndock(), undockKey,
---   body = function(width, height) drawing the tab in the main area }
function StationFrame.draw(args)
    u = StationFrame.scale()
    frameNo, buttonNo = frameNo + 1, 0
    readNav()
    -- Q / E: the tab before or after this one
    if nav.tab ~= 0 and args.onTab and args.tabs and #args.tabs > 1 then
        local at = 1
        for i, tab in ipairs(args.tabs) do if tab.id == args.active then at = i end end
        local tab = args.tabs[(at - 1 + nav.tab) % #args.tabs + 1]
        Sfx.play("ui_hover", 0.75)
        holdPopup = nil
        args.onTab(tab.id)
        args.active = tab.id
    end
    if args.active ~= lastActiveTab then
        lastActiveTab = args.active
        holdPopup = nil
    end
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(C.BG)
    Gui:setAlpha(Motion.appear("station"))

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    header(args)
    rule()
    tabStrip(args)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPaddingEx(px(PAD), 0, px(PAD), 0)
    rule()
    Gui:endContainer()

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPaddingEx(px(PAD), px(36), px(PAD), px(32))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(px(24))
    -- each tab fades in when it is picked
    Gui:setAlpha(Motion.appear("station.tab." .. tostring(args.active)))
    if args.body then
        local w, h = StationFrame.area()
        args.body(w, h)
    end
    Gui:endContainer()

    Gui:endContainer()

    -- Floating hold-to-confirm popup anchored near the cursor (clamped to window bounds),
    -- falling back to below the top-right UNDOCK button when no pointer coordinates exist.
    if holdPopup then
        local age = Motion.now() - holdPopup.at
        if age >= 2.2 then
            holdPopup = nil
        else
            local fade = age > 1.7 and math.max(0, (2.2 - age) / 0.5) or 1
            local padX, padY = px(12), px(6)
            if holdPopup.x and holdPopup.y then
                local win = Window:size()
                local winW, winH = win.x, win.y
                local fontSize = math.max(StationFrame.MIN_EFFECTIVE_PX, px(math.max(StationFrame.type.caption, 12)))
                local ts = Cache.Font(F.BODY_SEMI, fontSize):getSize(holdPopup.text)
                local popupW = ts.z + padX * 2 + 2
                local popupH = math.max(ts.w, fontSize) + padY * 2 + 2
                local margin = 8
                local gapX = 12

                local x = holdPopup.x + gapX
                if x + popupW > winW - margin then
                    x = holdPopup.x - popupW - gapX
                end
                local y = holdPopup.y - 6
                if y + popupH > winH - margin then
                    y = winH - popupH - margin
                end
                x = math.max(margin, math.min(winW - popupW - margin, x))
                y = math.max(margin, math.min(winH - popupH - margin, y))

                Gui:beginLayerAtPos(Vec2f(x, y))
                Gui:beginStackContainer()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
                Gui:setPadding(padX, padY)
                Gui:setBackgroundColor(EdgeStyle.alpha(EC.bgSolid, 0.96 * fade))
                Gui:setBorderWidth(1)
                Gui:setBorderColor(EdgeStyle.alpha(C.ERROR, 0.85 * fade))
                txt(holdPopup.text, F.BODY_SEMI, 12, EdgeStyle.alpha(C.ERROR, fade))
                Gui:endContainer()
                Gui:endLayer()
            else
                Gui:beginStackContainer()
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
                Gui:setMarginEx(0, px(HEADER_H - 14), px(PAD), 0)
                Gui:setPadding(padX, padY)
                Gui:setBackgroundColor(EdgeStyle.alpha(EC.bgSolid, 0.96 * fade))
                Gui:setBorderWidth(1)
                Gui:setBorderColor(EdgeStyle.alpha(C.ERROR, 0.85 * fade))
                txt(holdPopup.text, F.BODY_SEMI, 12, EdgeStyle.alpha(C.ERROR, fade))
                Gui:endContainer()
            end
        end
    end

    Gui:endContainer()
end

return StationFrame

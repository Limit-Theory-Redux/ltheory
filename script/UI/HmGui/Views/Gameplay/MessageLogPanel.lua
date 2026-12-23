local ffi = require("ffi")
local UIMouse = require("Input.UIMouse")

-- Bottom-left scrollable message log: boxless lines right above
-- MenuBarPanel's row. In flight the last two messages, and the rest of the
-- log while the cursor is on it. Captures every Meridian:notify() message with a
-- timestamp so the player can scroll back and review alerts at any time.

local RichText = require("UI.HmGui.Components.Hud.RichText")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")

local MessageLogPanel = {
    shown = true,
    expanded = false,
}

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

local WIDTH = 380
local LINE_H = 18
local COMPACT_LINES = 4
local GLANCE_MESSAGES = 2 -- in flight, with the cursor elsewhere
local OLDER_ALPHA = 0.8  -- all but the newest of those
local EXPANDED_LINES = 13
local STAMP_W = 52
local FONT_SIZE = E.type.caption
local HEADER_H = 20
-- Default clearance above a single-row MenuBarPanel (22 from bottom, 20 high) + 12px gap
local BOTTOM = 22 + 20 + 12
local BOTTOM_GAP = 12
local DOCKED_BOTTOM = 20

local scrollBack = 0 -- lines scrolled up from the newest line (0 = pinned to bottom)
local lastCount = 0

---@alias MessageLogEntry { at?: number, text: string, color?: ColorLike, count?: integer, _rich?: RichTextCache }
---@alias MessageLogDisplayLine { stamp: string, line: RichToken[], color: Color, count: integer }

---@type MessageLogEntry[]
local EMPTY_LOG = {}
---@type MessageLogDisplayLine[]|nil
local cachedLines = nil
---@type MessageLogEntry[]|nil
local cachedLog = nil
---@type integer|nil
local cachedLogVersion = nil
---@type integer|nil
local cachedRichVersion = nil
---@type Font|nil
local cachedFont = nil
---@type number|nil
local cachedTextW = nil
---@type ffi.ctype*|false|nil
local colorCType = nil

local hudScale = E.hudScale

---@param seconds number|nil
---@return string
local function formatTime(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    local m = math.floor(seconds / 60)
    local s = seconds % 60
    if m >= 60 then
        return string.format("%d:%02d:%02d", math.floor(m / 60), m % 60, s)
    end
    return string.format("%02d:%02d", m, s)
end

---@param c ColorLike|nil
---@return Color
local function resolveEntryColor(c)
    if not c then return C.text end
    if type(c) == "table" then
        return Color.from(c, 1.0)
    end
    if type(c) == "cdata" then
        if colorCType == nil then
            ---@type boolean, ffi.ctype*
            local ok, ct = pcall(ffi.typeof, "Color")
            colorCType = ok and ct or false
        end
        if colorCType and ffi.istype(colorCType, c) then
            ---@cast c -Vec3f, -Vec4f
            return c
        end
        return Color.from(c, 1.0)
    end
    ---@cast c -Vec3f, -Vec4f
    return c
end

--- Flatten `messageLog` into display lines: each message's names picked
--- out (RichText) and wrapped to the panel, its time on its first line.
---@param log MessageLogEntry[]
---@param font Font
---@param textW number
---@return MessageLogDisplayLine[]
local function buildLines(log, font, textW)
    ---@type MessageLogDisplayLine[]
    local out = {}
    for _, entry in ipairs(log) do
        local stamp = formatTime(entry.at)
        local col = resolveEntryColor(entry.color)
        for i, line in ipairs(RichText.layout(entry, entry.text, font, textW)) do
            out[#out + 1] = {
                stamp = i == 1 and stamp or "",
                line = line,
                color = col,
                count = i == 1 and (entry.count or 1) or 1,
            }
        end
    end
    return out
end

---@param s number
---@return number
local function flightBottomOffset(s)
    return HudLanes.bottomLeftNextBottom(BOTTOM, BOTTOM_GAP, s)
end

--- The first line to show when only the newest messages are, and the first
--- of the newest one's.
---@param lines MessageLogDisplayLine[]
---@param firstIdx integer the highest that fits
---@return integer first, integer newest
local function glance(lines, firstIdx)
    local newest = #lines
    local first, seen = #lines + 1, 0
    for i = #lines, firstIdx, -1 do
        first = i
        -- (a message's time is on its first line)
        if lines[i] and lines[i].stamp ~= "" then
            seen = seen + 1
            if seen == 1 then newest = i end
            if seen == GLANCE_MESSAGES then break end
        end
    end
    return first, newest
end

--- The screen y (pixels) of the log's top edge, or of the menu bar's when the
--- log is hidden: the ship panel sits above it.
function MessageLogPanel.top()
    local s = hudScale()
    local bottom = flightBottomOffset(s)
    if not MessageLogPanel.shown then return HudLanes.fromBottomWindowY(bottom - 6, s) end
    local visible = MessageLogPanel.expanded and EXPANDED_LINES or COMPACT_LINES
    local lineH = E.fitWidth(LINE_H, s)
    local headerH = E.fitWidth(HEADER_H, s)
    -- bottom padding, header, gap and the lines
    return HudLanes.fromBottomWindowY(bottom + headerH + 4 + visible * lineH, s)
end

function MessageLogPanel.toggle()
    MessageLogPanel.shown = not MessageLogPanel.shown
end

function MessageLogPanel.render()
    if not MessageLogPanel.shown then return end
    local game = Meridian
    if not (game and game.playerShip and game.isTravelGame and game:isTravelGame()) then
        return
    end
    if game.isHudVisible then
        if not game:isHudVisible() then return end
    elseif game.hudHidden then
        return
    end

    local s = hudScale()
    local stampW = E.fitWidth(STAMP_W, s)
    local lineH = E.fitWidth(LINE_H, s)
    local headerH = E.fitWidth(HEADER_H, s)
    local textW = math.max(120, WIDTH - 10 - stampW - 8)
    local font = E.font(FONT_SIZE, nil, s)
    RichText.refresh()
    local log = game.messageLog or EMPTY_LOG
    local logVersion = game.messageLogVersion or 0
    local richVersion = RichText.version
    if not cachedLines
        or cachedLog ~= log
        or cachedLogVersion ~= logVersion
        or cachedRichVersion ~= richVersion
        or cachedFont ~= font
        or cachedTextW ~= textW then
        cachedLines = buildLines(log, font, textW)
        cachedLog = log
        cachedLogVersion = logVersion
        cachedRichVersion = RichText.version
        cachedFont = font
        cachedTextW = textW
    end
    local lines = cachedLines
    local total = #lines
    local visible = MessageLogPanel.expanded and EXPANDED_LINES or COMPACT_LINES
    local maxScroll = math.max(0, total - visible)

    -- If user is scrolled back and new messages arrive, keep their view anchored
    if scrollBack > 0 and total > lastCount then
        scrollBack = math.min(maxScroll, scrollBack + (total - lastCount))
    end
    lastCount = total
    scrollBack = math.max(0, math.min(maxScroll, scrollBack))

    local clickedExpand, clickedBottom, clickedHide = false, false, false

    local bottomPad = game.docked and DOCKED_BOTTOM or flightBottomOffset(s)

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setPaddingEx(32, 0, 0, bottomPad)

    Gui:beginVerticalContainer()
    -- Docked, a box round it: wider by its padding, so the lines and the
    -- controls (fixed at WIDTH) are not cut off at its right edge
    Gui:setFixedWidth(game.docked and WIDTH + 24 or WIDTH)
    Gui:setSpacing(4)
    if game.docked then
        Gui:setPadding(12, 10)
        Gui:setBackgroundColor(E.alpha(C.panel, 0.94))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(E.alpha(C.teal, 0.35))
    end
    local over = Gui:isMouseOver(FocusType.Scroll)

    -- Mouse wheel scrolling while cursor is over the log
    if over and maxScroll > 0 then
        local wheel = Input:mouse():value(MouseControl.ScrollY)
        if math.abs(wheel) > 0.01 then
            local step = math.max(1, math.floor(math.abs(wheel) * 2 + 0.5))
            scrollBack = math.max(0, math.min(maxScroll, scrollBack + (wheel > 0 and step or -step)))
        end
    end

    -- Header: the label and count, and while the cursor is on the log its
    -- controls (jump to latest, expand/shrink, hide)
    Gui:beginStackContainer()
    Gui:setFixedSize(WIDTH, headerH)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(8)
    local full = game.docked or over or scrollBack > 0 or MessageLogPanel.expanded
    ---@param text string
    ---@param textFont Font
    ---@param color Color
    local function write(text, textFont, color)
        if game.docked then Gui:text(text, textFont, color) else E.over(text, textFont, color) end
    end
    if full then
        write("LOG", E.font(E.type.label, "medium"), over and C.sub or C.muted)
        write(tostring(#log), E.mono(E.type.mono), C.muted)
    end
    if scrollBack > 0 then E.label("scrolled", C.dim) end
    Gui:endContainer()

    if over or scrollBack > 0 then
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(12)
        local mousePressed = Input:mouse():isPressed(MouseControl.Left)
        ---@param label string
        ---@return boolean
        local function control(label)
            Gui:beginStackContainer()
            Gui:setPadding(2, 1)
            local h = Gui:isMouseOver(FocusType.Mouse)
            E.label(label, h and C.teal or C.dim)
            Gui:endContainer()
            return h and mousePressed
        end
        if scrollBack > 0 and control("Latest") then clickedBottom = true end
        if control(MessageLogPanel.expanded and "Less" or "More") then clickedExpand = true end
        if control("Hide") then clickedHide = true end
        Gui:endContainer()
    end
    Gui:endContainer()

    -- The lines, newest at the bottom, and a slim scrollbar
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(WIDTH, visible * lineH)
    Gui:setSpacing(6)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH - 10)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    if total == 0 then
        if full then write("No messages yet.", E.font(E.type.caption), C.dim) end
    else
        local lastIdx = total - scrollBack
        local firstIdx = math.max(1, lastIdx - visible + 1)
        local newest = 1
        if not full then firstIdx, newest = glance(lines, firstIdx) end
        for i = firstIdx, lastIdx do
            local row = lines[i]
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(lineH)
            Gui:setSpacing(8)
            if i < newest and not full then Gui:setAlpha(OLDER_ALPHA) end
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:beginStackContainer()
            Gui:setFixedWidth(stampW)
            if row.stamp ~= "" then
                write(row.stamp, E.mono(E.type.mono), C.dim)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            end
            Gui:endContainer()
            RichText.renderLine(row.line, font, row.color, not game.docked)
            -- the same line again: how many times
            if row.count > 1 then write("×" .. row.count, E.mono(E.type.mono), C.teal) end
            Gui:endContainer()
        end
    end
    Gui:endContainer()

    if maxScroll > 0 and full then
        local trackH = visible * lineH
        local thumbH = math.max(14, math.floor(trackH * (visible / total)))
        local frac = 1.0 - (scrollBack / maxScroll) -- 0 = top (oldest), 1 = bottom (newest)
        local thumbY = math.floor((trackH - thumbH) * frac)
        Gui:beginStackContainer()
        Gui:setFixedSize(2, trackH)
        Gui:setBackgroundColor(C.hair)
        Gui:beginStackContainer()
        Gui:setFixedSize(2, thumbH)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setMarginEx(0, thumbY, 0, 0)
        Gui:setBackgroundColor(C.tealSoft)
        Gui:endContainer()
        Gui:endContainer()
    end

    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()

    if over then UIMouse.claim() end
    if clickedBottom then scrollBack = 0 end
    if clickedExpand then MessageLogPanel.expanded = not MessageLogPanel.expanded end
    if clickedHide then MessageLogPanel.shown = false end
end

return MessageLogPanel

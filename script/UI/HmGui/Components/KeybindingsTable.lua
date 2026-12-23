local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

local KeybindingsTable = {}

local DEFAULT_ACTION_W = 460
local DEFAULT_KEYS_W = 300
local DEFAULT_GAMEPAD_W = 200
local DEFAULT_COL_GAP = 20

---@class (exact) KeybindingsTableOpts
---@field id string unique scrollPane id
---@field groups ControlsHelpGroup[] cached control groups to render
---@field height number fixed scroll pane height in design pixels
---@field actionWidth number|nil width of ACTION column (default 460)
---@field keysWidth number|nil width of KEYBOARD & MOUSE column (default 300)
---@field gamepadWidth number|nil width of GAMEPAD column (default 200)
---@field colGap number|nil horizontal gap between columns (default 20)
---@field scrollbarPad number|nil right padding for scrollbar (default EdgeStyle.SCROLLBAR_GUTTER)
---@field actionFontSize number|nil font size for action text (default 14)
---@field keyFontSize number|nil mono font size for key and gamepad chords (default 13)
---@field groupFontSize number|nil font size for group headings (default 16)
---@field headerFontSize number|nil font size for column headers (default 12)
---@field scale number|nil UI scale passed to EdgeStyle.font / EdgeStyle.mono
---@field resetKey string|nil when changed since last frame, resets scroll position to top

--- A fixed-width column header cell.
---@param title string
---@param width number
---@param font Font
local function headerCell(title, width, font)
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(string.upper(title), font, C.dim)
    Gui:endContainer()
end

--- A fixed-width wrapped text cell using EdgeStyle.para so multi-line rows
--- report their true height inside the scroll pane.
---@param value string
---@param width number
---@param font Font
---@param color Color
local function paraCell(value, width, font, color)
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    if value ~= "" then
        E.para(value, font, color, width)
    end
    Gui:endContainer()
end

--- Render fixed ACTION / KEYBOARD & MOUSE / GAMEPAD column headers and a
--- scrollable, wrapped keybindings table using EdgeStyle.scrollPane.
---@param opts KeybindingsTableOpts
function KeybindingsTable.render(opts)
    local actionW = opts.actionWidth or DEFAULT_ACTION_W
    local keysW = opts.keysWidth or DEFAULT_KEYS_W
    local gamepadW = opts.gamepadWidth or DEFAULT_GAMEPAD_W
    local colGap = opts.colGap or DEFAULT_COL_GAP
    local scrollbarPad = opts.scrollbarPad or E.SCROLLBAR_GUTTER
    local rowW = actionW + colGap + keysW + colGap + gamepadW
    local contentW = rowW + scrollbarPad

    local scale = opts.scale
    local headerFont = E.font(opts.headerFontSize or E.type.label, "medium", scale)
    local actionFont = E.font(opts.actionFontSize or 14, "regular", scale)
    local keyFont = E.mono(opts.keyFontSize or 13, false, scale)
    local groupFont = E.font(opts.groupFontSize or 16, "medium", scale)

    -- Fixed column headers above the scroll pane
    Gui:beginHorizontalContainer()
    Gui:setSpacing(colGap)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    headerCell("ACTION", actionW, headerFont)
    headerCell("KEYBOARD & MOUSE", keysW, headerFont)
    headerCell("GAMEPAD", gamepadW, headerFont)
    Gui:endContainer()
    E.gap(1, 6)
    E.hairline(rowW, C.edge)
    E.gap(1, 6)

    -- Scrollable bindings list
    E.scrollPane(opts.id, opts.height, function()
        for _, group in ipairs(opts.groups) do
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(rowW)
            Gui:setSpacing(6)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)

            Gui:text(group.title, groupFont, C.teal)
            E.hairline(rowW, C.tealSoft)
            E.gap(1, 2)

            for _, row in ipairs(group.rows) do
                Gui:beginHorizontalContainer()
                Gui:setSpacing(colGap)
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
                paraCell(row.action or "", actionW, actionFont, C.sub)
                paraCell(row.keys or "", keysW, keyFont, C.text)
                paraCell(row.gamepad or "", gamepadW, keyFont, C.text)
                Gui:endContainer()
            end

            Gui:endContainer()
        end
    end, {
        width = contentW,
        paddingY = 10,
        spacing = 18,
        scrollbarGutter = scrollbarPad,
        resetKey = opts.resetKey,
    })
end

return KeybindingsTable

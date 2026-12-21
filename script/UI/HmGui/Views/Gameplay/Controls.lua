---@class ControlsView: UIView
local Controls = UICore.View {
    name = "Controls"
}

local ControlsHelp = require("Input.ControlsHelp")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

-- NOTE: Escape (back to the pause menu) is handled by Meridian:onInput,
-- like the Paused view; this view only draws the list and the Back button.

-- Built from the bindings each time the view opens.
---@type ControlsHelpGroup[]
Controls.groups = {}

local openSeq = 0

function Controls:onViewOpen(_isPageOpen)
    self.groups = ControlsHelp.groups()
    -- The keys of the scenario being played, as a group of their own
    local scenario = Meridian.scenario
    if scenario and scenario.controls then
        ---@type ControlsHelpRow[]
        local rows = {}
        for _, row in ipairs(scenario.controls) do
            rows[#rows + 1] = { action = row.action, keys = row.keys, gamepad = "" }
        end
        table.insert(self.groups, { title = scenario.name, rows = rows })
    end
    openSeq = openSeq + 1
end

-- Design widths at 1080p (scaled with EdgeStyle.screenScale()).
local ACTION_W = 460
local KEYS_W = 300
local GAMEPAD_W = 200
local COL_GAP = 20
local SCROLLBAR_PAD = 20
local ROW_W = ACTION_W + COL_GAP + KEYS_W + COL_GAP + GAMEPAD_W
local CONTENT_W = ROW_W + SCROLLBAR_PAD

--- A fixed-width column header cell.
---@param title string
---@param width number
local function headerCell(title, width)
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.label(title, C.dim)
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

local function render()
    local s = E.screenScale()
    local viewH = Window:height() / s
    local paneH = math.max(200, math.floor(viewH - 280))
    local actionFont = E.font(14)
    local keyFont = E.mono(13)
    local groupFont = E.font(16, "medium")
    local closeClicked = false

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(E.alpha(C.bgDeep, 0.55))
    E.frost()

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(CONTENT_W)
    Gui:setPadding(0, 40)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)

    -- Fixed header
    E.label("Keybindings", C.teal)
    E.gap(1, 4)
    Gui:text("CONTROLS", E.font(36, "light"), C.text)
    E.gap(1, 14)

    -- Fixed column headers above the scroll pane
    Gui:beginHorizontalContainer()
    Gui:setSpacing(COL_GAP)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    headerCell("ACTION", ACTION_W)
    headerCell("KEYBOARD & MOUSE", KEYS_W)
    headerCell("GAMEPAD", GAMEPAD_W)
    Gui:endContainer()
    E.gap(1, 6)
    E.hairline(ROW_W, C.edge)
    E.gap(1, 6)

    -- Scrollable bindings list
    E.scrollPane("controls", paneH, function()
        for _, group in ipairs(Controls.groups) do
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(ROW_W)
            Gui:setSpacing(6)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)

            Gui:text(group.title, groupFont, C.teal)
            E.hairline(ROW_W, C.tealSoft)
            E.gap(1, 2)

            for _, row in ipairs(group.rows) do
                Gui:beginHorizontalContainer()
                Gui:setSpacing(COL_GAP)
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
                paraCell(row.action, ACTION_W, actionFont, C.sub)
                paraCell(row.keys, KEYS_W, keyFont, C.text)
                paraCell(row.gamepad, GAMEPAD_W, keyFont, C.text)
                Gui:endContainer()
            end

            Gui:endContainer()
        end
    end, {
        width = CONTENT_W,
        paddingY = 10,
        spacing = 18,
        resetKey = tostring(openSeq),
    })

    -- Fixed footer
    E.gap(1, 10)
    E.hairline(ROW_W, C.edge)
    E.gap(1, 14)

    Gui:beginStackContainer()
    Gui:setFixedWidth(ROW_W)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if E.button("Back", 160, false) then closeClicked = true end
    Gui:endContainer()

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.keycap("Esc")
    Gui:text("return to pause menu", E.font(12), C.dim)
    Gui:endContainer()

    Gui:endContainer() -- footer bar
    Gui:endContainer() -- main column
    Gui:endContainer() -- scaled root
    Gui:endContainer() -- backdrop

    if closeClicked then
        Meridian:closeControls()
    end
end

Controls:addContent({ render = render })

return Controls

---@class (exact) ControlsView: UIView
---@field groups ControlsHelpGroup[]
local Controls = UICore.View {
    name = "Controls"
}

local ControlsHelp = require("Input.ControlsHelp")
local AppActions = require("Input.ActionBindings.AppActions")
local KeybindingsTable = require("UI.HmGui.Components.KeybindingsTable")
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

local function render()
    local s = E.screenScale()
    local viewH = Window:height() / s
    local paneH = math.max(200, math.floor(viewH - 280))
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

    -- Fixed column headers and scrollable bindings list
    KeybindingsTable.render({
        id = "controls",
        groups = Controls.groups,
        height = paneH,
        actionWidth = ACTION_W,
        keysWidth = KEYS_W,
        gamepadWidth = GAMEPAD_W,
        colGap = COL_GAP,
        scrollbarPad = SCROLLBAR_PAD,
        scale = s,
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
    E.keycap(ControlsHelp.keyOf(AppActions.Escape) or "Esc")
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

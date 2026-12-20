local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UILayoutSettingRowFactory
---@overload fun(args: UILayoutSettingRowConstructor): UILayoutSettingRow
local SettingRow = setmetatable({}, ComponentFactory.meta)
SettingRow.__index = SettingRow

---@class UILayoutSettingRow: UILayoutGrid

---@class UILayoutSettingRowConstructor
---@field label string the setting's name, shown on the left
---@field control UIComponent the control for the setting (slider, switch, dropdown, ...)
---@field labelSize? number|(fun(): number) font size of the label (default 24)
---@field labelWidth? number|(fun(): number) share of the row width the label takes (default 0.35)

---A row for one setting: a `UILayout.Grid` with its label on the left and its control
---centred in the rest of the row. Label and control share the row, so they line up
---whatever the font or control size. The row is as tall as its taller part; the label has
---no margin, so the control's margin sets the spacing between rows. Put rows in a
---`UILayout.SettingList`, which lines up their labels.
---@param args UILayoutSettingRowConstructor
---@return UILayoutSettingRow
function SettingRow.new(_, args)
    assert(args, "SettingRow needs its arguments")

    local labelFont = "Unageo-Medium" -- the Text component's default font
    local labelSize = args.labelSize or 24
    local labelWidth = args.labelWidth or 0.35

    ---@return number
    local function measureLabel()
        local sz = type(labelSize) == "function" and labelSize() or labelSize
        return Cache.Font(labelFont, sz --[[@as number]]):getSize2(args.label).x
    end

    -- set by `UILayout.SettingList` once the row is in one
    ---@type { width: number|nil }
    local block = { width = nil }

    -- left-aligned in a block as wide as the list's widest label, so the labels of a
    -- list line up with each other
    local label = UIComponent.Text {
        text = args.label,
        font = labelFont,
        size = labelSize,
        width = function() return block.width or measureLabel() end,
        align = { AlignHorizontal.Left, AlignVertical.Center }
    }

    ---@class UILayoutSettingRow
    local newRow = UILayout.Grid {
        align = { AlignHorizontal.Stretch, AlignVertical.Center },
        layoutType = GuiLayoutType.Horizontal,
        cells = { UILayout.Grid.Fraction(labelWidth), UILayout.Grid.Fraction(1 - labelWidth) },
        cellAlign = { AlignHorizontal.Center, AlignVertical.Center },
        contents = { label, args.control }
    }

    ---@return number
    function newRow:measureLabel()
        return measureLabel()
    end

    --- Lines its label up in a block `width` wide (the list's widest label).
    ---@param width number
    function newRow:setLabelBlockWidth(width)
        block.width = width
    end

    return newRow
end

-- Add to global UILayout table
UILayout.SettingRow = SettingRow

return SettingRow

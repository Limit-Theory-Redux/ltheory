local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UILayoutSettingListFactory
---@overload fun(args: UILayoutSettingListConstructor): UILayoutSettingList
local SettingList = setmetatable({}, ComponentFactory.meta)
SettingList.__index = SettingList

---@class UILayoutSettingList: UILayoutGrid

---@class UILayoutSettingListConstructor
---@field rows? UILayoutSettingRow[] the settings, top to bottom

---A vertical `UILayout.Grid` of `UILayout.SettingRow`s, as wide as its parent and centred
---vertically in it. Every row gets the same height (the list's height shared evenly), and
---the labels form one left-aligned block, centred in the label column.
---@param args UILayoutSettingListConstructor
---@return UILayoutSettingList
function SettingList.new(_, args)
    assert(args, "SettingList needs its arguments")

    local rows = args.rows or {}

    ---@class UILayoutSettingList
    local newList = UILayout.Grid {
        align = { AlignHorizontal.Stretch, AlignVertical.Center },
        layoutType = GuiLayoutType.Vertical,
        contents = rows
    }

    local renderGrid = newList.render
    ---@type number|nil
    local labelBlockWidth

    newList.render = function(self)
        if not labelBlockWidth then
            labelBlockWidth = 0
            for _, row in ipairs(rows) do
                labelBlockWidth = math.max(labelBlockWidth, row:measureLabel())
            end
            for _, row in ipairs(rows) do
                row:setLabelBlockWidth(labelBlockWidth)
            end
        end

        renderGrid(self)
    end

    ---@cast newList UILayoutSettingList
    return newList
end

-- Add to global UILayout table
UILayout.SettingList = SettingList

return SettingList

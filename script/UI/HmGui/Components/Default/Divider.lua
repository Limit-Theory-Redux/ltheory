local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class UIComponentDividerFactory
---@overload fun(args: UIComponentDividerConstructor): UIComponentDivider
local Divider = setmetatable({}, ComponentFactory.meta)
Divider.__index = Divider

---@class UIComponentDivider: UIComponent
---@field render fun(self: UIComponentDivider) renders the divider

---@class UIComponentDividerConstructor
---@field visible? boolean|(fun(): boolean)
---@field layoutType? GuiLayoutType|(fun(): GuiLayoutType) Horizontal (a horizontal line, the default) or Vertical (a vertical line)
---@field thickness? number|(fun(): number) thickness of the line in pixels (default 1)
---@field length? number|(fun(): number) length of the line in pixels (default: the parent's full width, or height for a vertical line)
---@field color? Color|(fun(): Color) colour of the line (default white at 25% opacity)
---@field margin? table<number, number>|(fun(): table<number, number>) space around the line, `{ x, y }` or `{ left, top, right, bottom }`; a full-length line's margin is taken from its length
---@field align? UIAlign|(fun(): UIAlign)

---returns a divider object: a straight line to separate parts of a UI, such as the groups
---of a table.
---@param args UIComponentDividerConstructor
---@return UIComponentDivider
function Divider.new(_, args)
    assert(args, "Divider needs its arguments")

    ---@class UIComponentDivider
    local newDivider = {}
    newDivider.state = UICore.ComponentState {
        visible = args.visible,
        layoutType = args.layoutType or GuiLayoutType.Horizontal,
        thickness = args.thickness or 1,
        length = args.length,
        color = args.color or C.edgeBright,
        margin = args.margin or { 0, 0 },
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default }
    }

    newDivider.render = function(self)
        if not self.state.visible() then
            return
        end

        Gui:rect()
        Gui:setBackgroundColor(self.state.color() --[[@as Color]])
        Gui:setAlignment(self.state.align()[1], self.state.align()[2])

        local thickness = self.state.thickness()
        local length = self.state.length and self.state.length()

        if self.state.layoutType() == GuiLayoutType.Vertical then
            Gui:setFixedWidth(thickness)
            if length then Gui:setFixedHeight(length) else Gui:setPercentHeight(100) end
        else
            if length then Gui:setFixedWidth(length) else Gui:setPercentWidth(100) end
            Gui:setFixedHeight(thickness)
        end

        local margin = self.state.margin()

        if #margin == 4 then
            Gui:setMarginEx(margin[1], margin[2], margin[3], margin[4])
        else
            Gui:setMargin(margin[1], margin[2])
        end
    end

    return newDivider
end

-- Add to global UIComponent table
UIComponent.Divider = Divider

return Divider

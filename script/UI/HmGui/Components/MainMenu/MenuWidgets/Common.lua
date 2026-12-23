--- Widgets for the main menu screens, in the style of `UI/HmGui/Styles/MenuStyle.lua`:
--- one file per widget in this folder, each adding itself to `UIComponent` as
--- `UIComponent.Menu<Name>`. This file holds what they share.
---
--- Every widget is placed at a design position (x, y in design pixels, see
--- MenuStyle) inside its parent: `MenuScreen` at the top, then `MenuSidebar`,
--- `MenuPanel` (a panel or a modal) and their children. A widget's `render`
--- takes the parent's `MenuContext`; at the top of a view it computes its own.
---
--- Values are read every frame through `get`/`getIndex` functions and changed
--- through `set`/`setIndex`, so a widget can be made once and kept.
local Common = {}

---Read a value that may be given as a function.
---@overload fun(v: string|(fun(...): string), ...: unknown): string
---@overload fun(v: integer|(fun(...): integer|nil)|nil, ...: unknown): integer|nil
---@overload fun(v: string[]|(fun(...): string[]), ...: unknown): string[]
---@overload fun(v: Color|(fun(...): Color)|nil, ...: unknown): Color|nil
---@overload fun(v: MenuChild[]|(fun(...): MenuChild[])|nil, ...: unknown): MenuChild[]|nil
---@generic T, A
---@param v T|(fun(...: A): T)
---@param ... A
---@return T
function Common.value(v, ...)
    if type(v) == "function" then
        return v(...)
    end
    return v
end

---A tooltip for a widget, or nil. Render it right after the widget's container.
---@param text string|(fun(): string)|nil
---@return UIComponentToolTip|nil
function Common.makeToolTip(text)
    if not text then
        return nil
    end
    return UIComponent.ToolTip { text = function() return Common.value(text) --[[@as string]] end }
end

---@alias MenuChild MenuWidget|(fun(): MenuWidget|nil)

---Render children that are given as a list, or as a function returning one.
---@param children MenuChild[]|(fun(): MenuChild[])|nil
---@param ctx MenuContext
function Common.renderChildren(children, ctx)
    local list = (Common.value(children) or {}) --[[@as MenuChild[] ]]
    for _, entry in ipairs(list) do
        ---@type MenuWidget|nil
        local child
        if type(entry) == "function" then
            child = entry()
        else
            child = entry
        end
        if child then
            child:render(ctx)
        end
    end
end

---A main-menu widget, drawn inside its parent's `MenuContext`. Only a
---`MenuScreen` goes at the top of a view (it makes the context for the rest).
---@class (exact) MenuWidget
---@field render fun(self: MenuWidget, ctx: MenuContext)

---@param render fun(self: MenuWidget, ctx: MenuContext)
---@return MenuWidget
function Common.widget(render)
    return { render = render }
end

return Common

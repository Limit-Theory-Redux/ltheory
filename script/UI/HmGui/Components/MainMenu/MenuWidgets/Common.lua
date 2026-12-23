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
local CursorManager = require("Input.CursorManager")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

local Common = {}

---Evaluate an optional `enabled` predicate (nil means enabled).
---@param enabled (fun(): boolean)|nil
---@return boolean
function Common.isEnabled(enabled)
    return not enabled or enabled()
end

---Check whether the current container is hovered while enabled, and request
---the interaction cursor (`"interact"` by default).
---@param enabled boolean|nil
---@param cursor "interact"|"target"|"text"|nil
---@return boolean
function Common.hover(enabled, cursor)
    if enabled == false then
        return false
    end
    if Gui:isMouseOver(FocusType.Mouse) then
        CursorManager:want(cursor or "interact")
        return true
    end
    return false
end

---Shared border color for field-style controls (dropdowns, checkboxes,
---sliders, text fields): disabled < normal < hover < active (focused/open/dragging).
---@param enabled boolean
---@param active boolean|nil
---@param hover boolean|nil
---@return Color
function Common.fieldBorder(enabled, active, hover)
    local C = MenuStyle.color
    if not enabled then
        return C.fieldBorderDisabled
    elseif active then
        return C.fieldFocus
    elseif hover then
        return C.fieldBorderHover
    end
    return C.fieldBorder
end

---Read a value that may be given as a function.
---@generic T
---@param v T|(fun(): T)
---@return T
function Common.value(v)
    if type(v) == "function" then
        return v()
    end
    return v
end

---@param v string|(fun(): string)
---@return string
function Common.string(v)
    if type(v) == "function" then
        return v()
    end
    return v
end

---@param v string[]|(fun(): string[])|nil
---@return string[]|nil
function Common.strings(v)
    if type(v) == "function" then
        return v()
    end
    return v
end

---@param v Color|(fun(): Color)|nil
---@return Color|nil
function Common.color(v)
    if type(v) == "function" then
        return v()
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
    return UIComponent.ToolTip { text = function() return Common.string(text) end }
end

---@alias MenuChild MenuWidget|(fun(): MenuWidget|nil)

---@param v MenuChild[]|(fun(): MenuChild[])|nil
---@return MenuChild[]|nil
function Common.children(v)
    if type(v) == "function" then
        return v()
    end
    return v
end

---Render children that are given as a list, or as a function returning one.
---@param children MenuChild[]|(fun(): MenuChild[])|nil
---@param ctx MenuContext
function Common.renderChildren(children, ctx)
    local list = Common.children(children) or {}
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

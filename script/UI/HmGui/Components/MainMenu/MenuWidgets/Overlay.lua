local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local renderChildren, widget = Common.renderChildren, Common.widget

---A layer over the whole window that dims what is under it and takes the mouse
---from it, for a modal on top of a screen. Its contents are placed like the
---screen's. Nothing is drawn while `visible()` is false.
---@alias MenuOverlayArgs { visible: (fun(): boolean), contents: MenuChild[]|(fun(): MenuChild[]) }

---@param args MenuOverlayArgs
---@return MenuWidget
local function Overlay(args)
    return widget(function(_self, ctx)
        if not args.visible() then
            return
        end
        Gui:beginLayer()
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setPercentSize(100, 100) -- the window: percentages aren't scaled
        Gui:setBackgroundColor(C.overlay)
        Gui:isMouseOver(FocusType.Mouse) -- the widgets under the overlay don't get the mouse
        renderChildren(args.contents, ctx)
        Gui:endContainer()
        Gui:endLayer()
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuOverlay = Overlay

return Overlay

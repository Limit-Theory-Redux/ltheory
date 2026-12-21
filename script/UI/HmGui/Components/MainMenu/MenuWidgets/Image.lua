local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local widget = Common.widget

---An image at a design position and width (height from the image's aspect).
---@alias MenuImageArgs { x: number, y: number, w: number, image: Tex2D }

---@param args MenuImageArgs
---@return MenuWidget
local function Image(args)
    local size = args.image:getSize()
    local h = args.w * size.y / size.x
    return widget(function(_self, ctx)
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, h)
        Gui:image(args.image)
        Gui:setFixedSize(args.w, h)
        Gui:endContainer()
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuImage = Image

return Image

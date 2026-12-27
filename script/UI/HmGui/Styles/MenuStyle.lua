--- The look of the menu's widgets: the questions and dialogs over its pages, the HUD's settings and its
--- editor, and the pause menu's Debug screen. (The pages themselves are `Components/MainMenu/Pages`.) The
--- colours are the docked screens' (`Docked/Style`).
---
--- Sizes are design pixels on a 2000 x 1125 screen, scaled to the window by HmGui
--- (`MenuScreen` sets `Gui:setScale`, see `MenuStyle.context`). The widgets that use
--- this live in
--- `UI/HmGui/Components/MainMenu/MenuWidgets/` (one file per widget).
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")

local MenuStyle = {}

MenuStyle.DESIGN_WIDTH = 2000
MenuStyle.DESIGN_HEIGHT = 1125

-- Sidebar: left edge and width in design pixels; it is always as tall as the window.
MenuStyle.SIDEBAR_X = 45
MenuStyle.SIDEBAR_WIDTH = 333
MenuStyle.font = {
    light = "Unageo-Light",
    regular = "Unageo-Regular",
    medium = "Unageo-Medium",
}

local P = Style.Color
MenuStyle.color = {
    sidebar      = P.Panel,
    rule         = P.Line,
    text         = P.Ink,
    textHover    = Color(1.00, 1.00, 1.00, 1.00),
    label        = P.Ink2,
    dim          = P.Ink3,
    disabled     = Style.rgb("56657a"),
    heading      = P.Holo,
    subheading   = P.Holo,
    panel        = P.Panel,
    panelBorder  = P.Line,
    band         = P.PanelHi,
    bandRule     = P.Line,
    button       = P.PanelHi,
    buttonHover  = Style.rgb("263647"),
    buttonBorder = Style.rgb("5a6c82"),
    go           = Style.rgb("1f5236"),
    goHover      = P.Go,
    goBorder     = P.GoHi,
    danger       = Style.rgb("55242a"),
    dangerHover  = Style.rgb("742d34"),
    dangerBorder = P.Down,
    field        = P.Void,
    fieldHover   = P.PanelHi,
    fieldBorder  = Style.rgb("33424f"),
    arrowBox     = P.Rail,
    arrow        = P.Ink2,
    listHover    = P.Raise,
    listSelected = Style.rgb("16304a"),
    selection    = Style.rgb("4aa3ff", 0.55), -- behind selected text in a field
    fieldText    = Color(1.00, 1.00, 1.00, 1.00), -- typed text: brighter than labels, easier to read
    track        = P.Raise,
    fill         = Style.rgb("2463a6"),
    fillHover    = Style.rgb("2f7bcb"),
    thumb        = P.Ink,
    box          = P.Void,
    boxHover     = P.PanelHi,
    check        = P.Holo,
    overlay      = Color(4 / 255, 7 / 255, 11 / 255, 0.62),
    cell         = P.PanelHi,
    cellRule     = P.Line,
}

---@class MenuContext
---@field s number the UI scale: window pixels per design pixel (for what HmGui reports in window pixels, like the mouse)
---@field ox number x of the current parent's design origin, in design pixels
---@field oy number y of the current parent's design origin, in design pixels

---The context of a full screen: the design area is scaled to fit the window and
---centred in it (on a 16:9 window it fills it). `MenuScreen` scales everything in
---it by `s` (`Gui:setScale`), so the widgets place and size in design pixels.
---@return MenuContext
function MenuStyle.context()
    local width, height = Window:width(), Window:height()
    local s = math.min(width / MenuStyle.DESIGN_WIDTH, height / MenuStyle.DESIGN_HEIGHT)
    return {
        s = s,
        ox = (width / s - MenuStyle.DESIGN_WIDTH) / 2,
        oy = (height / s - MenuStyle.DESIGN_HEIGHT) / 2,
    }
end

---The context for the children of a widget placed in `ctx`: they are placed
---relative to its top left corner.
---@param ctx MenuContext
---@return MenuContext
function MenuStyle.inside(ctx)
    return { s = ctx.s, ox = 0, oy = 0 }
end

---A font at a design size (HmGui draws it at the UI scale).
---@param kind "light"|"regular"|"medium"
---@param size number design pixels
function MenuStyle.fontOf(kind, size)
    return Cache.Font(MenuStyle.font[kind] or MenuStyle.font.light, math.floor(size + 0.5))
end

---Begin a stack container at a design position in its parent (`Gui:setPosition`:
---out of the parent's layout), with a design size if given. Close it with
---`Gui:endContainer()`.
---@param ctx MenuContext
---@param x number
---@param y number
---@param w number|nil
---@param h number|nil
function MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:beginStackContainer()
    Gui:setPosition(ctx.ox + x, ctx.oy + y)
    if w and h then
        Gui:setFixedSize(w, h)
    end
end

---The thickness of a rect drawn as a line, in design pixels, so that it lands on
---whole window pixels and stays at least one wide at the UI scale `s`. (Border
---widths do this by themselves.)
---@param width number design pixels
---@param s number scale
---@return number
function MenuStyle.line(width, s)
    return math.max(1, math.floor(width * s + 0.5)) / s
end

---Whether the left mouse button went down this frame: test it right after
---`Gui:isMouseOver` on the widget that should react.
---@return boolean
function MenuStyle.clicked()
    return Input:mouse():isPressed(MouseControl.Left)
end

---The sound of a click, or of what it does (`ScreenEvents`); the click's file where the computed sounds don't play.
---@param moment ScreenMoment|nil "click" when nil
function MenuStyle.playClick(moment)
    if not ScreenEvents:report(moment or "click") and Config.audio.sounds.click then
        Config.audio.sounds.click:play(1.0)
    end
end

---A text in sentence case ("MAINTAINERS" -> "Maintainers").
---@param text string
---@return string
function MenuStyle.sentenceCase(text)
    return (string.lower(text):gsub("^%l", string.upper))
end

local logo

---The game's logo, loaded once with a mip chain: menus draw it far smaller than its texture and the
---title draws it larger, so it is drawn smoothly (`Gui:setImageSmooth`) rather than texel by texel.
---@return Tex2D
function MenuStyle.logo()
    if not logo then
        local src = Tex2D.Load("./res/images/LTR-logo-name.png")
        local size = src:getSize()
        logo = Tex2D.Create(size.x, size.y, TexFormat.RGBA8, { mips = true })
        logo:setDataBytes(src:getDataBytes(PixelFormat.RGBA, DataFormat.U8), PixelFormat.RGBA, DataFormat.U8)
        logo:genMipmap()
    end
    return logo
end

return MenuStyle

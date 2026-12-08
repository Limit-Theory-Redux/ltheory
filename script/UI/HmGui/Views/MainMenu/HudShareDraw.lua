-- Drawing shared by the HUD's Export and Import dialogs (HudExportDialog and
-- HudImportDialog): text, clickable boxes, a row of choices, and a mode's
-- layout in miniature: its elements' frames on a small 16:9 screen, filled
-- for those that always show, outlined for those that pop up, and left out
-- for hidden ones. Positions are design pixels in the dialog's panel.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local C = MenuStyle.color

local HudShareDraw = {}

HudShareDraw.BAD = Color(0.96, 0.45, 0.40, 1.00)  -- a problem
HudShareDraw.NOTE = Color(0.88, 0.71, 0.35, 1.00) -- what an import left out
local SCREEN = Color(0.02, 0.03, 0.06, 1.00)
local SCREEN_BORDER = Color(0.20, 0.24, 0.30, 1.00)
local SHAPE = Color(0.30, 0.55, 1.00, 0.85)
local REF_W, REF_H = 1920, 1080

---A line of text in a box at x, y (`w` wide when given, `h` high), aligned in it.
function HudShareDraw.label(ctx, x, y, text, size, color, h, font, w, align)
    MenuStyle.beginAt(ctx, x, y)
    if w then Gui:setFixedWidth(w) end
    Gui:setFixedHeight(h or 40)
    Gui:text(text, MenuStyle.fontOf(font or "light", size), color or C.label)
    Gui:setAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---Wrapped text from x, y, `w` wide.
function HudShareDraw.paragraph(ctx, x, y, w, text, size, color)
    MenuStyle.beginAt(ctx, x, y, w, 90)
    Gui:text(text, MenuStyle.fontOf("regular", size or 19), color or C.dim)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMaxWidth(w)
    Gui:setTextWrap(true)
    Gui:setTextAlign(AlignHorizontal.Left)
    Gui:endContainer()
end

---A boxed area at x, y, w, h that can be clicked: its background (`hoverColor`
---under the mouse), a border when given, and `draw(hover)` for its inside.
---Returns whether it was clicked this frame (never while not `enabled`).
function HudShareDraw.box(ctx, x, y, w, h, color, hoverColor, border, enabled, draw)
    MenuStyle.beginAt(ctx, x, y, w, h)
    local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and hoverColor or color)
    if border then
        Gui:setBorderWidth(1)
        Gui:setBorderColor(border)
    end
    if draw then draw(hover) end
    Gui:endContainer()
    if hover and MenuStyle.clicked() then
        MenuStyle.playClick()
        return true
    end
    return false
end

---A row of `choices` side by side in one field, the `chosen`th filled blue
---(dimmed while not `enabled`). Returns the index of the one clicked this
---frame, or nil.
function HudShareDraw.segmented(ctx, x, y, w, h, choices, chosen, enabled)
    MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:setBackgroundColor(C.field)
    Gui:setBorderWidth(2)
    Gui:setBorderColor(C.fieldBorder)
    Gui:endContainer()
    local cell, picked = w / #choices, nil
    for i, choice in ipairs(choices) do
        local on = i == chosen
        local color = on and (enabled and C.fill or C.button) or C.field
        local clicked = HudShareDraw.box(ctx, x + (i - 1) * cell + 2, y + 2, cell - 4, h - 4, color,
            on and C.fillHover or C.fieldHover, nil, enabled, function()
                Gui:text(choice, MenuStyle.fontOf("regular", 17), enabled and C.text or C.disabled)
                Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            end)
        if clicked then picked = i end
    end
    return picked
end

---Up and down buttons for a list showing rows `offset + 1` on, `shown` of
---`count`, at x, y and x, y + 34. Returns the new offset.
function HudShareDraw.scroll(ctx, x, y, offset, shown, count)
    local most = math.max(0, count - shown)
    if Common.glyphButton(ctx, x, y, 30, "up", offset > 0) then offset = offset - 1 end
    if Common.glyphButton(ctx, x, y + 34, 30, "down", offset < most) then offset = offset + 1 end
    return math.max(0, math.min(most, offset))
end

---Mode `items`' layout in miniature at x, y, `w` wide (and 9/16 of that high):
---each element with a place that shows, as its frame on a 1920 x 1080 screen
---at UI Scale 100 %, whatever the viewer's.
function HudShareDraw.layout(ctx, x, y, w, items)
    local h = w * REF_H / REF_W
    MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:setBackgroundColor(SCREEN)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(SCREEN_BORDER)
    local inner, k = MenuStyle.inside(ctx), w / REF_W
    for _, item in ipairs(items or {}) do
        local manifest = item.show ~= "hidden" and HudElement.get(item.element)
        local place = manifest and HudProfile.placeOf(item)
        local l, t, r, b
        if place then l, t, r, b = HudElement.boxOf(manifest, place, 1, REF_W, REF_H, 1) end
        if l then
            MenuStyle.beginAt(inner, l * k, t * k, math.max(2, (r - l) * k), math.max(2, (b - t) * k))
            if item.show == "always" then
                Gui:setBackgroundColor(SHAPE)
            else
                Gui:setBorderWidth(1)
                Gui:setBorderColor(SHAPE)
            end
            Gui:endContainer()
        end
    end
    Gui:endContainer()
end

---The legend for `layout`: a filled frame always shows, an outlined one pops up.
function HudShareDraw.legend(ctx, x, y)
    MenuStyle.beginAt(ctx, x, y + 11, 18, 11)
    Gui:setBackgroundColor(SHAPE)
    Gui:endContainer()
    HudShareDraw.label(ctx, x + 26, y, "always", 17, C.dim, 34, "regular")
    MenuStyle.beginAt(ctx, x + 100, y + 11, 18, 11)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(SHAPE)
    Gui:endContainer()
    HudShareDraw.label(ctx, x + 126, y, "popup; hidden elements aren't drawn", 17, C.dim, 34, "regular")
end

---"1 mode" or "3 modes": `n` and the word, plural when it isn't 1.
function HudShareDraw.count(n, word)
    return n .. " " .. word .. (n == 1 and "" or "s")
end

return HudShareDraw

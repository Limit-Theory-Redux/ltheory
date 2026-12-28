-- A dark (or any colour) that fades smoothly over part of the screen, behind text: one white picture whose
-- alpha follows the fade, stretched over the place and tinted. Drawn as strips or layers of rectangles, a
-- fade shows their edges as bands on a bright sky.

local DrawEx = require("UI.DrawEx")

local Shade = {}

local TEXELS = 256

---The picture of a fade. Make it once and keep it.
---@param strength fun(t: number): number how strong it is, 0 to 1, `t` (0 to 1) of the way across
---@param down boolean|nil from the top to the bottom, else from the left to the right
---@return Tex2D
function Shade.make(strength, down)
    local data = ffi.new("uint8_t[?]", TEXELS * 4)
    for i = 0, TEXELS - 1 do
        local s = math.max(0, math.min(1, strength((i + 0.5) / TEXELS)))
        data[i * 4], data[i * 4 + 1], data[i * 4 + 2] = 255, 255, 255
        data[i * 4 + 3] = math.floor(s * 255 + 0.5)
    end
    local tex = Tex2D.Create(down and 1 or TEXELS, down and TEXELS or 1, TexFormat.RGBA8)
    tex:setDataBytes(Bytes.FromData(data, TEXELS * 4), PixelFormat.RGBA, DataFormat.U8)
    return tex
end

---Draws a fade over a rectangle, in window pixels.
---@param tex Tex2D
---@param x number
---@param y number
---@param w number
---@param h number
---@param color Color its colour, and its alpha where the fade is at its strongest
function Shade.draw(tex, x, y, w, h, color)
    Imm.Image(tex, Samplers.LinearClamp, x, y, w, h, 0, 0, 1, 1, DrawEx.tint(color))
end

---The fade as a widget as high as its container, `w` wide.
---@param tex Tex2D
---@param w number
---@param color Color
function Shade.widget(tex, w, color)
    Gui:image(tex)
    Gui:setImageColor(color)
    Gui:setImageSmooth(true)
    Gui:setFixedSize(w, 0)
    Gui:setVerticalAlignment(AlignVertical.Stretch)
end

return Shade

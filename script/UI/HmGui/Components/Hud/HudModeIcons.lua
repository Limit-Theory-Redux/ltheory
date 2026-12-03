-- The HUD modes' icons: white line icons with the shape in the alpha channel,
-- tinted as they're drawn. They're made from tools/ui-icons/mode-icons.svg by
-- tools/ui-icons/make_mode_icons.py: `mode-icon/<name>` is the icon on its
-- 48 x 48 grid, the grid filling ICON_FILL of the texture; `<name>-glow` is it
-- blurred, the grid filling GLOW_FILL. Besides the modes' icons there is
-- `AUTO`, the quick switcher's slot that hands the mode back to the rules.

local HudModeIcons = {}

--- The icons a mode can have, in the drawing's order.
HudModeIcons.NAMES = { "roaming", "travel", "scanning", "combat", "docking", "damaged", "clean", "full", "off",
    "star", "mining", "trade", "eye", "flag" }
--- The icon for a mode without a known one.
HudModeIcons.DEFAULT = "star"
--- The quick switcher's Auto slot's icon (not one a mode can have).
HudModeIcons.AUTO = "auto"

local ICON_FILL, GLOW_FILL = 120 / 128, 48 / 64

local known = {}
for _, name in ipairs(HudModeIcons.NAMES) do known[name] = true end

--- Whether `name` is one of the icons a mode can have.
---@param name any
---@return boolean
function HudModeIcons.has(name) return known[name] == true end

local textures = {}

--- An icon's texture (`glow`: its glow), loaded once. `Tex2D.Load` gives a
--- single level, so it's copied into a texture with a mip chain: drawn far
--- smaller than its texture, the icon stays smooth instead of shimmering.
---@param name string
---@param glow boolean|nil
local function texture(name, glow)
    if not known[name] and name ~= HudModeIcons.AUTO then name = HudModeIcons.DEFAULT end
    local key = glow and name .. "-glow" or name
    local tex = textures[key]
    if not tex then
        local src = Tex2D.Load("mode-icon/" .. key)
        local size = src:getSize()
        tex = Tex2D.Create(size.x, size.y, TexFormat.RGBA8, { mips = true })
        tex:setDataBytes(src:getDataBytes(PixelFormat.RGBA, DataFormat.U8), PixelFormat.RGBA, DataFormat.U8)
        tex:genMipmap()
        textures[key] = tex
    end
    return tex
end

local function image(tex, x, y, box, color)
    Gui:image(tex)
    Gui:setImageColor(color)
    Gui:setImageSmooth(true)
    Gui:setFixedSize(box, box)
    Gui:setPosition(x - box / 2, y - box / 2)
end

--- Draws icon `name` (a mode's or `AUTO`; the default one if it isn't known)
--- centred on x, y in its stack container, its grid `size` wide, tinted
--- `color`; `glow` (a colour) draws its glow under it. Units are the
--- container's.
---@param name string
---@param x number
---@param y number
---@param size number
---@param color Color
---@param glow Color|nil
function HudModeIcons.draw(name, x, y, size, color, glow)
    if glow and glow.a > 0 then image(texture(name, true), x, y, size / GLOW_FILL, glow) end
    image(texture(name), x, y, size / ICON_FILL, color)
end

return HudModeIcons

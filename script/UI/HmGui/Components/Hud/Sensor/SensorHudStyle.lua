-- The sensor HUD's colours, looks and map icons, and the helpers its parts share.
--
-- Colours: a contact is yellow while it's only heard (T1: unknown, possibly a
-- threat), and from T2 on, when it's classed, its standing: green owned, cyan
-- friendly, grey neutral (and wrecks), red hostile. White is yours: your scan
-- and pulse, the ring on your target, the arrow toward it. The HUD itself is
-- blue. Ships and wrecks show as their hull's class icon (`hullIcon`), the rest
-- as the game map icons (station, asteroid, planet, star; res/tex2d/map-icon).

local SensorModel = require("Modules.Sensors.SensorModel")

local DEG = math.pi / 180
local STALE_FULL = 120 -- seconds until a remembered contact's age arc closes
local GHOST_FADE = 120               -- seconds a lost ship's ghost takes to fade to its faintest
local FONT, FONT_MIN = "UbuntuBold", 9

local function rgb(r, g, b) return { r / 255, g / 255, b / 255 } end

--- Colours and looks; public as `UIComponent.SensorHud.style`.
local STYLE = {
    hud = rgb(26, 153, 255),
    cyan = rgb(51, 230, 255),
    pale = rgb(190, 225, 255),
    core = rgb(240, 250, 255),
    white = rgb(235, 245, 255),   -- yours: your scan and pulse, your target
    unknown = rgb(255, 216, 77),  -- heard, not yet classed: possibly a threat
    standing = {
        owned = rgb(90, 230, 140),
        friendly = rgb(51, 230, 255),
        neutral = rgb(170, 178, 190),
        hostile = rgb(255, 69, 69),
        wreck = rgb(170, 178, 190),
    },
    halo = Color(0, 0.02, 0.04, 0.6),
    -- neon: the rims, rings and the hologram's outline, with a soft glow;
    -- line: thin rings and outlines; cue: the edge glow, a lit line with a
    -- short halo into the screen. All three are alpha blended: a curve is
    -- many strokes whose round ends overlap, and added light would make
    -- bright beads there; edge glows toward contacts close together would
    -- add up to white.
    looks = {
        neon = { core = 0.9, coreWidth = 0.7, glow = 0.3, glowWidth = 3, shade = 1 },
        line = { core = 1, coreWidth = 0.6, glow = 0, shade = 1 },
        cue = { core = 0.7, coreWidth = 1, glow = 0.8, glowWidth = 20, shade = 1 },
    },
}

-- The map icons: white textures with the shape in the alpha channel, made
-- from the game map icons' SVG by tools/ui-icons. An icon's longer side fills
-- ICON_FILL of its texture; `<name>-glow` is it blurred, filling GLOW_FILL.
local ICON_FILL, GLOW_FILL = 120 / 128, 32 / 64
local iconTextures = {}

--- An icon's texture, loaded once. `Tex2D.Load` gives a single level, so the
--- icon is copied into a texture with a mip chain: drawn far smaller than
--- its texture, it stays smooth instead of shimmering.
local function iconTexture(name)
    local tex = iconTextures[name]
    if not tex then
        local src = Tex2D.Load("map-icon/" .. name)
        local size = src:getSize()
        tex = Tex2D.Create(size.x, size.y, TexFormat.RGBA8, { mips = true })
        tex:setDataBytes(src:getDataBytes(PixelFormat.RGBA, DataFormat.U8), PixelFormat.RGBA, DataFormat.U8)
        tex:genMipmap()
        iconTextures[name] = tex
    end
    return tex
end

local function clamp(x, lo, hi) return math.min(hi, math.max(lo, x)) end

local function wrapDegrees(a) return (a + 540) % 360 - 180 end

local function color(c, alpha) return Color(c[1], c[2], c[3], math.max(0, alpha or 1)) end

local function lerp(a, b, t) return a + (b - a) * t end

--- A contact's colour: unknown (yellow) until it's classed, then its standing.
local function contactColor(o, tier)
    if tier <= 1 then return STYLE.unknown end
    if o.kind == "wreck" then return STYLE.standing.wreck end
    return STYLE.standing[o.standing or "neutral"] or STYLE.standing.neutral
end

--- The map icon of a contact that has no hull icon: a station, an asteroid, a planet or a star.
local function iconName(o)
    if o.kind == "planet" then return "planet-rocky" end
    return o.kind
end

-- The hull class icons (BFett's rule, drawn in the class icons mock): a shape per size group, with
-- more sides the more dangerous, and square pips under it for the class within its group, none for
-- the group's smallest. The icon is the hull, not its role: a scan tells what a ship does.
local HullShape = { None = 0, Circle = 1, Triangle = 2, Diamond = 3 }
local HULLS = Enums.ShipHulls
local HULL_ICONS = {
    [HULLS.Solo] = { shape = HullShape.Circle, pips = 0 },
    [HULLS.Small] = { shape = HullShape.Circle, pips = 1 },
    [HULLS.Compact] = { shape = HullShape.Triangle, pips = 0 },
    [HULLS.Medium] = { shape = HullShape.Triangle, pips = 1 },
    [HULLS.Large] = { shape = HullShape.Diamond, pips = 0 },
    [HULLS.VeryLarge] = { shape = HullShape.Diamond, pips = 1 },
}
-- A ship or wreck whose signature has no hull: its size class's shape (SensorModel.shipClass), no pips.
local CLASS_ICONS = { HULL_ICONS[HULLS.Solo], HULL_ICONS[HULLS.Compact], HULL_ICONS[HULLS.Large] }

--- A ship's or wreck's hull icon ({ shape, pips }, the shape a `HullShape`); nil for anything else.
---@param o SensorObject
---@return { shape: integer, pips: integer }|nil
local function hullIcon(o)
    if o.kind ~= "ship" and o.kind ~= "wreck" then return nil end
    return HULL_ICONS[o.hull] or CLASS_ICONS[SensorModel.shipClass(o)] or CLASS_ICONS[1]
end

--- How strongly a lost contact's ghost still shows: a ship's fades as
--- it could have moved on; anything else stays where it was.
local function ghostAlpha(c)
    if c.object.kind ~= "ship" then return 0.6 end
    return math.max(0.25, 0.75 - 0.5 * c.lost / GHOST_FADE)
end

return {
    STYLE = STYLE, DEG = DEG, STALE_FULL = STALE_FULL, FONT = FONT, FONT_MIN = FONT_MIN,
    ICON_FILL = ICON_FILL, GLOW_FILL = GLOW_FILL, iconTexture = iconTexture,
    clamp = clamp, wrapDegrees = wrapDegrees, color = color, lerp = lerp,
    contactColor = contactColor, iconName = iconName, ghostAlpha = ghostAlpha,
    HullShape = HullShape, hullIcon = hullIcon,
}

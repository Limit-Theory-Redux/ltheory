-- The sensor HUD's colours, looks and map icons, and the helpers its parts share.
--
-- Colours: a contact is yellow while it's only heard (L1: unknown, possibly a
-- threat), and from L2 on, when it's classed, its standing: green owned, cyan
-- friendly, grey neutral (and wrecks), red hostile. White is yours: your scan
-- and pulse, the ring on your target, the arrow toward it. The HUD itself is
-- blue. Ships and wrecks show as their hull's size icon (`hullIcon`), the rest
-- as the game map icons (station, asteroid, planet, star; res/tex2d/map-icon).

local SensorModel = require("Modules.Sensors.SensorModel")
local HullIconDefs = require("Shared.Definitions.HullIconDefs")
local ShipTierDefs = require("Shared.Definitions.ShipTierDefs")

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
    cloak = rgb(183, 155, 255),   -- your cloak: that it runs, and how close you can still be found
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

local function clamp(x, lo, hi) return (math.min(hi, math.max(lo, x))) end

local function wrapDegrees(a) return (a + 540) % 360 - 180 end

local function color(c, alpha) return (Color(c[1], c[2], c[3], math.max(0, alpha or 1))) end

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

-- The hull size icons (`HullIconDefs`), which the docked screens draw too.
local HULL_ICONS = HullIconDefs.byTier
-- A ship or wreck whose signature has no size tier: the smallest of its size class (SensorModel.shipClass).
local CLASS_ICONS = { HULL_ICONS[1], HULL_ICONS[2], HULL_ICONS[4] }

--- A ship's or wreck's hull size icon ({ count, group }); nil for anything else.
---@param o SensorObject
---@return HullIcon|nil
local function hullIcon(o)
    if o.kind ~= "ship" and o.kind ~= "wreck" then return nil end
    return HULL_ICONS[o.sizeTier] or CLASS_ICONS[SensorModel.shipClass(o)] or CLASS_ICONS[1]
end

-- A ship's kind as words ("BulkFreighter": "Bulk freighter"), made once each.
local KIND_WORDS = {}
local function apart(a, b) return a .. " " .. b:lower() end
local function kindWords(name)
    local words = KIND_WORDS[name]
    if not words then
        words = name:gsub("(%l)(%u)", apart)
        KIND_WORDS[name] = words
    end
    return words
end

--- What it is, in words: a ship's size tier ("T4 ship"), with its kind once
--- it is known ("Tanker, T4"), else its kind ("Station", "Wreck").
---@param o SensorObject
---@param icon HullIcon|nil its hull icon (`hullIcon`)
---@param known boolean|nil what kind of ship it is has been read
---@return string
local function classOf(o, icon, known)
    if o.kind == "ship" and icon then
        local tier = ShipTierDefs.label(icon.count)
        return known and o.shipKind and kindWords(o.shipKind) .. ", " .. tier or tier .. " ship"
    end
    local kind = SensorModel.kinds[o.kind]
    return kind and kind.name or o.kind
end

--- How strongly a lost contact's ghost still shows: a ship's fades as
--- it could have moved on; anything else stays where it was.
local function ghostAlpha(c)
    if c.object.kind ~= "ship" then return 0.6 end
    return (math.max(0.25, 0.75 - 0.5 * c.lost / GHOST_FADE))
end

return {
    STYLE = STYLE, DEG = DEG, STALE_FULL = STALE_FULL, FONT = FONT, FONT_MIN = FONT_MIN,
    ICON_FILL = ICON_FILL, GLOW_FILL = GLOW_FILL, iconTexture = iconTexture,
    clamp = clamp, wrapDegrees = wrapDegrees, color = color, lerp = lerp,
    contactColor = contactColor, iconName = iconName, ghostAlpha = ghostAlpha,
    hullIcon = hullIcon, classOf = classOf,
}

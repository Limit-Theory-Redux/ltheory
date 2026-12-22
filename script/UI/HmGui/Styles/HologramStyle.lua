--- The look of the HUD's hologram panels, after the HUD modes mock: the
--- hologram's colour follows the hull in three bands, and the shield is a ring
--- round the panel.
---
--- - Hull bands: blue from 100 % down to 51 %, yellow from 50 % to 26 %, red
---   from 25 % to 1 %, nothing left at 0 %. A band's rim colour is the edge-on
---   glow and the edge lines; its fill colour is the faces seen face-on.
--- - The shield ring (Field + Arc): a faint full circle, and over it an arc
---   whose length is the shield, lit evenly either side of the top, with the
---   field's soft glow running along it and fading out at its ends. No shield
---   left: a dashed circle.
local HologramStyle = {}

---@param r number
---@param g number
---@param b number
---@return number[]
local function rgb(r, g, b) return { r / 255, g / 255, b / 255 } end

HologramStyle.color = {
    hud = rgb(26, 153, 255),
    cyan = rgb(51, 230, 255),
    pale = rgb(190, 225, 255),
    white = rgb(235, 245, 255),
    grey = rgb(170, 178, 190),
}

HologramStyle.bands = {
    blue = { rim = { 0.25, 0.78, 1.0 }, fill = { 0.04, 0.28, 0.95 } },
    yellow = { rim = { 1.0, 0.84, 0.22 }, fill = { 0.5, 0.36, 0.03 } },
    red = { rim = { 1.0, 0.3, 0.24 }, fill = { 0.55, 0.05, 0.04 } },
    grey = { rim = { 0.67, 0.70, 0.75 }, fill = { 0.22, 0.24, 0.28 } }, -- a wreck, or a memory
}

local NONE = { rim = { 0, 0, 0 }, fill = { 0, 0, 0 } }

--- The hull band of `hull` (0 to 1), switching at whole percentages.
---@param hull number
---@return { rim: number[], fill: number[] }
function HologramStyle.band(hull)
    local p = math.floor(hull * 100 + 0.5)
    if p <= 0 then return NONE end
    if p >= 51 then return HologramStyle.bands.blue end
    if p >= 26 then return HologramStyle.bands.yellow end
    return HologramStyle.bands.red
end

--- The colour a hull percentage is written in: its band's rim colour.
---@param hull number
---@return number[]
function HologramStyle.hullColor(hull)
    if hull <= 0.005 then return HologramStyle.bands.red.rim end
    return HologramStyle.band(hull).rim
end

-- The ring's looks, in window pixels: defined again when the scale changes.
---@type number|nil
local definedScale
local LOOKS = {
    ["hologram.ringLine"] = { core = 1, coreWidth = 0.6, glow = 0, shade = 1 },
    ["hologram.ringArc"] = { core = 0.95, coreWidth = 0.7, glow = 0.35, glowWidth = 3, shade = 0 },
    ["hologram.ringField"] = { core = 0, coreWidth = 1, glow = 0.85, glowWidth = 14, shade = 0 },
}
local SCALED = { coreWidth = true, glowWidth = true }

---@param scale number
local function defineLooks(scale)
    if definedScale == scale then return end
    definedScale = scale
    for name, values in pairs(LOOKS) do
        ---@type table<string, number>
        local scaled = {}
        for param, value in pairs(values) do scaled[param] = SCALED[param] and value * scale or value end
        UICore.Look.define(name, scaled)
    end
end

---@param c UIRgbColor
---@param alpha number
---@param width number
---@param x number
---@param y number
---@param r number
---@param start number
---@param sweep number
---@param look string
local function arc(c, alpha, width, x, y, r, start, sweep, look)
    Gui:arc(Color(c[1], c[2], c[3], alpha), width, start, sweep)
    Gui:setFixedSize(2 * r, 2 * r)
    Gui:setPosition(x - r, y - r)
    Gui:setStrokeLook(look)
end

--- The shield ring round a panel centred on x, y with radius r, all in window
--- pixels, for a shield of 0 to 1; `scale` is window pixels per HUD pixel.
--- Draw it inside a container that doesn't clip (the glow reaches outside).
---@param x number
---@param y number
---@param r number
---@param shield number
---@param scale number
---@param alpha number|nil the whole ring's opacity (default 1)
function HologramStyle.shieldRing(x, y, r, shield, scale, alpha)
    defineLooks(scale)
    alpha = alpha or 1
    local c = HologramStyle.color
    if shield <= 0.001 then
        arc(c.hud, 0.35 * alpha, 1.2 * scale, x, y, r, 0, 360, "hologram.ringLine")
        Gui:setStrokeDash(3 * scale, 7 * scale, 0)
        return
    end
    arc(c.hud, 0.16 * alpha, 1 * scale, x, y, r, 0, 360, "hologram.ringLine")
    -- the lit arc either side of the top, its ends fading over up to 18 degrees
    local half = shield * 180
    local fade = math.min(18, half)
    local sweep = math.min(360, 2 * half)
    arc(c.hud, 0.55 * alpha, 3 * scale, x, y, r + 4 * scale, -sweep / 2, sweep, "hologram.ringField")
    Gui:setShapeFade(0, half - fade, half)
    arc(c.cyan, alpha, 2 * scale, x, y, r, -sweep / 2, sweep, "hologram.ringArc")
    Gui:setShapeFade(0, half - fade, half)
end

return HologramStyle

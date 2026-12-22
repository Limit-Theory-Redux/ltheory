local DrawEx = require("UI.DrawEx")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")

--- The frame every map draws over itself, in the Edge look, so it is plain
--- that a map is open and why the ship's keys don't fly the ship: a dark
--- fade down from the top with the system on the left, the maps as tabs in
--- the middle (the open one underlined in teal) and how to close it on the
--- right; along the bottom, the open map's controls.
---@class MapFrame
local MapFrame = {}

local FONT = 'Roboto'
local FONT_MED = 'RobotoMedium'
local MONO = 'FiraMono'
local BAR_HEIGHT = 64
local TEAL = { 0.25, 0.82, 0.75 }
local TEXT = { 0.89, 0.91, 0.93 }
local DIM = { 0.55, 0.58, 0.62 }
local SUB_KEY = { 0.76, 0.79, 0.82 }

--- The maps in M's order: tab name and each map's own controls format (%s = autopilot key).
local MAPS = {
    { tab = "System", controlsFmt = "Click: select  ·  %s: autopilot to it  ·  Wheel: zoom  ·  Right drag: pan  ·  Amber: unidentified signatures" },
    { tab = "Galaxy", controlsFmt = "Click: plot a route  ·  %s: set course  ·  Wheel: zoom  ·  Right drag: pan" },
}

--- Height of the top bar: what a map keeps clear at the top of its area.
MapFrame.barHeight = BAR_HEIGHT
--- Height of the bottom controls strip: what a map keeps clear at the bottom of its area.
MapFrame.bottomHeight = 56

--- Where each tab was last drawn, for clicks: { mode, x, y, w, h }.
---@type { mode: integer, x: number, y: number, w: number, h: number }[]
local tabRects = {}

--- The map whose tab is under a screen position, or nil.
---@param px number
---@param py number
---@return integer|nil mode
function MapFrame.tabAt(px, py)
    for _, t in ipairs(tabRects) do
        if px >= t.x and px <= t.x + t.w and py >= t.y and py <= t.y + t.h then return t.mode end
    end
    return nil
end

---@param font string
---@param s string
---@param size integer
---@param x number
---@param y number
---@param w number
---@param h number
---@param rgb UIRgbColor
---@param a? number
---@param alignX? number
local function text(font, s, size, x, y, w, h, rgb, a, alignX)
    DrawEx.TextAlpha(font, s, size, x, y, w, h, rgb[1], rgb[2], rgb[3], a or 1, alignX or 0, 0.5)
end

---@param font string
---@param size integer
---@param s string
---@return number
local function width(font, size, s)
    return Cache.Font(font, size):getSize(s).z
end

--- A dark band fading out from an edge: `steps` strips, each fainter.
---@param x number
---@param y number
---@param w number
---@param h number
---@param fromBottom boolean
local function fadeBand(x, y, w, h, fromBottom)
    local steps = 16
    local step = h / steps
    for i = 0, steps - 1 do
        local a = 0.88 * (1 - i / steps)
        local sy = fromBottom and (y + h - (i + 1) * step) or (y + i * step)
        DrawEx.SimpleRect(x, sy, w, math.ceil(step), Color(0.016, 0.024, 0.04, a))
    end
end

--- The dark band a map's selection sits on, against the right edge: solid
--- under the text, fading out to the left. Returns where the text starts and
--- how wide it may be.
---@param right number the map's right edge
---@param y number
---@param h number
---@return number x
---@return number w
function MapFrame.sidePanel(right, y, h)
    local w, solid = 400, 300
    local x0 = right - w
    local steps = 16
    local fadeW = (w - solid) / steps
    for i = 0, steps - 1 do
        DrawEx.SimpleRect(x0 + i * fadeW, y, math.ceil(fadeW), h, Color(0.016, 0.024, 0.04, 0.85 * (i + 1) / steps))
    end
    DrawEx.SimpleRect(x0 + w - solid, y, solid, h, Color(0.016, 0.024, 0.04, 0.85))
    return right - 44 - 250, 250
end

---@param mode integer 1 = system, 2 = galaxy
---@param mapCount integer how many maps M cycles through (no galaxy map without a galaxy)
---@param x number
---@param y number
---@param w number
---@param h number
function MapFrame.draw(mode, mapCount, x, y, w, h)
    local map = MAPS[mode]
    if not map then return end

    fadeBand(x, y, w, BAR_HEIGHT + 24, false)
    fadeBand(x, y + h - 56, w, 56, true)

    -- Left: where you are, as the HUD's system chip
    local game = Meridian
    local system = game and game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    local level = game and game.currentHostility and game:currentHostility()
    local cy = y + 30
    local c = level and level.color or TEAL
    DrawEx.Circle(x + 44, cy, 4, Color(c[1], c[2], c[3], 1))
    local lx = x + 60
    if system then
        local name = system.name:upper()
        text(FONT_MED, name, 14, lx, cy - 10, 400, 20, TEXT)
        lx = lx + width(FONT_MED, 14, name) + 14
    end
    if level then
        text(FONT_MED, level.name:upper(), 10, lx, cy - 8, 600, 16, DIM)
    end

    -- Middle: the maps as tabs, the open one underlined
    local size = 13
    local pad = 18
    local total = 0
    for i = 1, mapCount do total = total + width(FONT_MED, size, MAPS[i].tab) + 2 * pad end
    local tx = x + (w - total) / 2
    tabRects = {}
    local mouse = Input:mouse():position()
    for i = 1, mapCount do
        local label = MAPS[i].tab
        local tw = width(FONT_MED, size, label) + 2 * pad
        local rect = { mode = i, x = tx, y = y + 14, w = tw, h = 34 }
        tabRects[#tabRects + 1] = rect
        local lit = i == mode
        local hover = mouse.x >= rect.x and mouse.x <= rect.x + rect.w and mouse.y >= rect.y and mouse.y <= rect.y + rect.h
        text(FONT_MED, label, size, tx, rect.y, tw, rect.h, (lit or hover) and TEXT or DIM, 1, 0.5)
        if lit then
            DrawEx.SimpleRect(tx, rect.y + rect.h - 2, tw, 2, Color(TEAL[1], TEAL[2], TEAL[3], 1))
        end
        tx = tx + tw
    end

    -- Right: how to leave
    local mapKey = ControlsHelp.keyOf(GeneralActions.CycleMapMode) or "M"
    local topKeys = { mapKey, "Esc" }
    local topLabels = { "switch map", "close" }
    ---@type number
    local rx = x + w - 44
    for i = 2, 1, -1 do
        local key, what = topKeys[i], topLabels[i]
        local ww = width(FONT, 12, what)
        ---@type number
        local labelX = rx - ww
        text(FONT, what, 12, labelX, cy - 9, ww + 4, 18, DIM)
        local kw = width(MONO, 11, key) + 12
        ---@type number
        local keyX = labelX - 8 - kw
        DrawEx.SimpleBorder(1, keyX, cy - 10, kw, 20, Color(1, 1, 1, 0.16))
        text(MONO, key, 11, keyX, cy - 10, kw, 20, SUB_KEY, 1, 0.5)
        rx = keyX - 20
    end

    -- Bottom: the map's controls, and why the ship doesn't respond
    local apKey = ControlsHelp.keyOf(GeneralActions.AutoPilotToggle) or "N"
    local controls = string.format(map.controlsFmt, apKey)
    text(FONT, controls .. "   ·   Ship controls paused: the autopilot keeps flying", 12,
        x, y + h - 34, w, 18, DIM, 1, 0.5)
end

return MapFrame

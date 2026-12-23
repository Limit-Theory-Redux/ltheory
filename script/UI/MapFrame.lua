local DrawEx = require("UI.DrawEx")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local AppActions = require("Input.ActionBindings.AppActions")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

--- The frame every map draws over itself, in the Edge look, so it is plain
--- that a map is open and why the ship's keys don't fly the ship: a dark
--- fade down from the top with the system on the left, the maps as tabs in
--- the middle (the open one underlined in teal) and how to close it on the
--- right; along the bottom, the open map's controls.
---@class (exact) MapFrame
---@field barHeight number
---@field bottomHeight number
---@field topBarHeight fun(scale?: number): number
---@field bottomBarHeight fun(scale?: number): number
---@field tabAt fun(px: number, py: number): integer|nil
---@field sidePanel fun(right: number, y: number, h: number): number, number
---@field draw fun(mode: integer, mapCount: integer, x: number, y: number, w: number, h: number)
local MapFrame = {}

local FONT = 'Roboto'
local FONT_MED = 'RobotoMedium'
local MONO = 'FiraMono'
local BAR_HEIGHT = 64
local BOTTOM_HEIGHT = 56
local TEAL = { 0.25, 0.82, 0.75 }
local TEXT = { 0.89, 0.91, 0.93 }
local DIM = { 0.55, 0.58, 0.62 }
local SUB_KEY = { 0.76, 0.79, 0.82 }

--- The maps in M's order: tab name and each map's own controls format (%s = autopilot key).
local MAPS = {
    { tab = "System", controlsFmt = "Click: select  ·  %s: autopilot to it  ·  Wheel: zoom  ·  Right drag: pan  ·  Amber: unidentified signatures" },
    { tab = "Galaxy", controlsFmt = "Click: plot a route  ·  %s: set course  ·  Wheel: zoom  ·  Right drag: pan" },
}

--- Base design height of the top bar (1080p, 1.0x HUD scale).
MapFrame.barHeight = BAR_HEIGHT
--- Base design height of the bottom controls strip (1080p, 1.0x HUD scale).
MapFrame.bottomHeight = BOTTOM_HEIGHT

--- Scaled height of the top bar in screen pixels.
---@param scale number|nil
---@return number
function MapFrame.topBarHeight(scale)
    local s = scale or EdgeStyle.hudScale()
    return math.ceil(BAR_HEIGHT * s)
end

--- Scaled height of the bottom controls strip in screen pixels.
---@param scale number|nil
---@return number
function MapFrame.bottomBarHeight(scale)
    local s = scale or EdgeStyle.hudScale()
    return math.ceil(BOTTOM_HEIGHT * s)
end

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

    local s = EdgeStyle.hudScale()
    local topH = MapFrame.topBarHeight(s)
    local bottomH = MapFrame.bottomBarHeight(s)

    fadeBand(x, y, w, topH + math.ceil(24 * s), false)
    fadeBand(x, y + h - bottomH, w, bottomH, true)

    -- Left: where you are, as the HUD's system chip
    local game = Meridian
    local system = game and game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    local level = game and game.currentHostility and game:currentHostility()
    local cy = y + topH * 0.5
    local c = level and level.color or TEAL
    DrawEx.Circle(x + 44 * s, cy, math.max(3, 4 * s), Color(c[1], c[2], c[3], 1))
    local lx = x + 60 * s
    local nameSize = EdgeStyle.screenFontSize(EdgeStyle.type.title, s)
    local nameH = math.max(nameSize + 4, 20 * s)
    if system then
        local name = system.name:upper()
        text(FONT_MED, name, nameSize, lx, cy - nameH * 0.5, 400 * s, nameH, TEXT)
        lx = lx + width(FONT_MED, nameSize, name) + 14 * s
    end
    if level then
        local hostSize = EdgeStyle.screenFontSize(EdgeStyle.type.label, s)
        local hostH = math.max(hostSize + 4, 16 * s)
        text(FONT_MED, level.name:upper(), hostSize, lx, cy - hostH * 0.5, 600 * s, hostH, DIM)
    end

    -- Middle: the maps as tabs, the open one underlined
    local tabSize = EdgeStyle.screenFontSize(EdgeStyle.type.body, s)
    local pad = 18 * s
    local total = 0
    for i = 1, mapCount do total = total + width(FONT_MED, tabSize, MAPS[i].tab) + 2 * pad end
    local tx = x + (w - total) / 2
    local tabH = math.max(tabSize + 12, 34 * s)
    local tabY = cy - tabH * 0.5
    local lineH = math.max(2, math.floor(2 * s + 0.5))
    tabRects = {}
    local mouse = Input:mouse():position()
    for i = 1, mapCount do
        local label = MAPS[i].tab
        local tw = width(FONT_MED, tabSize, label) + 2 * pad
        local rect = { mode = i, x = tx, y = tabY, w = tw, h = tabH }
        tabRects[#tabRects + 1] = rect
        local lit = i == mode
        local hover = mouse.x >= rect.x and mouse.x <= rect.x + rect.w and mouse.y >= rect.y and mouse.y <= rect.y + rect.h
        text(FONT_MED, label, tabSize, tx, rect.y, tw, rect.h, (lit or hover) and TEXT or DIM, 1, 0.5)
        if lit then
            DrawEx.SimpleRect(tx, rect.y + rect.h - lineH, tw, lineH, Color(TEAL[1], TEAL[2], TEAL[3], 1))
        end
        tx = tx + tw
    end

    -- Right: how to leave
    local mapKey = ControlsHelp.keyOf(GeneralActions.CycleMapMode) or "M"
    local escKey = ControlsHelp.keyOf(AppActions.Escape) or "Esc"
    local topKeys = { mapKey, escKey }
    local topLabels = { "switch map", "close" }
    local labelSize = EdgeStyle.screenFontSize(EdgeStyle.type.caption, s)
    local labelH = math.max(labelSize + 4, 18 * s)
    local keySize = EdgeStyle.screenFontSize(EdgeStyle.type.mono, s)
    local keyH = math.max(keySize + 6, 20 * s)
    ---@type number
    local rx = x + w - 44 * s
    for i = 2, 1, -1 do
        local key, what = topKeys[i], topLabels[i]
        local ww = width(FONT, labelSize, what)
        ---@type number
        local labelX = rx - ww
        text(FONT, what, labelSize, labelX, cy - labelH * 0.5, ww + 4 * s, labelH, DIM)
        local kw = width(MONO, keySize, key) + 12 * s
        ---@type number
        local keyX = labelX - 8 * s - kw
        DrawEx.SimpleBorder(1, keyX, cy - keyH * 0.5, kw, keyH, Color(1, 1, 1, 0.16))
        text(MONO, key, keySize, keyX, cy - keyH * 0.5, kw, keyH, SUB_KEY, 1, 0.5)
        rx = keyX - 20 * s
    end

    -- Bottom: the map's controls, and why the ship doesn't respond
    local apKey = ControlsHelp.keyOf(GeneralActions.AutoPilotToggle) or "N"
    local controls = string.format(map.controlsFmt, apKey)
    local fullControls = controls .. "   ·   Ship controls paused: the autopilot keeps flying"
    local ctrlSize = EdgeStyle.screenFontSize(EdgeStyle.type.caption, s)
    local ctrlFont = Cache.Font(FONT, ctrlSize)
    local padX = math.ceil(24 * s)
    local maxCtrlW = math.max(0, w - padX * 2)
    local clippedControls = EdgeStyle.truncate(fullControls, ctrlFont, maxCtrlW)
    local ctrlH = math.max(ctrlSize + 6, 18 * s)
    text(FONT, clippedControls, ctrlSize,
        x + padX, y + h - bottomH * 0.5 - ctrlH * 0.5, maxCtrlW, ctrlH, DIM, 1, 0.5)
end

return MapFrame

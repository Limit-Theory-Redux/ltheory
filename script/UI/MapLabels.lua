local DrawEx = require("UI.DrawEx")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

--- Map labels that don't overlap. A map adds the labels of a frame, then draws
--- them: in priority order, each label takes the first of four spots around
--- its marker (right, left, above, below) that is on screen and clear of the
--- labels already placed. A label with no clear spot is left out, unless it
--- is `always` shown (the selection).
---
---     local labels = MapLabels.begin()
---     MapLabels.add(labels, { text = "Planet 1", x = sx, y = sy, anchor = 4,
---         priority = MapLabels.priorityOf(entity), color = { 0.3, 0.6, 1.0 } })
---     MapLabels.draw(labels, 0, 0, Window:width(), Window:height())
---@class (exact) MapLabels
---@field priorityOf fun(entity: Entity|nil): number
---@field begin fun(): MapLabelLayout
---@field reserve fun(layout: MapLabelLayout, x: number, y: number, w: number, h: number)
---@field playerMarker fun(layout: MapLabelLayout, px: number, py: number, x: number, y: number, w: number, h: number)
---@field add fun(layout: MapLabelLayout, label: MapLabel)
---@field draw fun(layout: MapLabelLayout, x: number, y: number, w: number, h: number)
local MapLabels = {}

local FONT = 'RobotoMedium'
local GAP = 4      -- pixels between a marker and its label
local PADDING = 2  -- pixels kept clear around each placed label

-- How much a label matters, by the entity's kind (its name, e.g.
-- "PlanetEntity(12)"). First match wins; the selection comes before all of
-- them. The player's ship has no label: `playerMarker`.
local PRIORITIES = {
    { "StarEntity", 100 },
    { "SpaceshipEntity", 90 },
    { "PlanetEntity", 80 },
    { "JumpGateEntity", 70 },
    { "SpaceStationEntity", 60 },
    { "AsteroidBeltEntity", 50 },
    { "AsteroidRingEntity", 50 },
    { "MoonEntity", 40 },
    { "AsteroidEntity", 10 },
}

--- A label priority for an entity, from its kind.
---@param entity Entity|nil
---@return number
function MapLabels.priorityOf(entity)
    local name = entity and tostring(entity) or ""
    for _, p in ipairs(PRIORITIES) do
        if name:find(p[1], 1, true) then return p[2] end
    end
    return 20
end

---@return MapLabelLayout layout
function MapLabels.begin()
    return { items = {}, reserved = {} }
end

--- Reserve a screen-space rectangle (e.g. an overlay panel or controls strip)
--- so non-always labels avoid it. Call before `draw`.
---@param layout MapLabelLayout
---@param x number
---@param y number
---@param w number
---@param h number
function MapLabels.reserve(layout, x, y, w, h)
    if w > 0 and h > 0 then
        layout.reserved[#layout.reserved + 1] = { x = x, y = y, w = w, h = h }
    end
end

local PLAYER_RADIUS = 13 -- the halo round the cross, and what labels keep clear of
local PLAYER_ARM = 10    -- half the cross's span
local PULSE_TIME = 1.1   -- seconds the opening pulse takes
local PULSE_REACH = 64   -- pixels it spreads to

--- The opening pulse: it starts again whenever the marker comes back after
--- not being drawn for a moment (the map was closed).
local lastDrawn, pulseStart = nil, nil

--- The player's ship: a white cross in a teal ring, no text, that sends
--- one ring out when the map opens. Always drawn: off the screen area it sits
--- at the area's edge, toward the ship, with a second ring. Labels keep clear
--- of it. Call before `draw`.
---@class (exact) MapLabelLayout
---@field reserved { x: number, y: number, w: number, h: number }[]
---@field items MapLabel[]

---@param layout MapLabelLayout
---@param px number the ship's screen position
---@param py number
---@param x number the screen area
---@param y number
---@param w number
---@param h number
function MapLabels.playerMarker(layout, px, py, x, y, w, h)
    local m = PLAYER_RADIUS + 4
    local cx = math.max(x + m, math.min(x + w - m, px))
    local cy = math.max(y + m, math.min(y + h - m, py))
    local offScreen = cx ~= px or cy ~= py

    if not lastDrawn or lastDrawn:getElapsed() > 0.25 then pulseStart = TimeStamp.Now() end
    lastDrawn = TimeStamp.Now()
    local t = pulseStart and pulseStart:getElapsed() / PULSE_TIME or 1
    if t < 1 then
        local ease = 1 - (1 - t) * (1 - t)
        DrawEx.Ring(cx, cy, PLAYER_RADIUS + ease * (PULSE_REACH - PLAYER_RADIUS),
            Color(0.25, 0.82, 0.75, 0.9 * (1 - t)), true)
    end

    DrawEx.Ring(cx, cy, PLAYER_RADIUS + 3, Color(0.25, 0.82, 0.75, 0.8), false)
    -- The cross: dark under white, so it reads on a planet or a belt
    local a = PLAYER_ARM
    local shade, white = Color(0.0, 0.0, 0.0, 0.85), Color(1.0, 1.0, 1.0, 1.0)
    DrawEx.SimpleLine(cx - a, cy - a, cx + a, cy + a, shade, 6)
    DrawEx.SimpleLine(cx - a, cy + a, cx + a, cy - a, shade, 6)
    DrawEx.SimpleLine(cx - a, cy - a, cx + a, cy + a, white, 3)
    DrawEx.SimpleLine(cx - a, cy + a, cx + a, cy - a, white, 3)
    if offScreen then
        -- A second ring: the ship is beyond the edge in this direction
        DrawEx.Ring(cx, cy, PLAYER_RADIUS + 4, Color(1.0, 1.0, 1.0, 0.5), false)
    end
    table.insert(layout.reserved, { x = cx - m, y = cy - m, w = 2 * m, h = 2 * m })
end

---@class (exact) MapLabel
---@field text string
---@field x number marker position on screen
---@field y number
---@field anchor number|nil half the marker's size: labels keep clear of it (default 4)
---@field priority number|nil higher is placed first (default 0)
---@field always boolean|nil shown even when it overlaps (the selection)
---@field color Color|UIRgbColor|number[] { r, g, b[, a] } or a Color
---@field size number|nil font size in design pixels (default EdgeStyle.MIN_DESIGN_PX)
---@field order integer|nil insertion order (set by MapLabels.add)

---@param layout MapLabelLayout
---@param label MapLabel
function MapLabels.add(layout, label)
    label.order = #layout.items + 1
    table.insert(layout.items, label)
end

---@class (exact) MapLabelBox
---@field x number
---@field y number
---@field w number
---@field h number

local TEXT_SIZE_CACHE_MAX = 512
---@type table<number, table<string, number>>
local textWidthCache = {}
---@type table<number, table<string, number>>
local textHeightCache = {}
local textSizeCacheCount = 0

-- Pooled numeric arrays for placed label bounds, cleared by count each frame.
---@type number[]
local placedX = {}
---@type number[]
local placedY = {}
---@type number[]
local placedW = {}
---@type number[]
local placedH = {}

---@param a MapLabel
---@param b MapLabel
---@return boolean
local function compareLabels(a, b)
    local pa = (a.always and 1e6 or 0) + (a.priority or 0)
    local pb = (b.always and 1e6 or 0) + (b.priority or 0)
    if pa ~= pb then return pa > pb end
    return a.order < b.order
end

---@param size number
---@param text string
---@return number, number
local function measureText(size, text)
    ---@type table<string, number>|nil
    local widths = textWidthCache[size]
    if widths then
        local tw = widths[text]
        if tw then
            return tw, textHeightCache[size][text]
        end
    end

    if textSizeCacheCount >= TEXT_SIZE_CACHE_MAX then
        textWidthCache = {}
        textHeightCache = {}
        textSizeCacheCount = 0
        widths = nil
    end

    local bound = Cache.Font(FONT, size):getSize(text)
    local tw, th = bound.z, math.max(bound.w, size)
    if not widths then
        widths = {}
        textWidthCache[size] = widths
        textHeightCache[size] = {}
    end
    widths[text] = tw
    textHeightCache[size][text] = th
    textSizeCacheCount = textSizeCacheCount + 1
    return tw, th
end

---@param cx number
---@param cy number
---@param cw number
---@param ch number
---@param placedCount integer
---@return boolean
local function isClear(cx, cy, cw, ch, placedCount)
    local cxRight = cx + cw + PADDING
    local cyBottom = cy + ch + PADDING
    for i = 1, placedCount do
        local bx = placedX[i]
        local by = placedY[i]
        if cx < bx + placedW[i] + PADDING and bx < cxRight
            and cy < by + placedH[i] + PADDING and by < cyBottom
        then
            return false
        end
    end
    return true
end

---@param sx number
---@param sy number
---@param tw number
---@param th number
---@param x number
---@param y number
---@param xMax number
---@param yMax number
---@param placedCount integer
---@return boolean
local function canPlace(sx, sy, tw, th, x, y, xMax, yMax, placedCount)
    if not (sx >= x and sy >= y and sx + tw <= xMax and sy + th <= yMax) then
        return false
    end
    return isClear(sx, sy, tw, th, placedCount)
end

---@param color Color|UIRgbColor|number[]
---@return number, number, number, number
local function rgba(color)
    if color.r then return color.r, color.g, color.b, color.a or 1 end
    return color[1], color[2], color[3], color[4] or 1
end

--- Place and draw the frame's labels inside the screen area (x, y, w, h).
---@param layout MapLabelLayout
---@param x number
---@param y number
---@param w number
---@param h number
function MapLabels.draw(layout, x, y, w, h)
    local items = layout.items
    table.sort(items, compareLabels)

    local reserved = layout.reserved
    ---@type integer
    local placedCount = #reserved
    for i = 1, placedCount do
        local rect = reserved[i]
        placedX[i] = rect.x
        placedY[i] = rect.y
        placedW[i] = rect.w
        placedH[i] = rect.h
    end

    local xMax, yMax = x + w, y + h
    local hudScale = EdgeStyle.hudScale()
    for i = 1, #items do
        local label = items[i]
        local size = EdgeStyle.screenFontSize(label.size or EdgeStyle.MIN_DESIGN_PX, hudScale)
        local tw, th = measureText(size, label.text)
        local a = (label.anchor or 4) + GAP
        local lx, ly = label.x, label.y
        local halfTh = th / 2
        local halfTw = tw / 2

        local rightX, rightY = lx + a, ly - halfTh
        local leftX, leftY = lx - a - tw, ly - halfTh
        local aboveX, aboveY = lx - halfTw, ly - a - th
        local belowX, belowY = lx - halfTw, ly + a

        ---@type number|nil, number|nil
        local chosenX, chosenY
        if canPlace(rightX, rightY, tw, th, x, y, xMax, yMax, placedCount) then
            chosenX, chosenY = rightX, rightY
        elseif canPlace(leftX, leftY, tw, th, x, y, xMax, yMax, placedCount) then
            chosenX, chosenY = leftX, leftY
        elseif canPlace(aboveX, aboveY, tw, th, x, y, xMax, yMax, placedCount) then
            chosenX, chosenY = aboveX, aboveY
        elseif canPlace(belowX, belowY, tw, th, x, y, xMax, yMax, placedCount) then
            chosenX, chosenY = belowX, belowY
        elseif label.always then
            chosenX = math.max(x, math.min(xMax - tw, rightX))
            chosenY = math.max(y, math.min(yMax - th, rightY))
        end

        if chosenX and chosenY then
            placedCount = placedCount + 1
            placedX[placedCount] = chosenX
            placedY[placedCount] = chosenY
            placedW[placedCount] = tw
            placedH[placedCount] = th
            local r, g, b, alpha = rgba(label.color)
            DrawEx.TextAlpha(FONT, label.text, size, chosenX, chosenY, tw, th, r, g, b, alpha, 0.0, 0.5)
        end
    end
end

return MapLabels

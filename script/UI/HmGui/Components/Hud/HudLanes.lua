--- Per-frame screen-lane reservations (in window pixels) so stacked flight HUD
--- overlays (cameraLabel, TargetsPanel, AckAlertsPanel, TargetSensorPanel,
--- OverviewPanel, ActionBarPanel, MenuBarPanel, MessageLogPanel, UIJuice)
--- never collide.
--- Reset once per frame via `HudLanes.beginFrame()` before HUD panels draw.

local E = require("UI.HmGui.Styles.EdgeStyle")

---@class (exact) HudLanes
---@field scale fun(scale?: number): number
---@field toWindowPx fun(designPx: number, scale?: number): number
---@field toDesignPx fun(windowPx: number, scale?: number): number
---@field fromBottomWindowY fun(bottomMarginDesignPx: number, scale?: number, winH?: number): number
---@field toBottomDesignPx fun(windowY: number, scale?: number, winH?: number): number
---@field beginFrame fun()
---@field reserveTopCenter fun(bottomY: number)
---@field topCenterBottom fun(): number|nil
---@field topCenterNextY fun(defaultDesignY: number, gapDesignPx?: number, scale?: number): number
---@field reserveTopRight fun(bottomY: number)
---@field topRightBottom fun(): number|nil
---@field reserveBottomRight fun(topY: number)
---@field bottomRightTop fun(): number|nil
---@field bottomRightNextBottom fun(defaultBottomDesignPx: number, gapDesignPx?: number, scale?: number, winH?: number): number
---@field rightEdgeAvailableHeight fun(topDesignY: number, gapDesignPx?: number, defaultBottomMarginDesignPx?: number, scale?: number, winH?: number): number
---@field reserveBottomCenter fun(leftX: number, rightX: number)
---@field bottomCenterBounds fun(): number|nil, number|nil
---@field bottomLeftMaxWidth fun(leftMarginDesignPx: number, gapDesignPx?: number, scale?: number, winW?: number): number
---@field reserveBottomLeft fun(topY: number)
---@field bottomLeftTop fun(): number|nil
---@field bottomLeftNextBottom fun(defaultBottomDesignPx: number, gapDesignPx?: number, scale?: number, winH?: number): number
---@field reserveCenterRadialTop fun(topY: number)
---@field centerRadialTop fun(): number|nil
---@field reserveCenterRadialBottom fun(bottomY: number)
---@field centerRadialBottom fun(): number|nil
---@field reserveBottomCenterTop fun(topY: number)
---@field bottomCenterTop fun(): number|nil
---@field reserveRightEdge fun(leftX: number)
---@field rightEdgeLeft fun(): number|nil
---@field rightCenterAvailableWidth fun(centerClearanceDesignPx: number, gapDesignPx?: number, defaultRightMarginDesignPx?: number, scale?: number, winW?: number): number, number
local HudLanes = {}

--- Lowest reserved y (pixels from top) in the top-center lane, or nil.
---@type number|nil
local topCenterBottom = nil

--- Lowest reserved y (pixels from top) in the top-right lane, or nil.
---@type number|nil
local topRightBottom = nil

--- Highest reserved y (pixels from top) in the bottom-right lane, or nil.
---@type number|nil
local bottomRightTop = nil

--- Horizontal bounds (pixels from left) of the bottom-center bar, or nil.
---@type number|nil
local bottomCenterLeft = nil
---@type number|nil
local bottomCenterRight = nil

--- Highest reserved y (pixels from top) in the bottom-left lane, or nil.
---@type number|nil
local bottomLeftTop = nil

--- Highest reserved y (pixels from top) of the center radial HUD, or nil.
---@type number|nil
local centerRadialTop = nil

--- Lowest reserved y (pixels from top) of the center radial HUD, or nil.
---@type number|nil
local centerRadialBottom = nil

--- Highest reserved y (pixels from top) of bottom-center panels, or nil.
---@type number|nil
local bottomCenterTop = nil

--- Leftmost reserved x (pixels from left) in the right-edge lane (e.g. OverviewPanel), or nil.
---@type number|nil
local rightEdgeLeft = nil

--- Resolve the active HUD scale factor (design px -> window px).
---@param scale? number
---@return number
function HudLanes.scale(scale)
    if scale and scale > 0 then
        return scale
    end
    if Window and GameState and GameState.ui then
        local s = E.hudScale()
        if s > 0 then return s end
    end
    return 1
end

--- Convert design pixels (1080p HUD space) to window pixels.
---@param designPx number
---@param scale? number
---@return number
function HudLanes.toWindowPx(designPx, scale)
    return designPx * HudLanes.scale(scale)
end

--- Convert window pixels to design pixels (1080p HUD space).
---@param windowPx number
---@param scale? number
---@return number
function HudLanes.toDesignPx(windowPx, scale)
    return windowPx / HudLanes.scale(scale)
end

--- Convert a bottom-edge offset in design pixels into a window-pixel Y coordinate from the top.
---@param bottomMarginDesignPx number
---@param scale? number
---@param winH? number
---@return number
function HudLanes.fromBottomWindowY(bottomMarginDesignPx, scale, winH)
    local h = winH or (Window and Window:height()) or 1080
    return h - HudLanes.toWindowPx(bottomMarginDesignPx, scale)
end

--- Convert a window-pixel Y coordinate (from top) into a bottom-edge offset in design pixels.
---@param windowY number
---@param scale? number
---@param winH? number
---@return number
function HudLanes.toBottomDesignPx(windowY, scale, winH)
    local h = winH or (Window and Window:height()) or 1080
    return HudLanes.toDesignPx(h - windowY, scale)
end

--- Clear all lane reservations for the new frame.
function HudLanes.beginFrame()
    topCenterBottom = nil
    topRightBottom = nil
    bottomRightTop = nil
    bottomCenterLeft = nil
    bottomCenterRight = nil
    bottomLeftTop = nil
    centerRadialTop = nil
    centerRadialBottom = nil
    bottomCenterTop = nil
    rightEdgeLeft = nil
end

--- Reserve space down to `bottomY` (window pixels) in the top-center lane.
---@param bottomY number
function HudLanes.reserveTopCenter(bottomY)
    if not topCenterBottom or bottomY > topCenterBottom then
        topCenterBottom = bottomY
    end
end

--- Lowest reserved y in the top-center lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.topCenterBottom()
    return topCenterBottom
end

--- Recommended top Y (design pixels) for the next top-center panel,
--- placing it below any prior top-center reservation with `gapDesignPx` clearance.
---@param defaultDesignY number
---@param gapDesignPx? number
---@param scale? number
---@return number
function HudLanes.topCenterNextY(defaultDesignY, gapDesignPx, scale)
    if not topCenterBottom then
        return defaultDesignY
    end
    local gap = gapDesignPx or 10
    local nextY = HudLanes.toDesignPx(topCenterBottom, scale) + gap
    if nextY > defaultDesignY then
        return nextY
    end
    return defaultDesignY
end

--- Reserve space down to `bottomY` (window pixels) in the top-right lane.
---@param bottomY number
function HudLanes.reserveTopRight(bottomY)
    if not topRightBottom or bottomY > topRightBottom then
        topRightBottom = bottomY
    end
end

--- Lowest reserved y in the top-right lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.topRightBottom()
    return topRightBottom
end

--- Reserve space up to `topY` (window pixels) in the bottom-right lane.
---@param topY number
function HudLanes.reserveBottomRight(topY)
    if not bottomRightTop or topY < bottomRightTop then
        bottomRightTop = topY
    end
end

--- Highest reserved y in the bottom-right lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.bottomRightTop()
    return bottomRightTop
end

--- Recommended bottom padding (design pixels from screen bottom) for the next
--- bottom-right panel so it sits above `bottomRightTop` with `gapDesignPx` clearance.
---@param defaultBottomDesignPx number
---@param gapDesignPx? number
---@param scale? number
---@param winH? number
---@return number
function HudLanes.bottomRightNextBottom(defaultBottomDesignPx, gapDesignPx, scale, winH)
    if not bottomRightTop then return defaultBottomDesignPx end
    local above = HudLanes.toBottomDesignPx(bottomRightTop, scale, winH) + (gapDesignPx or 12)
    return math.max(defaultBottomDesignPx, above)
end

--- Available vertical height (design pixels) on the right edge starting at
--- `topDesignY`, stopping above `bottomRightTop` (or `defaultBottomMarginDesignPx`
--- from the bottom of the screen) with `gapDesignPx` clearance.
---@param topDesignY number
---@param gapDesignPx? number
---@param defaultBottomMarginDesignPx? number
---@param scale? number
---@param winH? number
---@return number
function HudLanes.rightEdgeAvailableHeight(topDesignY, gapDesignPx, defaultBottomMarginDesignPx, scale, winH)
    local s = HudLanes.scale(scale)
    local gap = gapDesignPx or 12
    local bottomMargin = defaultBottomMarginDesignPx or 28
    local limitWindowY = bottomRightTop
        and (bottomRightTop - HudLanes.toWindowPx(gap, s))
        or HudLanes.fromBottomWindowY(bottomMargin, s, winH)
    local topWindowY = HudLanes.toWindowPx(topDesignY, s)
    local avail = HudLanes.toDesignPx(limitWindowY - topWindowY, s)
    if avail < 0 then return 0 end
    return avail
end

--- Reserve horizontal bounds `[leftX, rightX]` (window pixels) for the bottom-center bar.
---@param leftX number
---@param rightX number
function HudLanes.reserveBottomCenter(leftX, rightX)
    if rightX <= leftX then return end
    if not bottomCenterLeft or leftX < bottomCenterLeft then
        bottomCenterLeft = leftX
    end
    if not bottomCenterRight or rightX > bottomCenterRight then
        bottomCenterRight = rightX
    end
end

--- Horizontal bounds `(leftX, rightX)` (window pixels) of the bottom-center bar, or `nil, nil`.
---@return number|nil, number|nil
function HudLanes.bottomCenterBounds()
    return bottomCenterLeft, bottomCenterRight
end

--- Available horizontal width (design pixels) for a bottom-left panel starting at
--- `leftMarginDesignPx`, stopping `gapDesignPx` left of the bottom-center bar.
---@param leftMarginDesignPx number
---@param gapDesignPx? number
---@param scale? number
---@param winW? number
---@return number
function HudLanes.bottomLeftMaxWidth(leftMarginDesignPx, gapDesignPx, scale, winW)
    local s = HudLanes.scale(scale)
    local w = winW or (Window and Window:width()) or 1920
    local leftPx = HudLanes.toWindowPx(leftMarginDesignPx, s)
    local gapPx = HudLanes.toWindowPx(gapDesignPx or 16, s)
    local limitPx = bottomCenterLeft and (bottomCenterLeft - gapPx) or w
    local avail = HudLanes.toDesignPx(limitPx - leftPx, s)
    if avail < 0 then return 0 end
    return avail
end

--- Reserve space up to `topY` (window pixels) in the bottom-left lane.
---@param topY number
function HudLanes.reserveBottomLeft(topY)
    if not bottomLeftTop or topY < bottomLeftTop then
        bottomLeftTop = topY
    end
end

--- Highest reserved y in the bottom-left lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.bottomLeftTop()
    return bottomLeftTop
end

--- Recommended bottom padding (design pixels from screen bottom) for the next
--- bottom-left panel so it sits above `bottomLeftTop` with `gapDesignPx` clearance.
---@param defaultBottomDesignPx number
---@param gapDesignPx? number
---@param scale? number
---@param winH? number
---@return number
function HudLanes.bottomLeftNextBottom(defaultBottomDesignPx, gapDesignPx, scale, winH)
    if not bottomLeftTop then
        return defaultBottomDesignPx
    end
    local gap = gapDesignPx or 12
    local nextBottom = HudLanes.toBottomDesignPx(bottomLeftTop, scale, winH) + gap
    if nextBottom > defaultBottomDesignPx then
        return nextBottom
    end
    return defaultBottomDesignPx
end

--- Reserve space up to `topY` (window pixels) above the center radial HUD.
---@param topY number
function HudLanes.reserveCenterRadialTop(topY)
    if not centerRadialTop or topY < centerRadialTop then
        centerRadialTop = topY
    end
end

--- Highest reserved y of the center radial HUD (window pixels), or nil if free.
---@return number|nil
function HudLanes.centerRadialTop()
    return centerRadialTop
end

--- Reserve space down to `bottomY` (window pixels) below the center radial HUD.
---@param bottomY number
function HudLanes.reserveCenterRadialBottom(bottomY)
    if not centerRadialBottom or bottomY > centerRadialBottom then
        centerRadialBottom = bottomY
    end
end

--- Lowest reserved y of the center radial HUD (window pixels), or nil if free.
---@return number|nil
function HudLanes.centerRadialBottom()
    return centerRadialBottom
end

--- Reserve space up to `topY` (window pixels) for bottom-center panels.
---@param topY number
function HudLanes.reserveBottomCenterTop(topY)
    if not bottomCenterTop or topY < bottomCenterTop then
        bottomCenterTop = topY
    end
end

--- Highest reserved y of bottom-center panels (window pixels), or nil if free.
---@return number|nil
function HudLanes.bottomCenterTop()
    return bottomCenterTop
end

--- Reserve horizontal space from `leftX` (window pixels) to the right edge of the screen.
---@param leftX number
function HudLanes.reserveRightEdge(leftX)
    if not rightEdgeLeft or leftX < rightEdgeLeft then
        rightEdgeLeft = leftX
    end
end

--- Leftmost reserved x in the right-edge lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.rightEdgeLeft()
    return rightEdgeLeft
end

--- Available horizontal width (design pixels) in the right-center lane between
--- `winW / 2 + centerClearanceDesignPx` and `rightEdgeLeft - gapDesignPx` (or
--- `winW - defaultRightMarginDesignPx` when no right-edge panel is reserved).
--- Returns `(availWidthDesignPx, leftDesignPx)`.
---@param centerClearanceDesignPx number
---@param gapDesignPx? number
---@param defaultRightMarginDesignPx? number
---@param scale? number
---@param winW? number
---@return number availWidthDesignPx, number leftDesignPx
function HudLanes.rightCenterAvailableWidth(centerClearanceDesignPx, gapDesignPx, defaultRightMarginDesignPx, scale, winW)
    local s = HudLanes.scale(scale)
    local w = winW or (Window and Window:width()) or 1920
    local gapPx = HudLanes.toWindowPx(gapDesignPx or 16, s)
    local defaultMarginPx = HudLanes.toWindowPx(defaultRightMarginDesignPx or 32, s)
    local leftPx = w * 0.5 + HudLanes.toWindowPx(centerClearanceDesignPx, s)
    local limitPx = rightEdgeLeft and (rightEdgeLeft - gapPx) or (w - defaultMarginPx)
    local avail = HudLanes.toDesignPx(limitPx - leftPx, s)
    if avail < 0 then avail = 0 end
    return avail, HudLanes.toDesignPx(leftPx, s)
end

return HudLanes

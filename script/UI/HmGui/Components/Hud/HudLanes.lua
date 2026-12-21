--- Per-frame screen-lane reservations (in window pixels) so stacked HUD
--- overlays (AckAlertsPanel, TargetSensorPanel, UIJuice) never collide.
--- Reset once per frame via `HudLanes.beginFrame()` before HUD panels draw.

---@class HudLanes
local HudLanes = {}

--- Lowest reserved y (pixels from top) in the top-center lane, or nil.
---@type number|nil
local topCenterBottom = nil

--- Highest reserved y (pixels from top) in the bottom-right lane, or nil.
---@type number|nil
local bottomRightTop = nil

--- Clear all lane reservations for the new frame.
function HudLanes.beginFrame()
    topCenterBottom = nil
    bottomRightTop = nil
end

--- Reserve space down to `bottomY` (window pixels) in the top-center lane.
---@param bottomY number
function HudLanes.reserveTopCenter(bottomY)
    if not topCenterBottom or bottomY > topCenterBottom then
        topCenterBottom = bottomY
    end
end

--- Reserve space up to `topY` (window pixels) in the bottom-right lane.
---@param topY number
function HudLanes.reserveBottomRight(topY)
    if not bottomRightTop or topY < bottomRightTop then
        bottomRightTop = topY
    end
end

--- Lowest reserved y in the top-center lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.topCenterBottom()
    return topCenterBottom
end

--- Highest reserved y in the bottom-right lane (window pixels), or nil if free.
---@return number|nil
function HudLanes.bottomRightTop()
    return bottomRightTop
end

return HudLanes

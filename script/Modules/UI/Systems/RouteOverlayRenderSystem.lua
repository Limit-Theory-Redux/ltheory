local DrawEx              = require("UI.DrawEx")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ScreenProjection    = require("Shared.Helpers.ScreenProjection")

--- RouteOverlayRenderSystem — draws an order's route (target, next waypoint, remaining path,
--- distance and ETA) through any world-to-screen mapping: the maps and the flight view share it.
---@class RouteOverlayRenderSystem
local RouteOverlayRenderSystem = {}

-- A route leg shorter than this on screen is not drawn.
local MIN_LEG_PIXELS = 5
-- What each end of a drawn leg is cut back by. The glow of a line has round ends and adds up where
-- lines meet, so uncut pieces of a curve show a bright dot at every joint.
local JOINT_TRIM_PIXELS = 0.9
-- A point projected farther than this from the origin of the screen (a point just in front of the eye)
-- is dropped, so a line never gets a coordinate that breaks the batcher.
local MAX_COORD_PIXELS = 1e5
local TARGET_CROSS_HALF = 6
local NEXT_CROSS_HALF = 4
local NEXT_DIAMOND_HALF = 7
local LABEL_GAP_PX = 2
-- The steps of the bisection that finds where a leg leaves the view (the edge to within a 1/2^N share of
-- the leg), and the samples that look for the visible part of a leg whose ends are both hidden.
local EDGE_STEPS = 30
local SPAN_SAMPLES = 16

local TARGET_COLOR = Color(1.0, 0.8, 0.3, 0.9)
local TARGET_LINE_COLOR = Color(1.0, 0.8, 0.3, 0.2)
local NEXT_COLOR = Color(0.3, 0.8, 1.0, 0.7)
local ROUTE_COLOR = Color(1.0, 1.0, 1.0, 0.6)
local FLOWN_COLOR = Color(0.45, 0.55, 0.7, 0.45)

--- The pixel of `pos` through `toScreen(ctx, pos)`, or nil when it is hidden or absurdly far.
local function project(toScreen, ctx, pos)
    local px, py = toScreen(ctx, pos)
    if not px or math.abs(px) > MAX_COORD_PIXELS or math.abs(py) > MAX_COORD_PIXELS then return nil end
    return px, py
end

local function drawCross(x, y, half, color)
    DrawEx.SimpleRect(x - half, y - 0.5, half * 2, 1, color)
    DrawEx.SimpleRect(x - 0.5, y - half, 1, half * 2, color)
end

--- Draws a line from `(fromX, fromY)` to `(toX, toY)` unless it is shorter than `MIN_LEG_PIXELS`.
--- Returns whether it drew.
local function drawLeg(fromX, fromY, toX, toY, color)
    local dx, dy = toX - fromX, toY - fromY
    local lengthSquared = dx ^ 2 + dy ^ 2
    if lengthSquared <= MIN_LEG_PIXELS ^ 2 then return false end
    local trim = JOINT_TRIM_PIXELS / math.sqrt(lengthSquared)
    local tx, ty = dx * trim, dy * trim
    DrawEx.Line(fromX + tx, fromY + ty, toX - tx, toY - ty, color)
    return true
end

---@param a Position
---@param b Position
---@param t number 0 at `a`, 1 at `b`
---@return Position
local function lerp(a, b, t)
    return Position(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
end

--- Where along `a`→`b` the projection stops showing the line: `a` (at `t` 0) is shown, `b` (at 1) is not.
--- Returns the last shown point's pixel.
local function edgeOfView(toScreen, ctx, a, b, ax, ay)
    local lo, hi = 0, 1
    local x, y = ax, ay
    for _ = 1, EDGE_STEPS do
        local mid = (lo + hi) * 0.5
        local mx, my = project(toScreen, ctx, lerp(a, b, mid))
        if mx then lo, x, y = mid, mx, my else hi = mid end
    end
    return x, y, lo
end

--- The part of the world segment `a`→`b` that the mapping shows, as pixels `x1, y1, x2, y2` from the
--- end nearer `a`, or nil when none shows. A point the mapping hides (behind the eye, or absurdly far
--- on the screen) cuts the line there, so a leg with a hidden end still shows its visible part: the
--- ship may be behind the camera while the route near the target is in front of it. The edge is found
--- by bisection along the segment, so any mapping works. A segment with both ends hidden is looked
--- at in `SPAN_SAMPLES` steps; a visible part shorter than a step of them is not found.
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
---@param a Position
---@param b Position
---@return number|nil x1
---@return number|nil y1
---@return number|nil x2
---@return number|nil y2
function RouteOverlayRenderSystem.visibleSpan(toScreen, ctx, a, b)
    local ax, ay = project(toScreen, ctx, a)
    local bx, by = project(toScreen, ctx, b)
    if ax and bx then return ax, ay, bx, by end
    if ax then
        local x, y = edgeOfView(toScreen, ctx, a, b, ax, ay)
        return ax, ay, x, y
    end
    if bx then
        local x, y = edgeOfView(toScreen, ctx, b, a, bx, by)
        return x, y, bx, by
    end
    -- Both hidden: the first and the last sample that shows bound the visible part.
    local first, last
    for i = 1, SPAN_SAMPLES - 1 do
        local x, y = project(toScreen, ctx, lerp(a, b, i / SPAN_SAMPLES))
        if x then
            first = first or { i, x, y }
            last = { i, x, y }
        end
    end
    if not first then return nil end
    local pa, pb = lerp(a, b, first[1] / SPAN_SAMPLES), lerp(a, b, last[1] / SPAN_SAMPLES)
    local x1, y1 = edgeOfView(toScreen, ctx, pa, a, first[2], first[3])
    local x2, y2 = edgeOfView(toScreen, ctx, pb, b, last[2], last[3])
    return x1, y1, x2, y2
end

--- Draws the part of the world segment `a`→`b` that shows, unless it is shorter than `MIN_LEG_PIXELS`.
--- Returns it as `{ x1, y1, x2, y2 }` when it drew.
local function drawSegment(toScreen, ctx, a, b, color)
    local x1, y1, x2, y2 = RouteOverlayRenderSystem.visibleSpan(toScreen, ctx, a, b)
    if x1 and drawLeg(x1, y1, x2, y2, color) then return { x1, y1, x2, y2 } end
    return nil
end

--- Draws a polyline through `points`, from `start` when it is given. A point too close on screen to
--- draw a leg to is joined to the next one, so that a curve of short pieces shows whole. Returns the
--- first leg drawn (`{ x1, y1, x2, y2 }`) or nil.
local function drawPolyline(points, toScreen, ctx, start, color)
    local previous, firstLeg = start, nil
    for _, point in ipairs(points) do
        if not previous then
            previous = point
        else
            local x1, y1, x2, y2 = RouteOverlayRenderSystem.visibleSpan(toScreen, ctx, previous, point)
            if not x1 then
                previous = point
            elseif drawLeg(x1, y1, x2, y2, color) then
                firstLeg = firstLeg or { x1, y1, x2, y2 }
                previous = point
            end
        end
    end
    return firstLeg
end

--- Draws the legs the ship has already flown under its plan, up to the ship.
local function drawFlown(flown, toScreen, ctx, shipPos)
    drawPolyline(flown, toScreen, ctx, nil, FLOWN_COLOR)
    local last = flown[#flown]
    if last then drawSegment(toScreen, ctx, last, shipPos, FLOWN_COLOR) end
end

--- Draws the passed legs and the remaining route from the ship, along `overlay.line` when the
--- overlay has one. Returns the first remaining leg as `drawPolyline` does.
local function drawLegs(overlay, toScreen, ctx)
    if overlay.flown then drawFlown(overlay.flown, toScreen, ctx, overlay.shipPos) end
    return drawPolyline(overlay.line or overlay.route, toScreen, ctx, overlay.shipPos, overlay.color or ROUTE_COLOR)
end

--- Draws only the passed legs and the remaining route of `overlay` (the fields of `draw`; `target`,
--- `progress` and `planning` are not read), for a map that shows many ships' routes. `overlay.color`
--- (a `Color`) draws the remaining route in it. `toScreen` and `ctx` are as in `draw`.
---@param overlay table
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
function RouteOverlayRenderSystem:drawRoute(overlay, toScreen, ctx)
    local route = overlay.route
    if not (route and #route > 0 and overlay.shipPos) then return end
    drawLegs(overlay, toScreen, ctx)
end

--- Narrows the span `t0`..`t1` of a line to where `from + delta * t` lies in `0`..`size`.
local function clipAxis(from, delta, size, t0, t1)
    if delta == 0 then
        if from < 0 or from > size then return 1, 0 end
        return t0, t1
    end
    local a, b = -from / delta, (size - from) / delta
    return math.max(t0, math.min(a, b)), math.min(t1, math.max(a, b))
end

--- The point of a leg `{ x1, y1, x2, y2 }` the distance label sits at: the middle of its part inside a
--- `w` by `h` screen, or of the whole leg when none of it is inside.
---@param leg number[]
---@param w number
---@param h number
---@return number x
---@return number y
function RouteOverlayRenderSystem.labelPoint(leg, w, h)
    local x1, y1 = leg[1], leg[2]
    local dx, dy = leg[3] - x1, leg[4] - y1
    local t0, t1 = clipAxis(x1, dx, w, 0, 1)
    t0, t1 = clipAxis(y1, dy, h, t0, t1)
    local t = t0 <= t1 and (t0 + t1) * 0.5 or 0.5
    return x1 + dx * t, y1 + dy * t
end

--- Draws the overlay.
--- `overlay` is `{ shipPos, targetPos, route, line, flown, progress, planning, color }` (`Position`s,
--- the corners from `Nav.route`, the line drawn from `Nav.routeLine`, the passed legs from
--- `Nav.routeFlownLine`, the order's `OrderProgressComponent`, a `Color` for the remaining route); any
--- of them may be nil. `toScreen(ctx, pos)` returns the pixel of a
--- position, or nil when it can't be shown.
---@param overlay table
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
function RouteOverlayRenderSystem:draw(overlay, toScreen, ctx)
    local route = overlay.route

    local targetX, targetY
    if overlay.targetPos then
        targetX, targetY = project(toScreen, ctx, overlay.targetPos)
        if targetX then
            drawCross(targetX, targetY, TARGET_CROSS_HALF, TARGET_COLOR)
            -- Under the cross: beside it is where a map puts the target's own name.
            DrawEx.TextAlpha('Unageo-Medium', "TARGET", 9,
                targetX - 40, targetY + TARGET_CROSS_HALF + LABEL_GAP_PX, 80, 12, 1.0, 0.8, 0.3, 0.9, 0.5, 0.0)
        end
    end

    -- The next waypoint, when it is not the goal itself
    if route and #route >= 2 then
        local nextX, nextY = project(toScreen, ctx, route[1])
        if nextX then
            drawCross(nextX, nextY, NEXT_CROSS_HALF, NEXT_COLOR)
            DrawEx.TextAlpha('Unageo-Medium', "NEXT", 8,
                nextX + NEXT_CROSS_HALF + LABEL_GAP_PX, nextY - 5, 80, 10, 0.3, 0.8, 1.0, 0.7, 0.0, 0.5)
        end
    end

    if not (route and #route > 0 and overlay.shipPos) then return end

    -- Dim line: ship to the actual target
    if overlay.targetPos then drawSegment(toScreen, ctx, overlay.shipPos, overlay.targetPos, TARGET_LINE_COLOR) end

    local firstLeg = drawLegs(overlay, toScreen, ctx)

    -- The distance from the ship to the target and the order's ETA, on the first leg
    local progress = overlay.progress
    if firstLeg and progress and overlay.targetPos then
        local timeStr = overlay.planning and "PLANNING"
            or ("ETA " .. UniverseScaleConfig:formatDuration(progress.eta))
        local labelX, labelY = RouteOverlayRenderSystem.labelPoint(firstLeg, Window:width(), Window:height())
        DrawEx.TextAlpha('Unageo-Medium',
            UniverseScaleConfig:formatDistance(overlay.shipPos:distance(overlay.targetPos)) .. " | " .. timeStr, 10,
            labelX - 60, labelY - 14, 200, 12,
            1.0, 1.0, 1.0, 0.8, 0.5, 0.5)
    end
end

--- Draws a diamond and "NEXT <distance>" at `pos` in the flight view, through the projector. Draws nothing
--- when the point is behind the eye or outside the viewport (no edge arrow).
---@param projector ScreenProjector
---@param pos Position the next waypoint
---@param shipPos Position the distance is measured from
function RouteOverlayRenderSystem:drawNextMarker(projector, pos, shipPos)
    local px, py = ScreenProjection.toScreen(projector, pos)
    if not px or not ScreenProjection.inViewport(projector, px, py) then return end

    local h = NEXT_DIAMOND_HALF
    DrawEx.SimpleTri(px, py - h, px + h, py, px, py + h, NEXT_COLOR)
    DrawEx.SimpleTri(px, py - h, px, py + h, px - h, py, NEXT_COLOR)
    DrawEx.TextAlpha('Unageo-Medium', "NEXT " .. UniverseScaleConfig:formatDistance(pos:distance(shipPos)), 10,
        px + h + LABEL_GAP_PX, py - 6, 160, 12, 0.3, 0.8, 1.0, 0.9, 0.0, 0.5)
end

return RouteOverlayRenderSystem

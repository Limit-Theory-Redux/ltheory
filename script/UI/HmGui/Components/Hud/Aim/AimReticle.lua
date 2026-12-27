-- The aiming reticle (the `aim` HUD feed, PlayerAim): what the player aims with in flight. Every
-- mark is a thin white line over a faint dark one, so it reads over a bright planet as over space;
-- a mark's state shows in its shape and how bright it is, not in its colour.
--
-- - The flight's cursor: four short ticks round a gap and a dot, where the mouse steers and aims;
--   the ticks close in while the trigger is held. In the chase view a faint dashed ring round the
--   screen's middle marks where it doesn't turn the ship, and a faint line runs to it from there.
-- - The nose: a small dot where the ship points; all there is while the cursor is free of the
--   steering (`FlightPointer`).
-- - The assist cone: a faint dotted ring round the cursor as wide as the Aim Assist's cone (none
--   while the assist is off).
-- - The gun pip: a small open cross where the guns point now, converged; it trails the cursor while
--   the turrets turn, and stays inside their arcs.
-- - The target: corner brackets round it with its name, its distance and its shield and hull, bright
--   when picked, dimmer and shorter when the assist found it. Off screen, an arrow at the edge.
-- - The leads: where to put the cursor for each kind of weapon's shot to meet the target, on a dotted
--   line from it: a
--   diamond (a circle for missiles), dotted out of range, with a dot in it while the assist pulls
--   the guns to it.
-- - A missile launcher's lock: an arc closing round the target, a full ring and LOCK once locked.
-- - The mining laser while it fires by hand: a small ring where it points, within its reach, dotted
--   until it cuts, with a big dot in it while it is on a vein.
--
-- Positions come from the world through the active camera (`ScreenProjection`); the painter
-- (`HudPainter`) draws at 1080p sizes.

local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

local WHITE = { 1, 1, 1 }
local SHADOW = { 0, 0, 0 }
-- How dark the line under each mark is, and how much wider.
local SHADOW_ALPHA, SHADOW_WIDTH = 0.35, 1.6

local AimReticle = {}

-- Sizes in 1080p pixels.
local CURSOR = { gap = 4, tick = 6, firingGap = 2.5, dot = 1.1, line = 18 }
local NOSE = { dot = 1.6, ring = 3.2 }
local PIP = { arm = 4, hole = 2 }
local BRACKET = { min = 22, arm = 9, assistedArm = 5 }
local LEAD = { size = 5.5 }
local EDGE_MARGIN = 56

-- The four ways out from a point, and a box's corners
local WAYS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local CORNERS = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }
-- Dashes, in pixels: on and off
local ZONE_DASH, OUT_DASH, CONE_DASH = { 3, 5 }, { 2, 3 }, { 1, 6 }

local projector = {}

--- Window pixels of a world point, or nil behind the eye.
local function screen(pos)
    if not pos then return nil end
    return ScreenProjection.toScreen(projector, pos)
end

--- A distance as the player reads it: metres under 10 km, else kilometres.
local function distanceText(units)
    local metres = units / UniverseScaleConfig.globalScale
    if metres < 10000 then return string.format("%d m", math.floor(metres + 0.5)) end
    return string.format("%.1f km", metres / 1000)
end

--- A thin white stroke over a faint dark one.
local function stroke(p, alpha, width, x0, y0, x1, y1, dash)
    p.line(SHADOW, SHADOW_ALPHA * alpha, width + SHADOW_WIDTH, x0, y0, x1, y1, "line", 0, dash)
    p.line(WHITE, alpha, width, x0, y0, x1, y1, "line", 0, dash)
end

--- A thin white ring (or arc) over a faint dark one.
local function ring(p, alpha, width, x, y, r, start, sweep, dash)
    p.arc(SHADOW, SHADOW_ALPHA * alpha, width + SHADOW_WIDTH, x, y, r, start or 0, sweep or 360, "line", dash)
    p.arc(WHITE, alpha, width, x, y, r, start or 0, sweep or 360, "line", dash)
end

--- A white dot over a faint dark one.
local function dot(p, alpha, x, y, r)
    p.round("circle", SHADOW, SHADOW_ALPHA * alpha, x, y, r + 0.8)
    p.round("circle", WHITE, alpha, x, y, r)
end

--- The flight's cursor: four ticks round a gap and a dot, and in the chase view the dead zone.
local function drawCursor(p, marker, s, alpha, firing)
    local x, y = marker.x / s, marker.y / s
    local W, H = projector.w / s, projector.h / s
    if marker.kind == "cursor" and marker.deadZone > 0 then
        p.arc(WHITE, 0.14 * alpha, 1, W / 2, H / 2, marker.deadZone / s, 0, 360, "line", ZONE_DASH)
    end
    local dx, dy = x - W / 2, y - H / 2
    local d = math.sqrt(dx * dx + dy * dy)
    if d > CURSOR.line then
        local ux, uy = dx / d, dy / d
        p.line(WHITE, 0.14 * alpha, 1, W / 2 + ux * 6, H / 2 + uy * 6, x - ux * CURSOR.line, y - uy * CURSOR.line)
    end
    local gap = firing and CURSOR.firingGap or CURSOR.gap
    for _, k in ipairs(WAYS) do
        stroke(p, 0.92 * alpha, 1.2, x + k[1] * gap, y + k[2] * gap,
            x + k[1] * (gap + CURSOR.tick), y + k[2] * (gap + CURSOR.tick))
    end
    dot(p, alpha, x, y, CURSOR.dot)
    return x, y
end

--- The nose: a dot in a faint ring where the ship faces.
local function drawNose(p, nose, s, alpha, free)
    local f = nose.forward
    local far = 1e5
    local px, py = screen(Position(nose.position.x + f.x * far, nose.position.y + f.y * far,
        nose.position.z + f.z * far))
    if not px then return end
    local x, y = px / s, py / s
    dot(p, (free and 0.9 or 0.6) * alpha, x, y, NOSE.dot)
    if free then ring(p, 0.5 * alpha, 1, x, y, NOSE.ring + 1.5) end
end

--- How many 1080p pixels an angle off the view's axis spans, near the middle of the screen.
local function pixelsOf(angle, s)
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    return math.tan(angle) / tanHalf * projector.h * 0.5 / s
end

--- Corner brackets round x, y, `half` across, the target's name, distance and bars under them:
--- bright with long arms when picked, dimmer with short ones when the assist found it.
local function drawTarget(p, target, x, y, half, alpha)
    local picked = target.picked
    local a = (picked and 0.95 or 0.6) * alpha
    local arm = picked and BRACKET.arm or BRACKET.assistedArm
    for _, k in ipairs(CORNERS) do
        local cx, cy = x + k[1] * half, y + k[2] * half
        stroke(p, a, 1.2, cx, cy - k[2] * arm, cx, cy)
        stroke(p, a, 1.2, cx, cy, cx - k[1] * arm, cy)
    end
    local label = target.name or "Contact"
    p.text(label:upper(), x + half + 6, y - half + 9, 11, WHITE, a, "left")
    p.text(distanceText(target.distance), x + half + 6, y - half + 23, 10, WHITE, 0.7 * a, "left")
    -- Shield and hull, as two thin bars under the brackets: the shield's the fainter.
    local bw = 2 * half
    local by = y + half + 6
    for i, part in ipairs({ { target.shield, 0.55 }, { target.hull, 0.95 } }) do
        local value = part[1]
        if value then
            local yy = by + (i - 1) * 4
            p.rect(SHADOW, SHADOW_ALPHA * alpha, x - half, yy - 0.5, bw, 3)
            p.rect(WHITE, 0.2 * alpha, x - half, yy, bw, 2)
            p.rect(WHITE, part[2] * alpha, x - half, yy, bw * math.max(0, math.min(1, value)), 2)
        end
    end
end

--- A lead at x, y: a diamond (a circle for missiles), dotted out of range, a dot in it while the
--- assist pulls the guns to it.
local function drawLead(p, lead, x, y, alpha, primary)
    local z = LEAD.size * (primary and 1 or 0.7)
    local dash = not lead.inRange and OUT_DASH or nil
    local a = (primary and 0.9 or 0.65) * alpha
    if lead.kind == "missile" then
        ring(p, a, 1.1, x, y, z * 0.85, 0, 360, dash)
    else
        stroke(p, a, 1.1, x, y - z, x + z, y, dash)
        stroke(p, a, 1.1, x + z, y, x, y + z, dash)
        stroke(p, a, 1.1, x, y + z, x - z, y, dash)
        stroke(p, a, 1.1, x - z, y, x, y - z, dash)
    end
    if lead.weight > 0.05 and lead.inRange then dot(p, a * lead.weight, x, y, 1.4) end
end

--- The arrow toward a target off screen, at the screen's edge.
local function drawEdgeArrow(p, target, s, alpha)
    local ex, ey, angle = ScreenProjection.edgeOf(projector, target.position, EDGE_MARGIN)
    local x, y = ex / s, ey / s
    local ux, uy = math.cos(angle), math.sin(angle)
    local vx, vy = -uy, ux
    local a = (target.picked and 0.95 or 0.6) * alpha
    stroke(p, a, 1.3, x - ux * 4 + vx * 7, y - uy * 4 + vy * 7, x + ux * 8, y + uy * 8)
    stroke(p, a, 1.3, x + ux * 8, y + uy * 8, x - ux * 4 - vx * 7, y - uy * 4 - vy * 7)
    p.text(distanceText(target.distance), x - ux * 20, y - uy * 20 + 4, 10, WHITE, 0.8 * a, "center")
end

--- Draws the reticle from the `aim` feed with painter `p` at `s` window pixels per 1080p pixel.
---@param p table HudPainter
---@param aim HudAimFeed
---@param s number
---@param alpha number
---@param options table { cone: boolean }
function AimReticle.render(p, aim, s, alpha, options)
    ScreenProjection.active(projector)
    p.anchor(0, 0)

    if aim.marker or aim.free then drawNose(p, aim.nose, s, alpha, aim.free) end

    -- The mining laser's point, within its reach.
    if aim.mining then
        local d, n = aim.mining.direction, aim.nose.position
        local reach = aim.mining.reach
        local mx, my = screen(Position(n.x + d.x * reach, n.y + d.y * reach, n.z + d.z * reach))
        if mx then
            local lasing = aim.mining.lasing
            ring(p, (lasing and 0.95 or 0.6) * alpha, 1.1, mx / s, my / s, 7, 0, 360, not lasing and OUT_DASH or nil)
            dot(p, alpha, mx / s, my / s, aim.mining.onVein and 3.4 or 1.2)
        end
    end

    local target = aim.target
    if target then
        local tx, ty = screen(target.position)
        local onScreen = tx and ScreenProjection.inViewport(projector, tx, ty, -EDGE_MARGIN)
        if onScreen then
            local x, y = tx / s, ty / s
            local radius = target.radius and target.distance > 0
                and pixelsOf(math.atan(target.radius / target.distance), s) or 0
            local half = math.max(BRACKET.min, radius * 1.15)
            drawTarget(p, target, x, y, half, alpha)
            -- The leads, each on a line from the target; the first is the main weapon's.
            for i = #aim.leads, 1, -1 do
                local lead = aim.leads[i]
                local lx, ly = screen(lead.point)
                if lx then
                    lx, ly = lx / s, ly / s
                    if (lx - x) ^ 2 + (ly - y) ^ 2 > 16 then
                        p.line(WHITE, 0.3 * alpha, 1, x, y, lx, ly, "line", 0, OUT_DASH)
                    end
                    drawLead(p, lead, lx, ly, alpha, i == 1)
                end
            end
            if aim.lock then
                local lr = half + 9
                if aim.lock.locked then
                    ring(p, alpha, 1.4, x, y, lr)
                    p.text("LOCK", x, y - lr - 5, 10, WHITE, alpha, "center")
                elseif aim.lock.progress > 0 then
                    ring(p, 0.75 * alpha, 1.2, x, y, lr, 0, 360 * aim.lock.progress)
                end
            end
        else
            drawEdgeArrow(p, target, s, alpha)
        end
    end

    -- The gun pip: where the guns point now, brighter while firing.
    if aim.armed and aim.guns and aim.marker then
        local gx, gy = screen(aim.guns)
        if gx then
            gx, gy = gx / s, gy / s
            local a = (aim.firing and 0.95 or 0.7) * alpha
            for _, k in ipairs(WAYS) do
                stroke(p, a, 1.1, gx + k[1] * PIP.hole, gy + k[2] * PIP.hole,
                    gx + k[1] * (PIP.hole + PIP.arm), gy + k[2] * (PIP.hole + PIP.arm))
            end
        end
    end

    if aim.marker then
        local cx, cy = drawCursor(p, aim.marker, s, alpha, aim.firing)
        if options.cone and aim.armed and aim.strength > 0 and aim.cone > 0 then
            local r = pixelsOf(aim.cone, s)
            if r > CURSOR.gap + CURSOR.tick + 10 then
                p.arc(WHITE, (0.08 + 0.14 * aim.strength) * alpha, 1, cx, cy, r, 0, 360, "line", CONE_DASH)
            end
        end
    end
end

return AimReticle

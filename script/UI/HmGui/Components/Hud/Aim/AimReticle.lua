-- The aiming reticle (the `aim` HUD feed, PlayerAim): what the player aims with in flight.
--
-- - The flight's cursor: a ring broken in four, with a dot, where the mouse steers and aims. In the
--   chase view a faint dashed ring round the screen's middle marks where it doesn't turn the ship,
--   and a faint line runs to it from there. Under the travel drive it marks the drive's aim target.
-- - The nose: a small caret where the ship points.
-- - The assist cone: a faint ring round the cursor as wide as the Aim Assist's cone (none while the
--   assist is off).
-- - The gun pip: a small cross where the guns point now, converged; it trails the cursor while the
--   turrets turn, and stays inside their arcs.
-- - The target: corner brackets round it with its name, its distance and its shield and hull, white
--   when picked, amber when the assist found it. Off screen, an arrow at the screen's edge.
-- - The leads: a diamond where each kind of weapon's shot meets the target, on a line from it. It is
--   filled while the assist pulls the guns to it, hollow out of range.
-- - A missile launcher's lock: an arc closing round the target, a full ring and LOCK once locked.
-- - The mining laser while it fires by hand: a small ring where it points, within its reach.
--
-- Positions come from the world through the active camera (`ScreenProjection`); the painter
-- (`HudPainter`) draws at 1080p sizes.

local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

local STYLE = Style.STYLE
local AMBER = { 1.0, 0.72, 0.25 }

local AimReticle = {}

-- Sizes in 1080p pixels.
local CURSOR = { ring = 11, gap = 26, tick = 7, dot = 1.6 }
local NOSE = { half = 7, drop = 5 }
local PIP = { arm = 5, hole = 1.8 }
local BRACKET = { min = 22, arm = 9 }
local LEAD = { size = 6.5 }
local EDGE_MARGIN = 56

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

--- The flight's cursor: a ring broken into four arcs, a dot, and in the chase view the dead zone.
local function drawCursor(p, marker, s, alpha, firing, c)
    local x, y = marker.x / s, marker.y / s
    local W, H = projector.w / s, projector.h / s
    if marker.kind == "cursor" and marker.deadZone > 0 then
        p.arc(STYLE.hud, 0.22 * alpha, 1, W / 2, H / 2, marker.deadZone / s, 0, 360, "line", { 3, 5 })
    end
    local dx, dy = x - W / 2, y - H / 2
    local d = math.sqrt(dx * dx + dy * dy)
    if d > CURSOR.gap then
        local ux, uy = dx / d, dy / d
        p.line(STYLE.hud, 0.2 * alpha, 1, W / 2 + ux * 6, H / 2 + uy * 6, x - ux * CURSOR.gap, y - uy * CURSOR.gap)
    end
    local r = CURSOR.ring * (firing and 0.86 or 1)
    for i = 0, 3 do
        p.arc(c, 0.95 * alpha, 1.4, x, y, r, 45 + i * 90 - 32, 64, "neon")
    end
    for i = 0, 3 do
        local a = math.rad(i * 90)
        local ux, uy = math.sin(a), -math.cos(a)
        p.line(c, 0.8 * alpha, 1.2, x + ux * (r + 3), y + uy * (r + 3), x + ux * (r + 3 + CURSOR.tick),
            y + uy * (r + 3 + CURSOR.tick))
    end
    p.round("circle", c, alpha, x, y, CURSOR.dot)
    return x, y
end

--- The nose: a caret below the point the ship faces.
local function drawNose(p, nose, s, alpha)
    local f = nose.forward
    local far = 1e5
    local px, py = screen(Position(nose.position.x + f.x * far, nose.position.y + f.y * far,
        nose.position.z + f.z * far))
    if not px then return end
    local x, y = px / s, py / s
    p.polyline(STYLE.pale, 0.55 * alpha, 1.2, { { x - NOSE.half, y + NOSE.drop }, { x, y },
        { x + NOSE.half, y + NOSE.drop } })
end

--- How many 1080p pixels an angle off the view's axis spans, near the middle of the screen.
local function pixelsOf(angle, s)
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    return math.tan(angle) / tanHalf * projector.h * 0.5 / s
end

--- Corner brackets round x, y, `half` across, the target's name, distance and bars under them.
local function drawTarget(p, target, x, y, half, c, alpha)
    for _, k in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local cx, cy = x + k[1] * half, y + k[2] * half
        p.polyline(c, alpha, 1.4, { { cx, cy - k[2] * BRACKET.arm }, { cx, cy }, { cx - k[1] * BRACKET.arm, cy } },
            "neon")
    end
    local label = target.name or "Contact"
    p.text(label:upper(), x + half + 6, y - half + 9, 11, c, 0.95 * alpha, "left")
    p.text(distanceText(target.distance), x + half + 6, y - half + 23, 10, STYLE.pale, 0.85 * alpha, "left")
    -- Shield and hull, as two thin bars under the brackets.
    local bw = 2 * half
    local by = y + half + 6
    for i, part in ipairs({ { target.shield, STYLE.cyan }, { target.hull, c } }) do
        local value = part[1]
        if value then
            local yy = by + (i - 1) * 4
            p.rect(STYLE.hud, 0.25 * alpha, x - half, yy, bw, 2)
            p.rect(part[2], 0.9 * alpha, x - half, yy, bw * math.max(0, math.min(1, value)), 2)
        end
    end
end

--- A lead diamond at x, y: filled while the assist pulls the guns to it, hollow out of range.
local function drawLead(p, lead, x, y, c, alpha, primary)
    local z = LEAD.size * (primary and 1 or 0.7)
    local pts = { { x, y - z }, { x + z, y }, { x, y + z }, { x - z, y }, { x, y - z } }
    local dash = not lead.inRange and { 2, 3 } or nil
    p.polyline(c, alpha, 1.3, pts, "neon", dash)
    if lead.weight > 0.05 and lead.inRange then
        p.triangle(c, 0.5 * alpha * lead.weight, x, y - z * 0.6, x + z * 0.6, y, x - z * 0.6, y)
        p.triangle(c, 0.5 * alpha * lead.weight, x, y + z * 0.6, x + z * 0.6, y, x - z * 0.6, y)
    end
end

--- The arrow toward a target off screen, at the screen's edge.
local function drawEdgeArrow(p, target, s, c, alpha)
    local ex, ey, angle = ScreenProjection.edgeOf(projector, target.position, EDGE_MARGIN)
    local x, y = ex / s, ey / s
    local ux, uy = math.cos(angle), math.sin(angle)
    local vx, vy = -uy, ux
    p.triangle(c, alpha, x + ux * 10, y + uy * 10, x - ux * 4 + vx * 7, y - uy * 4 + vy * 7,
        x - ux * 4 - vx * 7, y - uy * 4 - vy * 7)
    p.text(distanceText(target.distance), x - ux * 20, y - uy * 20 + 4, 10, c, 0.9 * alpha, "center")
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
    local hostile = STYLE.standing.hostile
    local c = STYLE.cyan

    if aim.marker then drawNose(p, aim.nose, s, alpha) end

    -- The mining laser's point, within its reach.
    if aim.mining then
        local d, n = aim.mining.direction, aim.nose.position
        local reach = aim.mining.reach
        local mx, my = screen(Position(n.x + d.x * reach, n.y + d.y * reach, n.z + d.z * reach))
        if mx then
            local mc = aim.mining.lasing and AMBER or STYLE.pale
            p.arc(mc, 0.9 * alpha, 1.2, mx / s, my / s, 7, 0, 360, "neon", { 2, 3 })
            p.round("circle", mc, alpha, mx / s, my / s, 1.5)
        end
    end

    local target = aim.target
    if target then
        local tc = target.picked and STYLE.white or AMBER
        local tx, ty = screen(target.position)
        local onScreen = tx and ScreenProjection.inViewport(projector, tx, ty, -EDGE_MARGIN)
        if onScreen then
            local x, y = tx / s, ty / s
            local radius = target.radius and target.distance > 0
                and pixelsOf(math.atan(target.radius / target.distance), s) or 0
            local half = math.max(BRACKET.min, radius * 1.15)
            drawTarget(p, target, x, y, half, tc, alpha)
            -- The leads, each on a line from the target; the first is the main weapon's.
            for i = #aim.leads, 1, -1 do
                local lead = aim.leads[i]
                local lx, ly = screen(lead.point)
                if lx then
                    lx, ly = lx / s, ly / s
                    local lc = lead.kind == "missile" and AMBER or hostile
                    if (lx - x) ^ 2 + (ly - y) ^ 2 > 16 then p.line(lc, 0.35 * alpha, 1, x, y, lx, ly, "line", 0, { 2, 3 }) end
                    drawLead(p, lead, lx, ly, lc, alpha, i == 1)
                end
            end
            if aim.lock then
                local lr = half + 9
                if aim.lock.locked then
                    p.arc(AMBER, alpha, 1.6, x, y, lr, 0, 360, "neon")
                    p.text("LOCK", x, y - lr - 5, 10, AMBER, alpha, "center")
                elseif aim.lock.progress > 0 then
                    p.arc(AMBER, 0.8 * alpha, 1.4, x, y, lr, 0, 360 * aim.lock.progress, "neon")
                end
            end
        else
            drawEdgeArrow(p, target, s, tc, alpha)
        end
    end

    -- The gun pip: where the guns point now.
    if aim.armed and aim.guns and aim.marker then
        local gx, gy = screen(aim.guns)
        if gx then
            gx, gy = gx / s, gy / s
            local gc = aim.firing and STYLE.core or STYLE.white
            for _, k in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                p.line(gc, 0.85 * alpha, 1.3, gx + k[1] * PIP.hole, gy + k[2] * PIP.hole,
                    gx + k[1] * (PIP.hole + PIP.arm), gy + k[2] * (PIP.hole + PIP.arm))
            end
        end
    end

    if aim.marker then
        local cx, cy = drawCursor(p, aim.marker, s, alpha, aim.firing, c)
        if options.cone and aim.armed and aim.strength > 0 and aim.cone > 0 then
            local r = pixelsOf(aim.cone, s)
            if r > CURSOR.ring + 10 then
                p.arc(STYLE.hud, (0.12 + 0.18 * aim.strength) * alpha, 1, cx, cy, r, 0, 360, "line", { 2, 6 })
            end
        end
    end
end

return AimReticle

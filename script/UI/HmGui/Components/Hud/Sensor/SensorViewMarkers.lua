-- In the view: each contact's icon where it is on the screen, the target in
-- brackets with its distance (and its name once it's identified). Off screen:
-- the screen's edge glows toward unknown and hostile contacts, a chevron with
-- its icon points to each classed contact, and a white arrow with its
-- distance to the target.

local SensorText = require("Modules.Sensors.SensorText")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local clamp = Style.clamp
local contactColor, iconName, ghostAlpha = Style.contactColor, Style.iconName, Style.ghostAlpha

-- In the view: icons; none once the object itself is this big on screen
-- (1080p pixels, radius); on screen means this far inside the window's edge
local MARKER_ICON, MARKER_BLOB, MARKER_MAX_SIZE, ON_SCREEN_MARGIN = 18, 12, 24, 20
local BRACKET = { half = 30, arm = 10 }
-- Off screen: the edge glow's length along the edge (each way) and its
-- strength toward an unknown and a hostile contact, and how far inside the
-- edge the edge markers and the target arrow sit
local EDGE = { glow = 160, unknown = 0.45, hostile = 0.7, marker = 34, arrow = 64, icon = 14 }

local SensorViewMarkers = {}

--- Draws the layers `ctx.layers` names (`markers`: contacts in the view, `brackets`:
--- the target's brackets, `glow`: the edge glow, `edges`: the edge markers and the
--- arrow to the target) for `ctx`: the frame's picture, painter, scale, window size
--- and clock. Placed in window pixels: they follow what they mark.
function SensorViewMarkers.render(ctx)
    local P, picture, targetObject = ctx.painter, ctx.picture, ctx.targetObject
    local style, clock, W, H, s = ctx.style, ctx.clock, ctx.W, ctx.H, ctx.s
    local line, polyline, blob, text, mapIcon = P.line, P.polyline, P.blob, P.text, P.mapIcon
    local function anchorWindow() P.anchor(0, 0) end
    local layers = ctx.layers

    ------------------------------------------------------------------
    -- Your view: each contact's icon where it is on the screen, the
    -- target in brackets. Off screen: the edge glows toward unknown and
    -- hostile contacts, a chevron with its icon points to each classed
    -- one, a white arrow to the target. Planets and stars need none.
    do
        local cam = CameraManager:getActiveCameraEntity()
        local camTransform = cam and cam:get(PhysicsComponents.Transform)
        if camTransform then
            anchorWindow() -- places below are window pixels / s
            local camPos = camTransform:getPos()
            local rot = CameraManager:getViewRot()
            local fwd, rgt, upv = rot:getForward(), rot:getRight(), rot:getUp()
            local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
            local G = UniverseScaleConfig.globalScale
            local cx, cy = W / 2 / s, H / 2 / s

            --- Toward a place on the screen from its middle: out to its
            --- projection, or (behind you) the side it is on; straight
            --- down when it's dead behind. The point `inset` inside the
            --- window's edge in that direction, and the direction.
            local function edgePoint(px, py, depth, side, lift, inset)
                local ux, uy
                if depth > 0 then ux, uy = px - cx, py - cy else ux, uy = side, -lift end
                local len = math.sqrt(ux * ux + uy * uy)
                if len < 1e-9 then ux, uy, len = 0, 1, 1 end
                ux, uy = ux / len, uy / len
                local t = math.min((cx - inset) / math.max(1e-9, math.abs(ux)),
                    (cy - inset) / math.max(1e-9, math.abs(uy)))
                return cx + ux * t, cy + uy * t, ux, uy
            end

            --- The edge's glow toward x, y on it: a lit line along the
            --- edge, brightest at x, y and gone EDGE.glow away each way,
            --- with a halo into the screen. It is one stroke faded along
            --- its length: strokes laid end to end would add up their halos.
            local function edgeGlow(x, y, c, strength)
                local x0, y0, x1, y1, centre
                if math.abs(x - cx) > cx - 2 then -- on the left or right edge
                    x0 = x < cx and 1.5 or 2 * cx - 1.5
                    x1 = x0
                    y0, y1 = clamp(y - EDGE.glow, 0, 2 * cy), clamp(y + EDGE.glow, 0, 2 * cy)
                    centre = y - y0
                else
                    y0 = y < cy and 1.5 or 2 * cy - 1.5
                    y1 = y0
                    x0, x1 = clamp(x - EDGE.glow, 0, 2 * cx), clamp(x + EDGE.glow, 0, 2 * cx)
                    centre = x - x0
                end
                line(c, strength, 3, x0, y0, x1, y1, "cue")
                Gui:setStrokeFade(centre * s, 0, EDGE.glow * s) -- the stroke `line` just drew
            end

            local offScreen = {} -- drawn after the glows, over them
            for _, c in ipairs(picture.objects) do
                local o, r = c.object, c.reading
                local isTarget = o == targetObject
                -- sensed (a lost one only as the target's ghost); planets and stars only as the target
                local sensed = c.world and (r.tier >= 1 or c.ghost) and (isTarget or not c.ghost)
                if sensed and (isTarget or (o.kind ~= "planet" and o.kind ~= "star")) then
                    local dx, dy, dz = c.world.x - camPos.x, c.world.y - camPos.y, c.world.z - camPos.z
                    local depth = dx * fwd.x + dy * fwd.y + dz * fwd.z
                    local side = dx * rgt.x + dy * rgt.y + dz * rgt.z
                    local lift = dx * upv.x + dy * upv.y + dz * upv.z
                    local px, py, size
                    if depth > 0 then
                        px = cx + side / (depth * tanHalf) * cy -- the same scale both ways: square pixels
                        py = cy - lift / (depth * tanHalf) * cy
                        size = (o.radius or 0) * G / (depth * tanHalf) * cy
                    end
                    local onScreen = px and px > ON_SCREEN_MARGIN and px < 2 * cx - ON_SCREEN_MARGIN
                        and py > ON_SCREEN_MARGIN and py < 2 * cy - ON_SCREEN_MARGIN
                    local alpha = c.ghost and ghostAlpha(c) or 1
                    local shown = math.max(r.tier, c.known)
                    local col = contactColor(o, shown)
                    local small = onScreen and size < MARKER_MAX_SIZE and o.kind ~= "planet" and o.kind ~= "star"
                    if onScreen and isTarget then
                        if layers.brackets then
                            -- brackets, its icon inside while it's small on screen, its
                            -- distance under them and its name over them once it's identified
                            local half, arm = math.max(BRACKET.half, size + 8), BRACKET.arm
                            for _, sgn in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
                                local sx, sy = sgn[1], sgn[2]
                                polyline(style.pale, 0.85 * alpha, 1.4, {
                                    { px + sx * half, py + sy * (half - arm) },
                                    { px + sx * half, py + sy * half },
                                    { px + sx * (half - arm), py + sy * half },
                                }, "neon")
                            end
                            if small then
                                if shown <= 1 then
                                    blob(style.unknown, 0.9 * alpha, px, py, MARKER_BLOB)
                                else
                                    mapIcon(iconName(o), px, py, MARKER_ICON, col, (shown >= 3 and 1 or 0.8) * alpha,
                                        shown >= 3 and 1 or 0.5)
                                end
                            end
                            if shown >= 3 and o.name then
                                mapIcon(iconName(o), px - half + 5, py - half - 15, 11, col, 0.95 * alpha, 0.5)
                                text(o.name, px - half + 15, py - half - 10, 12, style.pale, 0.95 * alpha, "left")
                            end
                            text(SensorText.distance(c.distance), px, py + half + 17, 11, style.pale, 0.8 * alpha, "center")
                        end
                    elseif small then
                        if layers.markers then
                            if shown <= 1 then
                                blob(style.unknown, 0.9, px, py, MARKER_BLOB * 0.8)
                            else
                                local stale = c.stale and 0.6 or 1
                                mapIcon(iconName(o), px, py, MARKER_ICON, col, (shown >= 3 and 1 or 0.7) * stale,
                                    (shown >= 3 and 0.8 or 0.35) * stale)
                            end
                        end
                    elseif not onScreen then
                        if layers.edges then
                            offScreen[#offScreen + 1] = { c = c, o = o, shown = shown, col = col, alpha = alpha,
                                isTarget = isTarget, px = px, py = py, depth = depth, side = side, lift = lift }
                        end
                        if layers.glow then
                            -- toward an unknown or hostile contact, the edge glows: yellow
                            -- softly, red brighter and with a quicker pulse
                            local hostile = shown >= 2 and o.standing == "hostile" and o.kind ~= "wreck"
                            if not c.ghost and (shown <= 1 or hostile) then
                                local ex, ey = edgePoint(px, py, depth, side, lift, 0)
                                local pulse = hostile and 0.72 + 0.28 * math.sin(clock * 5) or 0.85 + 0.15 * math.sin(clock * 2.2)
                                edgeGlow(ex, ey, col, (hostile and EDGE.hostile or EDGE.unknown) * pulse)
                            end
                        end
                    end
                end
            end

            for _, e in ipairs(offScreen) do
                if e.isTarget then
                    -- the target: a white arrow at the edge, its distance beside it
                    local x, y, ux, uy = edgePoint(e.px, e.py, e.depth, e.side, e.lift, EDGE.arrow)
                    polyline(style.white, 0.95 * e.alpha, 1.5, {
                        { x + ux * 14, y + uy * 14 }, { x - ux * 6 - uy * 10, y - uy * 6 + ux * 10 },
                        { x - ux * 6 + uy * 10, y - uy * 6 - ux * 10 }, { x + ux * 14, y + uy * 14 },
                    }, "neon")
                    text(SensorText.distance(e.c.distance), x - ux * 32, y - uy * 32 + 4, 11, style.pale, 0.85 * e.alpha, "center")
                elseif e.shown >= 2 and not e.c.ghost then
                    -- a classed contact: a chevron pointing out, its icon behind it
                    local x, y, ux, uy = edgePoint(e.px, e.py, e.depth, e.side, e.lift, EDGE.marker)
                    local tx, ty, k = x + ux * 10, y + uy * 10, 7
                    polyline(e.col, 0.9, 1.4, {
                        { tx - ux * k - uy * k, ty - uy * k + ux * k }, { tx, ty }, { tx - ux * k + uy * k, ty - uy * k - ux * k },
                    }, "neon")
                    mapIcon(iconName(e.o), x - ux * 12, y - uy * 12, EDGE.icon, e.col, e.c.stale and 0.55 or 0.9, 0.4)
                end
            end
        end
    end
end

return SensorViewMarkers

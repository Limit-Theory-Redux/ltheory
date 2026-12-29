-- In the view: each contact's icon where it is on the screen (between radio waves when only another
-- ship of the player's tells of it, or knows more of it), the nearest ones
-- with their name in faint words (or their class until identified), the target in
-- brackets with its distance (and its name once it's identified). What the aim's
-- reticle frames with its name, distance and bars gets none of those from here. Off screen:
-- the screen's edge glows toward unknown and hostile contacts, a chevron with
-- its icon points to each classed contact, and a white arrow with its
-- distance to the target.

local SensorKinds = require("Modules.Sensors.SensorKinds")
local SensorPicture = require("Modules.Sensors.SensorPicture")
local SensorText = require("Modules.Sensors.SensorText")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HudViewSpace = require("UI.HmGui.Components.Hud.Sensor.HudViewSpace")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local clamp = Style.clamp
local contactColor, ghostAlpha, hullIcon, classOf = Style.contactColor, Style.ghostAlpha, Style.hullIcon, Style.classOf

-- In the view: icons; none once the object itself is this big on screen
-- (1080p pixels, radius)
local MARKER_ICON, MARKER_BLOB, MARKER_MAX_SIZE = 18, 12, 24
-- How far out the radio waves are, by an icon's size and a blob's
local WAVES = { icon = 0.66, blob = 1.4 }
local BRACKET = { half = 30, arm = 10 }
-- The words under a contact: on the `max` nearest that are classed, none over another's (their own width
-- with `gap` between, `height`). The first line is `below` its middle, or `under` its own edge once it is
-- larger, the second `line` further; they fade out as it fills the view (its radius from `fade` to `gone`).
-- They are faint (`quiet`), and clear, with the second line, only near the middle of the view, where the
-- pilot looks: full within `look` of it, faint again `lookFade` further out.
local LABEL = {
    max = 4, gap = 8, height = 24, below = 21, under = 14, line = 12, size = 10, fade = 160, gone = 240,
    quiet = 0.4, look = 110, lookFade = 90,
}
-- A contact's mark fades in over APPEAR seconds once it gets one (again after a frame without), and its
-- icon fades out as the object grows on the screen from ICON_FADE_FROM to MARKER_MAX_SIZE, where its
-- mesh takes over
local APPEAR, ICON_FADE_FROM = 0.3, 16
local CORNERS = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }
-- Off screen: the edge glow's length along the edge (each way) and its
-- strength toward an unknown and a hostile contact, and how far inside the
-- edge the edge markers and the target arrow sit
local EDGE = { glow = 160, unknown = 0.45, hostile = 0.7, marker = 34, arrow = 64, icon = 14 }

--- Whether a contact gets a mark: sensed (a lost one only as the target's
--- ghost); a natural body only as the target: PlacesInView marks stars,
--- planets and moons, and rocks get no mark.
local function marked(c, isTarget)
    local sensed = c.world and (SensorPicture.tierNow(c) >= 1 or c.ghost) and (isTarget or not c.ghost)
    return sensed and (isTarget or not SensorKinds[c.object.kind].natural)
end

--- How far in a contact's mark has faded (0..1): from when the element (`ctx.hud`) first marked it,
--- or marked it again after a render without (its marks are kept by object, weakly).
local function appearOf(ctx, o)
    local hud = ctx.hud
    local marks = hud.marks
    if not marks then
        marks = setmetatable({}, { __mode = "k" })
        hud.marks = marks
    end
    local a = marks[o]
    if not a then
        a = { since = ctx.clock, render = 0 }
        marks[o] = a
    elseif a.render < hud.markRender - 1 then
        a.since = ctx.clock
    end
    a.render = hud.markRender
    return clamp((ctx.clock - a.since) / APPEAR, 0, 1)
end

-- The marks of the layer being drawn (`markOf` writes into them, `used` of them so far) and the lists of them:
-- they are read within one `render`.
local kept, used = {}, 0
local offScreen, classed = {}, {}
local clearTable = require("table.clear")

--- A contact's mark: where it is (`HudViewSpace.project`) and how it shows: `shown` (the
--- most it was known), its colour, its hull icon (`icon`), its alpha (a ghost's
--- fades, a new mark fades in) and whether it's `small` enough on the screen for
--- an icon (`iconAlpha`: fading out as it nears the size its mesh takes over at).
local function markOf(ctx, view, c, isTarget)
    local o = c.object
    used = used + 1
    local m = HudViewSpace.project(view, c.world, (o.radius or 0) * UniverseScaleConfig.globalScale, kept[used])
    kept[used] = m
    m.c, m.o, m.isTarget = c, o, isTarget
    m.pointed = o.entity ~= nil and ctx.pointed[o.entity.id] == true
    m.framed = o.entity ~= nil and o.entity.id == ctx.framed
    m.alpha = (c.ghost and ghostAlpha(c) or 1) * appearOf(ctx, o)
    m.shown = SensorPicture.tierKnown(c)
    m.col = contactColor(o, m.shown)
    m.icon = hullIcon(o)
    m.small = m.onScreen and m.size < MARKER_MAX_SIZE and o.kind ~= "planet" and o.kind ~= "star"
    m.iconAlpha = m.small and clamp((MARKER_MAX_SIZE - m.size) / (MARKER_MAX_SIZE - ICON_FADE_FROM), 0, 1) or 0
    return m
end

--- Toward a place on the screen from its middle: out to its projection, or
--- (behind you) the side it is on; straight down when it's dead behind. The
--- point `inset` inside the window's edge in that direction, and the direction.
local function edgePoint(view, m, inset)
    local cx, cy = view.cx, view.cy
    local ux, uy
    if m.depth > 0 then ux, uy = m.px - cx, m.py - cy else ux, uy = m.side, -m.lift end
    local len = math.sqrt(ux * ux + uy * uy)
    if len < 1e-9 then ux, uy, len = 0, 1, 1 end
    ux, uy = ux / len, uy / len
    local t = math.min((cx - inset) / math.max(1e-9, math.abs(ux)), (cy - inset) / math.max(1e-9, math.abs(uy)))
    return cx + ux * t, cy + uy * t, ux, uy
end

--- The edge's glow toward x, y on it: a lit line along the edge, brightest
--- at x, y and gone EDGE.glow away each way, with a halo into the screen. It
--- is one stroke faded along its length: strokes laid end to end would add
--- up their halos.
local function edgeGlow(ctx, view, x, y, c, strength)
    local cx, cy = view.cx, view.cy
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
    ctx.painter.line(c, strength, 3, x0, y0, x1, y1, "cue")
    Gui:setStrokeFade(centre * view.s, 0, EDGE.glow * view.s) -- the stroke `line` just drew
end

--- The waves round a contact that another ship of the player's tells of, its icon or blob `size` big.
local function drawWaves(ctx, m, x, y, size, alpha)
    if not m.c.shared then return end
    ctx.painter.waves(m.col, alpha, x, y, m.shown <= 1 and size * WAVES.blob or size * WAVES.icon)
end

--- The target on the screen: brackets, its icon inside while it's small on
--- the screen, its distance under them and its name over them once it's
--- identified (neither while the free cursor names it itself).
local function drawBrackets(ctx, m)
    local P, style, o, alpha, shown = ctx.painter, ctx.style, m.o, m.alpha, m.shown
    local px, py = m.px, m.py
    local half, arm = math.max(BRACKET.half, m.size + 8), BRACKET.arm
    for _, sgn in ipairs(CORNERS) do
        local sx, sy = sgn[1], sgn[2]
        P.polyline(style.pale, 0.85 * alpha, 1.4, {
            { px + sx * half, py + sy * (half - arm) },
            { px + sx * half, py + sy * half },
            { px + sx * (half - arm), py + sy * half },
        }, "neon")
    end
    if m.small and shown <= 1 then
        P.blob(style.unknown, 0.9 * alpha, px, py, MARKER_BLOB)
        drawWaves(ctx, m, px, py, MARKER_BLOB, 0.9 * alpha)
    elseif m.small then
        P.contactIcon(o, px, py, MARKER_ICON, m.col, (shown >= 3 and 1 or 0.8) * alpha, shown >= 3 and 1 or 0.5,
            m.icon)
        drawWaves(ctx, m, px, py, MARKER_ICON, 0.9 * alpha)
    end
    if m.pointed or m.framed then return end
    if shown >= 3 and o.name then
        P.contactIcon(o, px - half + 5, py - half - 15, 11, m.col, 0.95 * alpha, 0.5, m.icon)
        P.text(o.name, px - half + 15, py - half - 10, 12, style.pale, 0.95 * alpha, "left")
    end
    P.text(SensorText.distance(m.c.distance), px, py + half + 17, 11, style.pale, 0.8 * alpha, "center")
end

--- A contact small on the screen: a yellow blob until it's classed, then
--- its icon, brighter once identified and fainter while what's known is old.
local function drawMarker(ctx, m)
    local P, shown = ctx.painter, m.shown
    local alpha = m.alpha * m.iconAlpha
    if shown <= 1 then
        P.blob(ctx.style.unknown, 0.9 * alpha, m.px, m.py, MARKER_BLOB * 0.8)
        drawWaves(ctx, m, m.px, m.py, MARKER_BLOB * 0.8, 0.9 * alpha)
        return
    end
    local stale = (m.c.stale and 0.6 or 1) * alpha
    P.contactIcon(m.o, m.px, m.py, MARKER_ICON, m.col, (shown >= 3 and 1 or 0.7) * stale,
        (shown >= 3 and 0.8 or 0.35) * stale, m.icon)
    drawWaves(ctx, m, m.px, m.py, MARKER_ICON, 0.9 * stale)
end

--- What the nearest classed contacts of `marks` are, in a word or two under
--- them: the name once they're identified, else the class; near the middle of
--- the view the class under the name too. The words stay when the icon gives
--- way to the object itself.
local function drawLabels(ctx, view, marks)
    local P, pale = ctx.painter, ctx.style.pale
    table.sort(marks, function(a, b)
        if a.c.distance ~= b.c.distance then return a.c.distance < b.c.distance end
        return a.c.index < b.c.index
    end)
    local drawn = {}
    for _, m in ipairs(marks) do
        if #drawn >= LABEL.max then return end
        local class, name = classOf(m.o, m.icon, m.shown >= 3), m.shown >= 3 and m.o.name or nil
        local half = math.max(P.textWidth(class, LABEL.size), name and P.textWidth(name, LABEL.size) or 0) / 2
        local free, y = true, m.py + math.max(LABEL.below, m.size + LABEL.under)
        m.wordsY, m.wordsHalf = y, half
        for _, other in ipairs(drawn) do
            if math.abs(m.px - other.px) < half + other.wordsHalf + LABEL.gap
                and math.abs(y - other.wordsY) < LABEL.height then
                free = false
                break
            end
        end
        if free then
            drawn[#drawn + 1] = m
            local near = clamp((LABEL.gone - m.size) / (LABEL.gone - LABEL.fade), 0, 1)
            local alpha = m.alpha * near * (m.c.stale and 0.6 or 1)
            local off = math.sqrt((m.px - view.cx) ^ 2 + (m.py - view.cy) ^ 2)
            local looked = clamp(1 - (off - LABEL.look) / LABEL.lookFade, 0, 1)
            P.text(name or class, m.px, y, LABEL.size, pale, (LABEL.quiet + (0.9 - LABEL.quiet) * looked) * alpha,
                "center")
            if name and looked > 0 then
                P.text(class, m.px, y + LABEL.line, LABEL.size, pale, 0.65 * looked * alpha, "center")
            end
        end
    end
end

--- Toward an unknown or hostile contact off the screen, the edge glows:
--- yellow softly, red brighter and with a quicker pulse.
local function glowToward(ctx, view, m)
    local hostile = m.shown >= 2 and m.o.standing == "hostile" and m.o.kind ~= "wreck"
    if m.c.ghost or not (m.shown <= 1 or hostile) then return end
    local ex, ey = edgePoint(view, m, 0)
    local clock = ctx.clock
    local pulse = hostile and 0.72 + 0.28 * math.sin(clock * 5) or 0.85 + 0.15 * math.sin(clock * 2.2)
    edgeGlow(ctx, view, ex, ey, m.col, (hostile and EDGE.hostile or EDGE.unknown) * pulse * m.alpha)
end

--- The target off the screen: a white arrow at the edge, its distance beside it.
local function drawTargetArrow(ctx, view, m)
    local P, style = ctx.painter, ctx.style
    local x, y, ux, uy = edgePoint(view, m, EDGE.arrow)
    P.polyline(style.white, 0.95 * m.alpha, 1.5, {
        { x + ux * 14, y + uy * 14 }, { x - ux * 6 - uy * 10, y - uy * 6 + ux * 10 },
        { x - ux * 6 + uy * 10, y - uy * 6 - ux * 10 }, { x + ux * 14, y + uy * 14 },
    }, "neon")
    P.text(SensorText.distance(m.c.distance), x - ux * 32, y - uy * 32 + 4, 11, style.pale, 0.85 * m.alpha, "center")
end

--- A classed contact off the screen: a chevron at the edge pointing out,
--- its icon behind it.
local function drawChevron(ctx, view, m)
    local P = ctx.painter
    local x, y, ux, uy = edgePoint(view, m, EDGE.marker)
    local tx, ty, k = x + ux * 10, y + uy * 10, 7
    P.line(m.col, 0.9 * m.alpha, 1.4, tx - ux * k - uy * k, ty - uy * k + ux * k, tx, ty, "neon")
    P.line(m.col, 0.9 * m.alpha, 1.4, tx, ty, tx - ux * k + uy * k, ty - uy * k - ux * k, "neon")
    P.contactIcon(m.o, x - ux * 12, y - uy * 12, EDGE.icon, m.col, (m.c.stale and 0.55 or 0.9) * m.alpha,
        0.4 * m.alpha, m.icon)
    drawWaves(ctx, m, x - ux * 12, y - uy * 12, EDGE.icon, 0.9 * m.alpha)
end

--- Whether a layer drawn now can have anything at contact `c`: the brackets are the target's alone, and only
--- what is unknown or hostile makes the edge glow.
local function asksFor(layers, c, isTarget)
    if isTarget or layers.markers then return true end
    local shown = SensorPicture.tierKnown(c)
    if layers.edges and shown >= 2 and not c.ghost then return true end
    return layers.glow and not c.ghost and (shown <= 1 or c.object.standing == "hostile")
end

--- Draws what the layers ask for at one contact's mark; edge marks go on
--- `offScreen`, to be drawn after (over) the glows, and classed ones in the
--- view on `classed`, for their words.
local function markContact(ctx, view, m)
    local layers = ctx.layers
    if m.onScreen and m.isTarget then
        if layers.brackets then drawBrackets(ctx, m) end
    elseif m.onScreen then
        if layers.markers then
            if m.small then drawMarker(ctx, m) end
            local worded = m.pointed or m.framed
            if m.shown >= 2 and m.size < LABEL.gone and not worded then classed[#classed + 1] = m end
        end
    else
        if layers.edges then offScreen[#offScreen + 1] = m end
        if layers.glow then glowToward(ctx, view, m) end
    end
end

local SensorViewMarkers = {}

--- Draws the layers `ctx.layers` names (`markers`: contacts in the view and their words, `brackets`:
--- the target's brackets, `glow`: the edge glow, `edges`: the edge markers and the
--- arrow to the target) for `ctx`: the frame's picture, painter, scale, window size
--- and clock, whether contacts have words (`names`), the entities the free cursor
--- names itself (`pointed`), which get none, and the one the aim's reticle frames
--- (`framed`, its id), whose words and arrow the reticle has. Placed in window
--- pixels: they follow what they mark. Planets and stars get none (they are the
--- places', PlacesInView), nor do rocks, unless one is the target.
function SensorViewMarkers.render(ctx)
    local view = HudViewSpace.camera(ctx)
    if not view then return end
    ctx.painter.anchor(0, 0) -- places below are window pixels / s
    ctx.hud.markRender = (ctx.hud.markRender or 0) + 1
    used = 0
    clearTable(offScreen)
    clearTable(classed)
    for _, c in ipairs(ctx.picture.objects) do
        local isTarget = c.object == ctx.targetObject
        if marked(c, isTarget) then
            if asksFor(ctx.layers, c, isTarget) then
                markContact(ctx, view, markOf(ctx, view, c, isTarget))
            else
                appearOf(ctx, c.object) -- it is marked, should it be asked for later
            end
        end
    end
    if #classed > 0 and ctx.names then drawLabels(ctx, view, classed) end
    for _, m in ipairs(offScreen) do
        if m.isTarget then
            if not m.framed then drawTargetArrow(ctx, view, m) end
        elseif m.shown >= 2 and not m.c.ghost then
            drawChevron(ctx, view, m)
        end
    end
end

return SensorViewMarkers

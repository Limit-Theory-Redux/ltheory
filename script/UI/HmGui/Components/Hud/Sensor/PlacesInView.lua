-- In the view: the places of the star system the player knows, however far (the `places` feed): stars, planets,
-- moons, stations, gates and a big sight, each with its map icon where it is on the screen, a star with a ring round it. What the
-- sensor marks itself is left to its marks while they show. The nearest few have their name in faint words, and a
-- place near the middle of the view, where the pilot looks, its name and distance in clear ones. While the cursor is
-- free, all that shows is clear: it is there to be pointed at.

local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HudViewSpace = require("UI.HmGui.Components.Hud.Sensor.HudViewSpace")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local clamp = Style.clamp

-- Each kind's map icon, its size (1080p pixels), and which wins where two would overlap: the lowest first, of
-- equals the nearest. A planet shows once it stands clear of its star, a moon clear of its planet. A star outshines
-- an icon on it, so it has a `ring` round it instead (its radius), and its words further `below`
local KINDS = {
    star = { ring = 16, below = 32, order = 1 },
    planet = { icon = "planet-rocky", size = 16, order = 2 },
    station = { icon = "station", size = 15, order = 3 },
    gate = { icon = "warp-gate", size = 16, order = 3 },
    sight = { icon = "asteroid", size = 16, order = 3 },
    moon = { icon = "planet-rocky", size = 10, order = 4 },
}
-- A place's icon fades out as the place itself grows on the screen between these radii, its words between `fade`
-- and `gone`
local ICON_FADE_FROM, ICON_GONE = 12, 24
-- A star's ring: how far it stays clear of the star's edge, the width of its line, and the wider dark one under it
-- that sets it off against the glare
local RING = { clear = 6, width = 1.6, edge = 4, dark = { 0, 0.02, 0.04 } }
-- Marks closer than this are one: the first in order shows
local APART = 26
-- How clearly the words show, and an icon: away from the middle of the view, and there
local FAINT, ICON_FAINT, CLEAR = 0.4, 0.7, 0.9
-- The words, like those of a contact in the view (SensorViewMarkers): `faint` is how many have them without
-- being looked at
local WORDS = {
    faint = 3, gap = 8, height = 24, below = 20, under = 14, line = 12, size = 10, fade = 160, gone = 240,
    look = 110, lookFade = 90,
}

local PlacesInView = {}

local function byKind(a, b)
    if a.kind.order ~= b.kind.order then return a.kind.order < b.kind.order end
    if a.place.distance ~= b.place.distance then return a.place.distance < b.place.distance end
    return a.place.entity.id < b.place.entity.id
end

local function byLook(a, b)
    if a.looked ~= b.looked then return a.looked > b.looked end
    if a.place.distance ~= b.place.distance then return a.place.distance < b.place.distance end
    return a.place.entity.id < b.place.entity.id
end

---The places to mark of `list`, each with where it is on the screen: those in view that the sensor's own marks
---(`shown`) don't show, none on top of another. In the order they win in.
---@param view table `HudViewSpace.camera`
---@param list HudKnownPlace[]
---@param shown { contacts: boolean, target: boolean }|nil which of the sensor's marks show (default: both)
---@param kept table[]|nil marks of an earlier call to write into (a list only for this); nil makes new ones
---@return table[] marks
function PlacesInView.marksOf(view, list, shown, kept)
    local contacts, target = not shown or shown.contacts, not shown or shown.target
    local seen = {}
    for _, place in ipairs(list) do
        local theirs = target
        if not place.targeted then theirs = contacts end
        if not (place.sensed and theirs) then
            local m = HudViewSpace.project(view, place.position, place.radius, kept and kept[#seen + 1])
            if kept then kept[#seen + 1] = m end
            if m.onScreen and m.size < WORDS.gone then
                m.place, m.kind = place, KINDS[place.kind]
                seen[#seen + 1] = m
            end
        end
    end
    table.sort(seen, byKind)
    local marks = {}
    for _, m in ipairs(seen) do
        local free = true
        for _, other in ipairs(marks) do
            if math.abs(m.px - other.px) < APART and math.abs(m.py - other.py) < APART then
                free = false
                break
            end
        end
        if free then
            local off = math.sqrt((m.px - view.cx) ^ 2 + (m.py - view.cy) ^ 2)
            m.looked = clamp(1 - (off - WORDS.look) / WORDS.lookFade, 0, 1)
            marks[#marks + 1] = m
        end
    end
    return marks
end

---The marks of `marks` that have words, the ones looked at first: those, and the nearest few whose name is known.
---None for those the free cursor names itself, and for the one the aim's reticle frames with its name and distance.
---@param marks table[]
---@param pointed table<integer, boolean>|nil by entity id
---@param framed integer|nil its entity's id
---@return table[]
function PlacesInView.wordsOf(marks, pointed, framed)
    local list = {}
    for _, m in ipairs(marks) do
        local id = m.place.entity.id
        if not (pointed and pointed[id]) and id ~= framed then list[#list + 1] = m end
    end
    table.sort(list, byLook)
    local words, faint = {}, 0
    for _, m in ipairs(list) do
        if m.looked > 0 then
            words[#words + 1] = m
        elseif m.place.named and faint < WORDS.faint then
            faint = faint + 1
            words[#words + 1] = m
        end
    end
    return words
end

---Draws the icon of a mark, or the ring round a star.
local function drawIcon(P, m, c, alpha)
    local kind = m.kind
    if not kind.ring then return P.mapIcon(kind.icon, m.px, m.py, kind.size, c, alpha, 0) end
    local radius = math.max(kind.ring, m.size + RING.clear)
    P.arc(RING.dark, alpha, RING.edge, m.px, m.py, radius, 0, 360)
    P.arc(c, alpha, RING.width, m.px, m.py, radius, 0, 360)
end

---Draws the words of `marks`, none over another's: the name, and near the middle of the view the distance under it.
local function drawWords(ctx, marks)
    local P, pale = ctx.painter, ctx.style.pale
    local faint = ctx.free and CLEAR or FAINT
    local drawn = {}
    for _, m in ipairs(PlacesInView.wordsOf(marks, ctx.pointed, ctx.framed)) do
        local name = m.place.name
        local distance = UniverseScaleConfig:formatDistance(m.place.distance)
        local half = math.max(P.textWidth(name, WORDS.size), P.textWidth(distance, WORDS.size)) / 2
        local y, free = m.py + math.max(m.kind.below or WORDS.below, m.size + WORDS.under), true
        for _, other in ipairs(drawn) do
            if math.abs(m.px - other.px) < half + other.half + WORDS.gap and math.abs(y - other.y) < WORDS.height then
                free = false
                break
            end
        end
        if free then
            drawn[#drawn + 1] = { px = m.px, y = y, half = half }
            local near = clamp((WORDS.gone - m.size) / (WORDS.gone - WORDS.fade), 0, 1)
            P.text(name, m.px, y, WORDS.size, pale, (faint + (CLEAR - faint) * m.looked) * near, "center")
            if m.looked > 0 then
                P.text(distance, m.px, y + WORDS.line, WORDS.size, pale, 0.65 * m.looked * near, "center")
            end
        end
    end
end

-- The marks `render` writes into: they are read within one call.
local keptMarks = {}

---Draws the places of `ctx.picture` (the `places` feed) for `ctx`, as SensorViewMarkers draws contacts; without
---their words when `ctx.names` is false, all clear while the cursor is free (`ctx.free`).
function PlacesInView.render(ctx)
    local view = HudViewSpace.camera(ctx)
    if not view then return end
    ctx.painter.anchor(0, 0) -- places below are window pixels / s
    local faint = ctx.free and CLEAR or ICON_FAINT
    local marks = PlacesInView.marksOf(view, ctx.picture, ctx.shown, keptMarks)
    for _, m in ipairs(marks) do
        local shown = clamp((ICON_GONE - m.size) / (ICON_GONE - ICON_FADE_FROM), 0, 1)
        if shown > 0 then
            drawIcon(ctx.painter, m, ctx.style.pale, (faint + (CLEAR - faint) * m.looked) * shown)
        end
    end
    if ctx.names then drawWords(ctx, marks) end
end

return PlacesInView

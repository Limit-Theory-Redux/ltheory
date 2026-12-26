-- In the view: the places of the star system the player knows, however far (the `places` feed): stars, planets,
-- moons, stations and gates, each with its map icon where it is on the screen. What the sensor marks itself is left to
-- its marks. Quiet: the nearest few have their name in faint words, and a place near the middle of the view,
-- where the pilot looks, its name and distance in clear ones.

local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HudViewSpace = require("UI.HmGui.Components.Hud.Sensor.HudViewSpace")
local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local clamp = Style.clamp

-- Each kind's map icon, its size (1080p pixels), and which wins where two would overlap: the lowest first, of
-- equals the nearest. A planet shows once it stands clear of its star, a moon clear of its planet.
local KINDS = {
    star = { icon = "star", size = 16, order = 1 },
    planet = { icon = "planet-rocky", size = 16, order = 2 },
    station = { icon = "station", size = 15, order = 3 },
    gate = { icon = "warp-gate", size = 16, order = 3 },
    moon = { icon = "planet-rocky", size = 10, order = 4 },
}
-- A place's icon fades out as the place itself grows on the screen between these radii, its words between `fade`
-- and `gone`
local ICON_FADE_FROM, ICON_GONE = 12, 24
-- Marks closer than this are one: the first in order shows
local APART = 26
local FAINT, CLEAR = 0.4, 0.9
-- The words, like those of a contact in the view (SensorViewMarkers): `faint` is how many have them without
-- being looked at
local WORDS = {
    faint = 3, gap = 8, height = 24, below = 20, under = 14, line = 12, size = 10, fade = 160, gone = 240,
    look = 110, lookFade = 90,
}

local PlacesInView = {}

---The places to mark of `list`, each with where it is on the screen: those in view that the sensor doesn't mark,
---none on top of another. In the order they win in.
---@param view table `HudViewSpace.camera`
---@param list HudKnownPlace[]
---@return table[] marks
function PlacesInView.marksOf(view, list)
    local seen = {}
    for _, place in ipairs(list) do
        if not place.sensed then
            local m = HudViewSpace.project(view, place.position, place.radius)
            if m.onScreen and m.size < WORDS.gone then
                m.place, m.kind = place, KINDS[place.kind]
                seen[#seen + 1] = m
            end
        end
    end
    table.sort(seen, function(a, b)
        if a.kind.order ~= b.kind.order then return a.kind.order < b.kind.order end
        if a.place.distance ~= b.place.distance then return a.place.distance < b.place.distance end
        return a.place.entity.id < b.place.entity.id
    end)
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
---None for those the free cursor names itself.
---@param marks table[]
---@param pointed table<integer, boolean>|nil by entity id
---@return table[]
function PlacesInView.wordsOf(marks, pointed)
    local list = {}
    for _, m in ipairs(marks) do
        if not (pointed and pointed[m.place.entity.id]) then list[#list + 1] = m end
    end
    table.sort(list, function(a, b)
        if a.looked ~= b.looked then return a.looked > b.looked end
        if a.place.distance ~= b.place.distance then return a.place.distance < b.place.distance end
        return a.place.entity.id < b.place.entity.id
    end)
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

---Draws the places of `ctx.picture` (the `places` feed) for `ctx`, as SensorViewMarkers draws contacts; without
---their words when `ctx.names` is false.
function PlacesInView.render(ctx)
    local view = HudViewSpace.camera(ctx)
    if not view then return end
    local P, pale = ctx.painter, ctx.style.pale
    P.anchor(0, 0) -- places below are window pixels / s
    local marks = PlacesInView.marksOf(view, ctx.picture)
    for _, m in ipairs(marks) do
        local shown = clamp((ICON_GONE - m.size) / (ICON_GONE - ICON_FADE_FROM), 0, 1)
        if shown > 0 then
            P.mapIcon(m.kind.icon, m.px, m.py, m.kind.size, pale, (FAINT + (CLEAR - FAINT) * m.looked) * shown, 0)
        end
    end
    if not ctx.names then return end
    local drawn = {}
    for _, m in ipairs(PlacesInView.wordsOf(marks, ctx.pointed)) do
        local name = m.place.name
        local distance = UniverseScaleConfig:formatDistance(m.place.distance)
        local half = math.max(P.textWidth(name, WORDS.size), P.textWidth(distance, WORDS.size)) / 2
        local y, free = m.py + math.max(WORDS.below, m.size + WORDS.under), true
        for _, other in ipairs(drawn) do
            if math.abs(m.px - other.px) < half + other.half + WORDS.gap and math.abs(y - other.y) < WORDS.height then
                free = false
                break
            end
        end
        if free then
            drawn[#drawn + 1] = { px = m.px, y = y, half = half }
            local near = clamp((WORDS.gone - m.size) / (WORDS.gone - WORDS.fade), 0, 1)
            P.text(name, m.px, y, WORDS.size, pale, (FAINT + (CLEAR - FAINT) * m.looked) * near, "center")
            if m.looked > 0 then
                P.text(distance, m.px, y + WORDS.line, WORDS.size, pale, 0.65 * m.looked * near, "center")
            end
        end
    end
end

return PlacesInView

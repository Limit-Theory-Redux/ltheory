local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local NewsPicture = require("Modules.Map.Screens.News.NewsPicture")
local NewsRows = require("Modules.Map.Screens.News.NewsRows")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local StoryFilmView = require("Modules.Map.Screens.Story.StoryFilmView")
local StoryWords = require("Shared.Story.StoryWords")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C, F, Icon = MapStyle.Color, MapStyle.Font, Style.Icon

-- Design: doc/script/story.md ("The page")

---The page Your story of the game menu's Universe screen (`UniverseScreen`): what the player did, a chapter for each
---life, beside the map turned to where it was, and the film of it (`StoryFilm`), which plays in the map's place.
---@class StoryPage
local StoryPage = {}

-- The map's share of the width, and in design pixels what is between it and the list, and the bar under the map.
local SHARE, BETWEEN, FOOT = 0.625, 18, 110
-- Other places named on the map beside the one shown.
local MARKS = 4

-- What each kind of entry looks like in the list and on the map.
local LOOKS = {
    start = { Icon.Anchor, C.Ink2 }, since = { Icon.Book, C.Ink2 }, died = { Icon.User, C.DownInk },
    wentOn = { Icon.User, C.Ink2 }, ship = { Icon.Rocket, C.Ink2 }, shipLost = { Icon.Ban, C.DownInk },
    captured = { Icon.Rocket, C.UpInk }, built = { Icon.Building, C.UpInk }, grown = { Icon.Building, C.Ink2 },
    stationLost = { Icon.Ban, C.DownInk }, stationKill = { Icon.Crosshairs, C.UpInk }, kills = { Icon.Star, C.UpInk },
    fight = { Icon.Crosshairs, C.Warn }, job = { Icon.Check, C.UpInk }, rank = { Icon.Flag, C.UpInk },
    faction = { Icon.Flag, C.UpInk }, find = { Icon.Search, C.Gold }, mapped = { Icon.Search, C.Gold },
}

---@param e StoryEntry
---@return string icon, Color color
local function lookOf(e)
    if e.down or e.what == "left" then return Icon.Flag, C.Ink2 end
    return LOOKS[e.kind][1], LOOKS[e.kind][2]
end

---@class StoryPageState
---@field shown StoryEntry|nil The one the map is turned to
---@field closed table<integer, true> The chapters folded away
---@field rows NewsRow[]|nil
---@field rowsFor string|nil What they were made from
---@field film StoryFilmView|nil The film under way
---@field length string|nil What the bar says about the film; "" when there is none
---@field at number|nil The map's time at the last frame
---@field target NewsPictureTarget|nil Where the map is turned to
local state = { closed = {} }

local function story() return require("Modules.Player.Managers.PlayerStory") end

---Opens the page on what happened last.
function StoryPage.enter()
    state.shown, state.rows, state.rowsFor, state.film, state.length, state.at = nil, nil, nil, nil, nil, nil
    NewsRows.reset()
end

---The page is left: the film ends, and the map has its own view again.
function StoryPage.leave()
    state.film = nil
    NewsPicture.leave()
end

---The entry the map is turned to: the one picked, else the latest one with a place.
---@return StoryEntry|nil
local function shownEntry()
    if state.shown then return state.shown end
    local entries = story().list.entries
    for i = #entries, 1, -1 do
        if entries[i].place then return entries[i] end
    end
end

---@param view MapView
---@param model CivModel
---@return NewsPictureTarget|nil
local function targetOf(view, model)
    local e = shownEntry()
    if not e or not e.place or not model.systems[e.place] then return nil end
    local _, color = lookOf(e)
    return {
        system = e.place, entry = e.place == view.here and NewsPicture.stationIn(view, e.name) or nil,
        name = StoryWords.of(e, model).label, color = color,
    }
end

---The latest big entries of other places, for the map's names.
---@param model CivModel
---@param target NewsPictureTarget|nil
---@return NewsPictureMark[]
local function marksOf(model, target)
    local entries, marks, named = story().list.entries, {}, { [target and target.system or 0] = true }
    for i = #entries, 1, -1 do
        local e = entries[i]
        if #marks == MARKS then break end
        if e.big and e.place and not named[e.place] then
            named[e.place] = true
            local _, color = lookOf(e)
            marks[#marks + 1] = { system = e.place, name = StoryWords.of(e, model).label, color = color }
        end
    end
    return marks
end

---The chapters with their entries, the latest first; made again when there is something new.
---@param model CivModel
---@param w number
---@return NewsRow[]
local function rowsOf(model, w)
    local list = story().list
    local last = list.entries[#list.entries]
    local folded = {}
    for i = 1, #list.lives do folded[i] = state.closed[i] and "1" or "0" end
    local key = string.format("%d|%.3f|%s|%d|%d|%d|%s", w, MapStyle.scale, tostring(list), #list.lives, #list.entries,
        last and last.at + last.n or 0, table.concat(folded))
    if key == state.rowsFor then return state.rows end
    local rows, life = {}, nil
    local function chapter(i)
        local open = not state.closed[i]
        rows[#rows + 1] = NewsRows.heading(list.lives[i].name:upper(), StoryWords.span(list.lives[i]), nil, open,
            function() state.closed[i] = open or nil end)
    end
    for i = #list.entries, 1, -1 do
        local e = list.entries[i]
        if e.life ~= life then
            life = e.life
            chapter(life)
        end
        if not state.closed[life] then
            local text, icon, color = StoryWords.of(e, model), lookOf(e)
            rows[#rows + 1] = NewsRows.deed({ when = StoryWords.hours(e.at), icon = icon, color = color, head = text.head,
                meta = text.meta }, w, function() return shownEntry() == e end, function() state.shown, state.film = e, nil end)
        end
    end
    if #rows == 0 then rows[1] = NewsRows.note("Nothing has happened yet.") end
    state.rows, state.rowsFor = rows, key
    return rows
end

---Begins the film, or ends it.
---@param overlay MapOverlay
---@param model CivModel
local function toggleFilm(overlay, model)
    local film = not state.film and overlay.view.data.graph and story():film()
    state.film = film and StoryFilmView(film, model, overlay.view.data) or nil
end

---How long the film is, in words; empty when there is nothing to show yet.
---@return string
local function lengthOf()
    if not state.length then
        local film = story():film()
        state.length = film and string.format("%s in %d seconds: borders, stations and what you did, as it happened.",
            StoryWords.hours(math.max(film.to - film.from, 60)), math.floor(film.seconds + 0.5)) or ""
    end
    return state.length
end

---The bar under the map: the film's button, what it is, and how far it is.
---@param overlay MapOverlay
---@param model CivModel
local function drawFoot(overlay, model, x, y, w, h)
    local k = MapStyle.scale
    MapStyle.panel(x, y, w, h, 0.94)
    local film, length = state.film and state.film.film, lengthOf()
    local px, bw, bh = x + 24 * k, math.floor(156 * k), math.floor(28 * k)
    if length == "" then
        MapStyle.text("There is no film of your story yet: it begins with the first thing that happens.", 14, px, y + 24 * k,
            w - 48 * k, bh, C.Ink3, 1, F.Italic)
        return
    end
    ScreenKit.button(overlay, px, y + 24 * k, bw, bh, film and "STOP" or "WATCH YOUR STORY",
        film and MapStyle.Button.Plain or MapStyle.Button.Selected, function() toggleFilm(overlay, model) end)
    local text = film and string.format("%s of %s", StoryWords.hours(film:clock()), StoryWords.hours(film.to)) or length
    text = MapStyle.fit(text, F.Regular, 15, w - bw - 68 * k)
    MapStyle.text(text, 15, px + bw + 20 * k, y + 24 * k, w, bh, C.Ink2, 1, F.Regular)
    local lx, ly, lw = px, y + 76 * k, w - 48 * k
    DrawEx.SimpleRect(lx, ly, lw, 3 * k, MapStyle.color(C.Line))
    if film then
        DrawEx.SimpleRect(lx, ly, lw * math.min(1, film.elapsed / film.seconds), 3 * k, MapStyle.color(C.Cyan))
    end
end

local function split(w)
    local left = math.floor(w * SHARE)
    return left, w - left - math.floor(BETWEEN * MapStyle.scale)
end

---Gets the page ready for this frame; returns where the map stays bright.
---@param overlay MapOverlay
---@return number x, number y, number w, number h
function StoryPage.window(overlay, x, y, w, h)
    local view = overlay.view
    local here, model = story():here()
    if not here or not model then return x, y, 0, 0 end
    local dt = math.max(0, math.min(view.time - (state.at or view.time), 0.1))
    state.at = view.time
    if state.film then
        state.film:update(dt)
        if state.film.film.done then state.film = nil end
    end
    local left, picture = split(w), h - math.floor(FOOT * MapStyle.scale)
    state.target = targetOf(view, model)
    NewsPicture.aim(view, state.target or { system = here, name = "", color = C.Cyan }, x, y, left, picture)
    return x, y, left, picture
end

---@param overlay MapOverlay
function StoryPage.draw(overlay, x, y, w, h)
    local left, right = split(w)
    local _, model = story():here()
    local foot = math.floor(FOOT * MapStyle.scale)
    if not model then
        local ix, iy, iw = ScreenKit.panel(x, y, w, h, "Your story", "no history")
        ScreenKit.empty(ix, iy, iw, "This game has no history, so nobody writes yours.")
        return
    end
    if state.film then
        state.film:draw(x, y, left, h - foot, lookOf)
    else
        NewsPicture.draw(overlay.view, state.target, x, y, left, h - foot, marksOf(model, state.target))
    end
    DrawEx.SimpleBorder(1, x, y, left, h - foot, MapStyle.color(C.Line))
    drawFoot(overlay, model, x, y + h - foot, left, foot)
    local rx = x + w - right
    MapStyle.panel(rx, y, right, h, 0.94)
    NewsRows.draw(overlay, rowsOf(model, right), {}, rx, y + 1, right, h - 2)
end

return StoryPage

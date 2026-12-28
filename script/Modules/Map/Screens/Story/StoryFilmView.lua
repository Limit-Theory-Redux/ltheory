local DrawEx = require("UI.DrawEx")
local GalaxyMap = require("UI.GalaxyMap")
local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local StoryWords = require("Shared.Story.StoryWords")
local CivModel = require("Shared.History.CivModel")

local C, F = MapStyle.Color, MapStyle.Font

-- Design: doc/script/story.md ("The film")

---Draws the film of the player's story (`StoryFilm`) into a box: the galaxy near where they were, each system the player
---knows in its holder's colour, wars in red, the way they went, and what they did as it comes.
---@class StoryFilmView
---@overload fun(self: StoryFilmView, film: StoryFilm, model: CivModel, data: MapData): StoryFilmView class internal
---@overload fun(film: StoryFilm, model: CivModel, data: MapData): StoryFilmView class external
local StoryFilmView = Class("StoryFilmView", function(self, film, model, data)
    self.film, self.model, self.data = film, model, data
    self.map = GalaxyMap(data.graph)
    self.yaw = 0.6
    self:frame()
end)

-- Of a system nobody holds, and of one the player doesn't know.
local UNOWNED, UNKNOWN = { 0.42, 0.47, 0.58 }, { 0.2, 0.22, 0.3 }
local WAR = { 1.0, 0.3, 0.26 }
local TILT, TURN = math.rad(35), 0.012
-- The links round the places of the story that are in view with them, and how far in the view goes at most.
local LINKS, CLOSEST = 4, 9

---Finds the part of the galaxy the story is about: every place in it, and some room round them.
function StoryFilmView:frame()
    local systems, places = self.data.graph.systems, { [self.film.here] = true }
    for _, step in ipairs(self.film.steps) do
        for _, entry in ipairs(step.entries) do if entry.place then places[entry.place] = true end end
    end
    for _, change in ipairs(self.film.ways) do places[change] = true end
    local least, most = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for id in pairs(places) do
        local s = systems[id]
        for i, v in ipairs(s and { s.x, s.y, s.z or 0 } or {}) do
            least[i], most[i] = math.min(least[i], v), math.max(most[i], v)
        end
    end
    if least[1] > most[1] then return end
    local reach = LINKS * self.data.medianLink
    self.middle = {}
    for i = 1, 3 do self.middle[i] = (least[i] + most[i]) * 0.5 end
    local dx, dy, dz = most[1] - least[1], most[2] - least[2], most[3] - least[3]
    reach = reach + 0.5 * math.sqrt(dx * dx + dy * dy + dz * dz)
    self.zoom = math.max(1, math.min(self.data.radius / reach, CLOSEST))
end

---@param dt number Real seconds
function StoryFilmView:update(dt)
    self.film:update(dt)
    self.yaw = self.yaw + dt * TURN
end

---The colour of a system's holder.
---@param owner integer 0 for nobody
---@return number r, number g, number b
function StoryFilmView:colorOf(owner)
    if owner == 0 then return UNOWNED[1], UNOWNED[2], UNOWNED[3] end
    return require("UI.HistoryTimelapse").factionColor(owner)
end

---@param x number
---@param y number
---@param w number
---@param h number
function StoryFilmView:drawGalaxy(x, y, w, h)
    local film, data = self.film, self.data
    local turn = film:turn()
    local dots = math.max(1, h / 420)
    self.map:draw(x, y, w, h, {
        yaw = self.yaw, tilt = TILT, tiltFlat = true, fixedFit = true, points = "small", glow = true, haze = true,
        backdrop = true, highlight = false, focusAt = self.middle, zoom = self.zoom,
        color = function(s)
            if not data:known(s.id) then return UNKNOWN[1], UNKNOWN[2], UNKNOWN[3] end
            local r, g, b = self:colorOf(film.owners[s.id] or 0)
            local before = turn < 1 and film.turned[s.id]
            if not before then return r, g, b end
            local r0, g0, b0 = self:colorOf(before)
            return r0 + (r - r0) * turn, g0 + (g - g0) * turn, b0 + (b - b0) * turn
        end,
        size = function(s)
            local stations = data:known(s.id) and film.stations[s.id] or 0
            return dots * (0.85 + math.min(stations, 30) / 24)
        end,
        linkColor = function(link)
            if not data:known(link.a) or not data:known(link.b) then
                return UNKNOWN[1], UNKNOWN[2], UNKNOWN[3], 0.35
            end
            local a, b = film.owners[link.a] or 0, film.owners[link.b] or 0
            if a == 0 or b == 0 then return nil, 0, 0, 0 end
            if a == b then
                local r, g, bb = self:colorOf(a)
                return r, g, bb, 0.85
            end
            if film.wars[CivModel.pairKey(a, b)] then return WAR[1], WAR[2], WAR[3], 0.9 end
            return nil, 0, 0, 0
        end,
    })
end

---The film as it is now, in the box.
---@param lookOf fun(e: StoryEntry): string, Color
function StoryFilmView:draw(x, y, w, h, lookOf)
    local k, film = MapStyle.scale, self.film
    self:drawGalaxy(x, y, w, h)
    local function at(id)
        local sx, sy = self.map:screenOf(id)
        if sx and sx > x + 8 * k and sx < x + w - 8 * k and sy > y + 8 * k and sy < y + h - 40 * k then return sx, sy end
    end
    ClipRect.Push(x, y, w, h)
    for _, way in ipairs(film.trail) do
        local ax, ay = self.map:screenOf(way[1])
        local bx, by = self.map:screenOf(way[2])
        if ax and bx then DrawEx.SimpleLine(ax, ay, bx, by, MapStyle.color(C.UpInk, 0.7), 2 * k) end
    end
    ClipRect.Pop()
    local taken = {}
    local hx, hy = at(film.here)
    if hx then DrawEx.Ring(hx, hy, 12 * k, MapStyle.color(C.UpInk, 0.9), true) end
    for i = #film.named, 1, -1 do
        local entry = film.named[i]
        local sx, sy = nil, nil
        if entry.place then sx, sy = at(entry.place) end
        if sx then
            local _, color = lookOf(entry)
            ScreenKit.tag(StoryWords.of(entry, self.model).label, 13, sx, sy + 18 * k, x, x + w, color, taken)
        end
    end
    MapStyle.outlined(StoryWords.hours(film:clock()), F.Number, 30, x + 24 * k, y + 44 * k, C.Ink.r, C.Ink.g, C.Ink.b, 1)
end

return StoryFilmView

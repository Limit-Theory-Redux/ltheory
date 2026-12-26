local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local LocalHistory = require("Shared.History.LocalHistory")
local HistoryTimelapse = require("UI.HistoryTimelapse")
local PromptLine = require("UI.PromptLine")
local ease = require("Modules.Cameras.Managers.CinematicShot").ease

local C, F = MapStyle.Color, MapStyle.Font
local max, min, floor = math.max, math.min, math.floor

-- Design: doc/script/history.md ("The end screen")

-- Seconds: the move in on the start system, and what the timelapse drew over the galaxy fading before it.
local MOVE, CLEAR_AWAY = 4.5, 1.2
-- The prompt, with the name of the button to press.
local PROMPT = "PRESS %s TO ENTER"
-- How far the galaxy moves aside for the story, as a share of the window; how bright what is out of reach stays.
local ASIDE, DIM = 0.3, 0.22
-- How far from the middle of the screen most of the systems in reach go, as a share of its height, and the
-- least and most the view moves in for it.
local REACH_ON_SCREEN, NEAR_SHARE, ZOOM_LEAST, ZOOM_MOST = 0.34, 0.8, 1.3, 7
-- The story's lines: when the first one comes, how long after each the next, and how long one takes.
local FIRST_LINE, NEXT_LINE, LINE_SECONDS = 1.6, 0.6, 1.1
-- A press before the story is told tells the rest this much faster.
local HURRY = 8
-- The prompt's way in, and the seconds it stands in a run nobody watches before the game begins by itself.
local PROMPT_SECONDS, UNATTENDED = 0.8, 3
-- The build's progress, which makes way for the prompt: its way in and out.
local WAITING_SECONDS = 0.5
-- Into the game: the screen goes black, stays so while the game's first frames are slower than `SMOOTH_FRAME`
-- seconds (at least `DARK_FRAMES`, at most `DARK_MOST` seconds), and the game comes up out of it.
local OUT, IN, SMOOTH_FRAME, DARK_FRAMES, DARK_MOST = 0.8, 1.4, 0.05, 4, 1.5

-- The story's column in design pixels: its left edge and width, the lines' sizes and heights.
local LEFT, WIDTH, INDENT = 96, 640, 60
local SHADE_STRIPS, SHADE_TO, SHADE_DARK = 48, 0.6, 0.94
local ROW_GAP = 26
-- The galaxy darkens under the prompt too, from here down, as a share of the window's height.
local FOOT_FROM, FOOT_DARK = 0.68, 0.85

local shade = Color(0, 0, 0, 1)

---The screen New Game ends on (doc/script/history.md): the view moves in on the start system and the
---systems in reach of it stay lit; beside them, line by line, what the history left there (`LocalHistory`),
---each event marked where it happened; and once the world is built, the prompt. The press at the prompt
---turns the screen black (`isDone`), and the game comes up out of it (`EnterScreen.arrive`).
---
---It draws the timelapse's galaxy and takes its presses. In a run nobody watches (`unattended`) it
---enters by itself.
---@class EnterScreen
---@field story LocalStory
---@overload fun(self: EnterScreen, timelapse: HistoryTimelapse, systemId: integer, unattended: boolean): EnterScreen
---@overload fun(timelapse: HistoryTimelapse, systemId: integer, unattended: boolean|nil): EnterScreen
local EnterScreen = Class("EnterScreen", function(self, timelapse, systemId, unattended)
    self.timelapse, self.system, self.unattended = timelapse, systemId, unattended == true
    local model = timelapse.model
    self.story = LocalHistory.of(model, timelapse.annals, timelapse.frames, systemId)
    self.name = LocalHistory.systemName(model, systemId)
    self.prompt = PromptLine(PROMPT:format(HistoryTimelapse.keyName()))
    self:write()
    self:chooseZoom()
    -- Seconds since it came, since the prompt did, and since the press that enters; nil before.
    self.age, self.prompted, self.leaving = 0, nil, nil
    self.hurried, self.black = false, false
    -- How much of the build's progress shows under the story.
    self.waiting = 0
    self.brightness = function(id)
        return self.story.hops[id] and 1 or 1 + (DIM - 1) * self.moved
    end
    self.moved = 0
end)

---The colour the map gives a faction now (its realm's head's, while the realms are on).
---@private
---@param id integer
---@return table rgb
function EnterScreen:colorOf(id)
    local frames = self.timelapse.frames
    return { HistoryTimelapse.factionColor(self.timelapse:holder(frames[#frames], id)) }
end

---The story as lines to draw, in the order they come. Each has a `kind`; `mark` is the system it marks on
---the map.
---@private
function EnterScreen:write()
    local model, story = self.timelapse.model, self.story
    local lines = {}
    local function add(line) lines[#lines + 1] = line end
    add({ kind = "name", caption = string.format("YEAR %d   ·   YOU START IN", floor(story.year)), text = self.name })
    local home = LocalHistory.homeText(model, story)
    if home then add({ kind = "home", text = home }) end
    if story.holder then
        local id = story.holder.faction
        add({ kind = "faction", name = LocalHistory.factionName(model, id), systems = story.holder.systems,
            color = self:colorOf(id), text = LocalHistory.holderText(model, story.holder) })
    end
    if #story.neighbours > 0 then
        add({ kind = "heading", text = LocalHistory.neighboursText(model, story):upper() })
    end
    for _, n in ipairs(story.neighbours) do
        add({ kind = "faction", name = LocalHistory.factionName(model, n.faction), systems = n.systems,
            color = self:colorOf(n.faction), text = LocalHistory.neighbourText(model, story, n), war = n.war ~= nil })
    end
    for _, e in ipairs(story.events) do
        add({ kind = "event", year = floor(e.event.year), text = LocalHistory.eventText(model, e.event),
            mark = e.place })
    end
    if story.place then
        add({ kind = "place", text = LocalHistory.placeText(model, story.place), mark = story.place.system })
    end
    for i, line in ipairs(lines) do line.at = FIRST_LINE + (i - 1) * NEXT_LINE end
    self.lines = lines
    self.toldAt = lines[#lines].at + LINE_SECONDS
end

---How far to move in: most of the systems in reach end up round the middle of the galaxy's part of the
---screen (`GalaxyMap:projector` with `fixedFit` fits the galaxy's farthest system into 95% of its height).
---@private
function EnterScreen:chooseZoom()
    local systems, x, y, z = self.timelapse.graph.systems, 0, 0, 0
    for _, s in ipairs(systems) do x, y, z = x + s.x, y + s.y, z + (s.z or 0) end
    x, y, z = x / #systems, y / #systems, z / #systems
    local start, whole, near = systems[self.system], 0, {}
    local function apart(s, ax, ay, az) return math.sqrt((s.x - ax) ^ 2 + (s.y - ay) ^ 2 + ((s.z or 0) - az) ^ 2) end
    for id, s in ipairs(systems) do
        whole = max(whole, apart(s, x, y, z))
        if self.story.hops[id] and id ~= self.system then near[#near + 1] = apart(s, start.x, start.y, start.z or 0) end
    end
    table.sort(near)
    local reach = near[max(1, floor(#near * NEAR_SHARE + 0.5))] or whole
    self.zoom = max(ZOOM_LEAST, min(ZOOM_MOST, REACH_ON_SCREEN * 2 * whole / (0.95 * max(reach, 1e-6))))
end

---Moves it on by `dt` real seconds; `ready` once the game's world is built.
---@param dt number
---@param ready boolean
function EnterScreen:update(dt, ready)
    local telling = self.age < self.toldAt
    self.age = self.age + dt * (self.hurried and telling and HURRY or 1)
    self.moved = ease(self.age / MOVE)
    self.waiting = max(0, min(1, self.waiting + (ready and -dt or dt) / WAITING_SECONDS))
    if self.leaving then
        self.leaving = self.leaving + dt
    elseif self.prompted then
        self.prompted = self.prompted + dt
        if self.unattended and self.prompted >= UNATTENDED then self:enter() end
    elseif ready and self.waiting == 0 and self.age >= self.toldAt then
        self.prompted = 0
    end
end

---The player's press: enters the game at the prompt; before it, tells the rest of the story faster.
function EnterScreen:press()
    if self.prompted then self:enter() else self.hurried = true end
end

---@private
function EnterScreen:enter()
    self.leaving = self.leaving or 0
end

---Whether the player entered and the screen has gone black: the game may take over.
---@return boolean
function EnterScreen:isDone() return self.black end

---How much is left of what the loading screen showed before it (its panels): 1 to 0.
---@return number
function EnterScreen:before() return 1 - ease(self.age / CLEAR_AWAY) end

---Draws the galaxy, moved in on the start system.
---@param w number
---@param h number
function EnterScreen:drawGalaxy(w, h)
    self.timelapse:draw(0, 0, w, h, { chrome = self:before(), hint = false, focus = self.system,
        focusAmount = self.moved, zoom = self.zoom ^ self.moved, aside = ASIDE * self.moved, fade = self.brightness,
        rings = 1 - self.moved })
end

---The story laid out for the window: each line's place, its text broken into rows.
---@private
function EnterScreen:layout(w, h)
    if self.laidW == w and self.laidH == h then return end
    self.laidW, self.laidH = w, h
    local k = MapStyle.scale
    local names, counts = 0, 0
    for _, line in ipairs(self.lines) do
        if line.kind == "faction" then
            if line.systems > 0 then
                line.count = string.format("%d system%s", line.systems, line.systems == 1 and "" or "s")
            end
            names = max(names, MapStyle.font(F.Medium, 18):getSize2(line.name).x)
            counts = max(counts, line.count and MapStyle.font(F.Regular, 16):getSize2(line.count).x or 0)
        end
    end
    self.countX = 20 * k + names + 24 * k
    self.stateX = self.countX + counts + 24 * k
    local y, last = 0, nil
    for _, line in ipairs(self.lines) do
        -- Room between the parts of the story.
        if last and line.kind ~= last and last ~= "name" and last ~= "heading" then y = y + 20 * k end
        last = line.kind
        line.y = y
        if line.kind == "name" then
            y = y + 104 * k
        elseif line.kind == "heading" then
            y = y + 27 * k
        elseif line.kind == "home" then
            line.rows = MapStyle.wrap(line.text, F.Regular, 19, WIDTH * k)
            y = y + #line.rows * ROW_GAP * k
        elseif line.kind == "faction" then
            local room = max(200 * k, (WIDTH + 60) * k - self.stateX)
            line.rows = line.text and MapStyle.wrap(line.text, F.Regular, 16, room) or {}
            y = y + max(1, #line.rows) * 22 * k + 7 * k
        else
            local face = line.kind == "place" and F.Italic or F.Regular
            line.rows = MapStyle.wrap(line.text, face, 17, (WIDTH - INDENT) * k)
            y = y + #line.rows * 23 * k + 9 * k
        end
    end
    self.top = max(40 * k, 0.44 * h - y / 2)
end

---@private
function EnterScreen:drawLine(line, x, alpha)
    local k, y = MapStyle.scale, self.top + line.y
    local function put(text, face, size, at, down, c)
        MapStyle.outlined(text, face, size, floor(x + at), floor(y + down * k), c.r, c.g, c.b, alpha, 0)
    end
    if line.kind == "name" then
        put(line.caption, F.Semibold, 14, 0, 14, C.Holo)
        put(line.text, F.Semibold, 56, 0, 72, C.Ink)
    elseif line.kind == "heading" then
        put(line.text, F.Semibold, 13, 0, 14, C.Ink3)
    elseif line.kind == "home" then
        for i, row in ipairs(line.rows) do put(row, F.Regular, 19, 0, 18 + (i - 1) * ROW_GAP, C.Ink2) end
    elseif line.kind == "faction" then
        DrawEx.SimpleRect(floor(x), floor(y + 5 * k), 9 * k, 9 * k, MapStyle.color(line.color, alpha))
        put(line.name, F.Medium, 18, 20 * k, 16, C.Ink)
        if line.count then put(line.count, F.Regular, 16, self.countX, 16, C.Ink3) end
        for i, row in ipairs(line.rows) do
            put(row, F.Regular, 16, self.stateX, 16 + (i - 1) * 22, line.war and C.DownInk or C.Ink2)
        end
    else
        if line.year then put(tostring(line.year), F.Number, 17, 0, 16, C.Holo) end
        local place = line.kind == "place"
        for i, row in ipairs(line.rows) do
            put(row, place and F.Italic or F.Regular, 17, INDENT * k, 16 + (i - 1) * 23, place and C.Gold or C.Ink2)
        end
    end
end

---Marks a line's system on the map: a ring that goes out as the line comes, one that stays, and its name.
---@private
function EnterScreen:drawMark(id, since, alpha, color, named, h)
    local x, y = self.timelapse.map:screenOf(id)
    if not x then return end
    local k = max(1, h / 720)
    local out = since / 1.6
    if out < 1 then
        DrawEx.Ring(x, y, (6 + 30 * ease(out)) * k, MapStyle.color(color, (1 - out) * alpha), true)
    end
    DrawEx.Ring(x, y, 8 * k, MapStyle.color(color, 0.7 * alpha))
    if named then
        MapStyle.outlined(LocalHistory.systemName(self.timelapse.model, id), F.Medium, 16, floor(x + 14 * k),
            floor(y - 8 * k), C.Ink2.r, C.Ink2.g, C.Ink2.b, alpha, 0)
    end
end

---The build's progress where the prompt comes: what is being built, over a thin line.
---@private
function EnterScreen:drawWaiting(w, h, label, fraction)
    local a = ease(self.waiting) * ease((self.age - 0.4) / 1)
    if a <= 0.002 then return end
    local k = MapStyle.scale
    local bw, y = 360 * k, 0.885 * h
    MapStyle.outlined(label, F.Regular, 16, floor(w / 2), floor(y), C.Ink3.r, C.Ink3.g, C.Ink3.b, a, 0.5)
    local x, thick = w / 2 - bw / 2, max(1, 2 * k)
    DrawEx.SimpleRect(x, y + 14 * k, bw, thick, MapStyle.color(C.Line, a))
    DrawEx.SimpleRect(x, y + 14 * k, bw * max(0, min(1, fraction)), thick, MapStyle.color(C.Holo, a))
end

---Draws the story and the prompt over the galaxy.
---@param w number
---@param h number
---@param label string What is being built, until the world is
---@param fraction number How much of it is
function EnterScreen:drawStory(w, h, label, fraction)
    self:layout(w, h)
    -- The story's side of the galaxy darkened, so it reads.
    local strip = w * SHADE_TO / SHADE_STRIPS
    for i = 0, SHADE_STRIPS - 1 do
        shade.a = SHADE_DARK * self.moved * (1 - ease((i + 0.5) / SHADE_STRIPS))
        DrawEx.SimpleRect(floor(i * strip), 0, floor((i + 1) * strip) - floor(i * strip), h, shade)
    end
    strip = h * (1 - FOOT_FROM) / SHADE_STRIPS
    for i = 0, SHADE_STRIPS - 1 do
        shade.a = FOOT_DARK * self.moved * ease((i + 0.5) / SHADE_STRIPS * 1.4)
        local top = floor(h * FOOT_FROM + i * strip)
        DrawEx.SimpleRect(0, top, w, floor(h * FOOT_FROM + (i + 1) * strip) - top, shade)
    end
    local named = { [self.system] = true }
    for _, line in ipairs(self.lines) do
        local since = self.age - line.at
        local alpha = ease(since / LINE_SECONDS)
        if alpha > 0 then
            if line.mark and line.mark ~= self.system then
                local color = line.kind == "place" and C.Gold or C.Ink
                self:drawMark(line.mark, since, alpha, color, not named[line.mark], h)
                named[line.mark] = true
            end
            self:drawLine(line, LEFT * MapStyle.scale, alpha)
        end
    end
    self:drawWaiting(w, h, label, fraction)
    if self.prompted then
        self.prompt:say(PROMPT:format(HistoryTimelapse.keyName()))
        self.prompt:draw(w / 2, 0.9 * h, h, self.prompted, ease(self.prompted / PROMPT_SECONDS))
    end
    if self.leaving then
        shade.a = ease(self.leaving / OUT)
        DrawEx.SimpleRect(0, 0, w, h, shade)
        self.black = self.leaving >= OUT
    end
end

-- Into the game -------------------------------------------------------------------------------------

-- The game coming up out of the black, while it does: the frames it has drawn, when the last one was, how
-- long it has been dark, and how far the black is gone.
local arrival = nil

---The game takes over from a black screen (`isDone`): it comes up out of it.
function EnterScreen.arrive()
    arrival = { frames = 0, at = Engine:getTime(), dark = 0, gone = 0 }
end

---How much of the game's picture the black still covers: 1 to 0.
---@return number
function EnterScreen.cover() return arrival and 1 - ease(arrival.gone) or 0 end

---Draws the black over the game's picture, while there is any.
---@param w number
---@param h number
function EnterScreen.drawArrival(w, h)
    if not arrival then return end
    local now = Engine:getTime()
    local dt = now - arrival.at
    arrival.at, arrival.frames = now, arrival.frames + 1
    -- Not drawn for a while (the map or a menu was opened over it): it is over.
    if arrival.frames > DARK_FRAMES and dt > DARK_MOST then
        arrival = nil
        return
    end
    if arrival.gone == 0 and (arrival.frames <= DARK_FRAMES or (dt > SMOOTH_FRAME and arrival.dark < DARK_MOST)) then
        arrival.dark = arrival.dark + dt
    else
        arrival.gone = arrival.gone + min(dt, SMOOTH_FRAME) / IN
    end
    shade.a = EnterScreen.cover()
    DrawEx.SimpleRect(0, 0, w, h, shade)
    if arrival.gone >= 1 then arrival = nil end
end

return EnterScreen

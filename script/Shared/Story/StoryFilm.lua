local PlayRecorder = require("Shared.Story.PlayRecorder")
local StoryDefs = require("Shared.Definitions.StoryDefs")

-- Design: doc/script/story.md ("The film")

local What = PlayRecorder.What
local Film = StoryDefs.Film

---@class StoryStep
---@field at number Seconds of play
---@field changes integer[][] { what, id, value } each
---@field entries StoryEntry[]
---@field weight number Its share of the film
---@field starts number Seconds into the film

---What a step weighs: with something the player did, with a border or a war, or with new stations only.
---@param step StoryStep
---@return number
local function weightOf(step)
    if #step.entries > 0 then return Film.weight.entry end
    for _, change in ipairs(step.changes) do
        if change[1] ~= What.Stations then return Film.weight.map end
    end
    return Film.weight.stations
end

---The steps, in the order of play: an entry each, or the changes of one look. More than the film has time for are
---put together with their neighbours.
---@param changes PlayChange[]
---@param values integer[] What each change changed to
---@param entries StoryEntry[]
---@return StoryStep[]
local function stepsOf(changes, values, entries)
    local steps, c, e = {}, 1, 1
    while c <= #changes or e <= #entries do
        local change, entry = changes[c], entries[e]
        if entry and (not change or entry.at < change[1]) then
            steps[#steps + 1] = { at = entry.at, changes = {}, entries = { entry } }
            e = e + 1
        else
            local step = { at = change[1], changes = {}, entries = {} }
            while changes[c] and changes[c][1] == step.at do
                step.changes[#step.changes + 1] = { changes[c][2], changes[c][3], values[c] }
                c = c + 1
            end
            steps[#steps + 1] = step
        end
    end
    local most = math.floor(Film.most / Film.leastStep)
    if #steps > most then
        local fewer = {}
        for i, step in ipairs(steps) do
            local k = math.floor((i - 1) * most / #steps) + 1
            local into = fewer[k] or { changes = {}, entries = {} }
            fewer[k], into.at = into, step.at
            for _, change in ipairs(step.changes) do into.changes[#into.changes + 1] = change end
            for _, entry in ipairs(step.entries) do into.entries[#into.entries + 1] = entry end
        end
        steps = fewer
    end
    for _, step in ipairs(steps) do step.weight = weightOf(step) end
    return steps
end

---The player's time as a film: the map as it was when the recording began, and step by step what changed and what they
---did. Quiet time between two steps is skipped. The start is worked out from today's map by taking every change back
---(`PlayRecorder`). It holds what the map shows now; drawing is `StoryFilmView`'s. Plain data.
---@class StoryFilm
---@field steps StoryStep[]
---@field seconds number How long it runs
---@field owners integer[] Who holds each system at this moment of it, 0 for nobody
---@field stations integer[]
---@field wars table<number, true>
---@field here integer The system the player is in
---@field trail integer[][] The ways they went up to now, from and to
---@field ways integer[] Every system they were in, over the whole film
---@field turned table<integer, integer> The systems this step gave to another, with who held them before
---@field named StoryEntry[] The latest entries, the newest last
---@field done boolean
---@overload fun(model: CivModel, changes: PlayChange[], entries: StoryEntry[], here: integer, now: number): StoryFilm
local StoryFilm = Class("StoryFilm", function(self, model, changes, entries, here, now)
    self.owners, self.stations, self.wars, self.here = PlayRecorder.now(model, here)
    -- Back to the start; what is taken back is what the step puts on again.
    local values = {}
    for i = #changes, 1, -1 do values[i] = self:put(changes[i][2], changes[i][3], changes[i][4]) end
    self.steps = stepsOf(changes, values, entries)
    self.ways = {}
    for i, change in ipairs(changes) do
        if change[2] == What.Here then
            self.ways[#self.ways + 1] = change[4]
            self.ways[#self.ways + 1] = values[i]
        end
    end
    self.from, self.to = self.steps[1] and self.steps[1].at or now, now
    self.seconds = math.max(Film.least, math.min(#self.steps * Film.step, Film.most))
    local weight = 0
    for _, step in ipairs(self.steps) do weight = weight + step.weight end
    local at = 0
    for _, step in ipairs(self.steps) do
        step.starts = at
        at = at + step.weight / weight * self.seconds
    end
    self.trail, self.turned, self.named = {}, {}, {}
    self.step, self.elapsed, self.done = 0, 0, #self.steps == 0
end)

---Sets a value of the map; returns the one it had.
---@param what integer A `PlayRecorder.What`
---@param id integer
---@param value integer
---@return integer old
function StoryFilm:put(what, id, value)
    local old
    if what == What.Owner then
        old, self.owners[id] = self.owners[id] or 0, value
    elseif what == What.Stations then
        old, self.stations[id] = self.stations[id] or 0, value
    elseif what == What.War then
        old, self.wars[id] = self.wars[id] and 1 or 0, value == 1 or nil
    else
        old, self.here = self.here, value
    end
    return old
end

---Plays on; `done` some seconds after the last step.
---@param dt number Real seconds
function StoryFilm:update(dt)
    self.elapsed = self.elapsed + dt
    while self.steps[self.step + 1] and self.steps[self.step + 1].starts <= self.elapsed do
        self.step = self.step + 1
        local step = self.steps[self.step]
        self.turned = {}
        for _, change in ipairs(step.changes) do
            local old = self:put(change[1], change[2], change[3])
            if change[1] == What.Owner then self.turned[change[2]] = old end
            if change[1] == What.Here then self.trail[#self.trail + 1] = { old, change[3] } end
        end
        for _, entry in ipairs(step.entries) do self.named[#self.named + 1] = entry end
        while #self.named > Film.named do table.remove(self.named, 1) end
    end
    self.done = self.elapsed >= self.seconds + Film.hold
end

---How far a system that changed hands is to its new colour, 0 to 1.
---@return number
function StoryFilm:turn()
    local step = self.steps[self.step]
    return step and math.min(1, (self.elapsed - step.starts) / Film.blendS) or 1
end

---The time of play the film is at.
---@return number seconds
function StoryFilm:clock()
    local step, next = self.steps[self.step], self.steps[self.step + 1]
    if not step then return self.from end
    local at, starts = next and next.at or self.to, next and next.starts or self.seconds
    return step.at + (at - step.at) * math.min(1, (self.elapsed - step.starts) / math.max(starts - step.starts, 1e-3))
end

return StoryFilm

local StoryDefs = require("Shared.Definitions.StoryDefs")

-- Design: doc/script/story.md ("The entries")

---What the player did and what happened to them, in the lives they lived. An entry holds facts, no text (`StoryWords`).
---The first of everything, stations, lost ships, ranks, finds and large fights stay for good; small things of a kind
---become one entry with a number. Plain data.
---@class StoryList
---@field lives StoryLife[]
---@field entries StoryEntry[] The latest last
---@overload fun(self: StoryList): StoryList class internal
---@overload fun(): StoryList class external
local StoryList = Class("StoryList", function(self)
    self.lives, self.entries = {}, {}
    ---@type table<string, true> What happened once already, by kind and `what`
    self.seen = {}
end)

---@class StoryLife A chapter: who the player was
---@field name string
---@field from number Seconds of play
---@field till number|nil When it ended

---@class StoryFacts
---@field place integer|nil The system
---@field what string|nil Which of its kind: a ship's kind, a job's, whom a shot-down ship belonged to
---@field name string|nil The ship, the station, the person or the thing it is about
---@field who string|nil The person beside it: a lost ship's captain, the one whose ships are taken over
---@field realm integer|nil The history's faction it is about
---@field by string|nil Who did it, as named on the day
---@field big boolean|nil
---@field lost integer|nil Ships lost, of both sides
---@field won boolean|nil How a fight ended; nil when nobody won
---@field died boolean|nil Whether a lost ship's captain died with it
---@field down boolean|nil A rank lost, not won

---@class StoryEntry: StoryFacts
---@field kind string A key of `StoryDefs.Kinds`
---@field at number Seconds of play, of the latest one
---@field life integer
---@field n integer How many it stands for
---@field first boolean|nil The first one ever of its kind and `what`

---Begins a life; the one before ends with it, if it did not already.
---@param name string
---@param now number
function StoryList:begin(name, now)
    self:finish(now)
    self.lives[#self.lives + 1] = { name = name, from = now }
end

---Ends the life under way.
---@param now number
function StoryList:finish(now)
    local life = self.lives[#self.lives]
    if life and not life.till then life.till = now end
end

---Whether something of the kind happened before.
---@param kind string
---@param what string|nil
---@return boolean
function StoryList:knows(kind, what) return self.seen[kind .. ":" .. (what or "")] == true end

---@param kind string
---@param what string|nil
function StoryList:note(kind, what) self.seen[kind .. ":" .. (what or "")] = true end

---@param e StoryEntry
---@param facts StoryFacts
---@param join string[]
local function alike(e, facts, join)
    for _, key in ipairs(join) do
        if e[key] ~= facts[key] then return false end
    end
    return true
end

---Adds one to the entry it belongs to, which becomes the latest.
local function grow(entries, i, n, lost, at)
    local e = table.remove(entries, i)
    e.n, e.at = e.n + n, math.max(e.at, at)
    e.lost = (e.lost or lost) and (e.lost or 0) + (lost or 0) or nil
    local to = #entries
    while to > 0 and entries[to].at > e.at do to = to - 1 end
    table.insert(entries, to + 1, e)
    return e
end

---Takes something in: a new entry, or one more of the entry it belongs to.
---@param kind string A key of `StoryDefs.Kinds`
---@param facts StoryFacts
---@param now number Seconds of play
---@return StoryEntry|nil entry Nil before the first life began
function StoryList:add(kind, facts, now)
    local def, life = StoryDefs.Kinds[kind], #self.lives
    if life == 0 then return nil end
    local entries, first = self.entries, not self:knows(kind, facts.what)
    self:note(kind, facts.what)
    local big = def.big or first or facts.big or nil
    if not big then
        for i = #entries, 1, -1 do
            local e = entries[i]
            if e.life ~= life or def.joinS and now - e.at > def.joinS then break end
            if e.kind == kind and not e.big and alike(e, facts, def.join) then
                return grow(entries, i, 1, facts.lost, now)
            end
        end
    end
    local entry = { kind = kind, at = now, life = life, n = 1, first = first or nil }
    for key, value in pairs(facts) do entry[key] = value end
    entry.big = big
    entries[#entries + 1] = entry
    if #entries > StoryDefs.Entries then self:makeRoom() end
    return entry
end

---Makes room: the oldest small entries go into a later one of the same life, kind and realm, wherever it happened;
---the oldest without one are dropped. A big one always stays.
function StoryList:makeRoom()
    local entries, room = self.entries, math.floor(StoryDefs.Entries * StoryDefs.Room)
    local i = 1
    while #entries > room and i <= #entries do
        local e, into = entries[i], nil
        for j = i + 1, e.big and 0 or #entries do
            local other = entries[j]
            if other.life ~= e.life then break end
            if not other.big and other.kind == e.kind and other.what == e.what and other.realm == e.realm then
                into = other
                break
            end
        end
        if into then
            table.remove(entries, i)
            into.n = into.n + e.n
            into.lost = (into.lost or e.lost) and (into.lost or 0) + (e.lost or 0) or nil
            if into.place ~= e.place then into.place = nil end
        else
            i = i + 1
        end
    end
    i = 1
    while #entries > room and i <= #entries do
        if entries[i].big then i = i + 1 else table.remove(entries, i) end
    end
end

---What a save keeps.
---@return table
function StoryList:data()
    local seen = {}
    for key in pairs(self.seen) do seen[#seen + 1] = key end
    table.sort(seen)
    return { lives = self.lives, entries = self.entries, seen = seen }
end

---@param data table
function StoryList:load(data)
    self.lives, self.entries, self.seen = {}, {}, {}
    for _, life in ipairs(type(data.lives) == "table" and data.lives or {}) do
        if type(life) == "table" and type(life.name) == "string" and type(life.from) == "number" then
            self.lives[#self.lives + 1] = life
        end
    end
    for _, e in ipairs(type(data.entries) == "table" and data.entries or {}) do
        if type(e) == "table" and StoryDefs.Kinds[e.kind] and type(e.at) == "number" and self.lives[e.life] then
            e.n = type(e.n) == "number" and e.n or 1
            self.entries[#self.entries + 1] = e
        end
    end
    for _, key in ipairs(type(data.seen) == "table" and data.seen or {}) do
        if type(key) == "string" then self.seen[key] = true end
    end
end

return StoryList

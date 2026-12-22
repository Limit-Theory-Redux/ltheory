-- The benchmark tour's progress on screen: how long it has run and how long it should take in all
-- ("Benchmark 1:23 of ~10:05"), and under that the leg it is on ("Leg 3/10: Asteroid belt"; in the
-- showcase the trips between places count as legs). The total adds up how long each leg took in the
-- last run of the same kind and seed (tour/times-<kind>-<seed>.txt in the game's files folder,
-- written at the end of every run): it holds for the same machine and settings. A first run shows no
-- total.
local DrawEx = require("UI.DrawEx")

local Progress = {}
Progress.__index = Progress

local FONT, SIZE = "Unageo-Medium", 14

---@param kind string The run's kind (`tourKind.file`)
---@param seed integer
---@return string
local function timesPath(kind, seed)
    return string.format("%stour/times-%s-%d.txt", Config.paths.files, kind, seed)
end

---Each leg's seconds in the last run, by name; nil when there was none.
---@param path string
---@return table<string, number>|nil
local function readTimes(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local times = {}
    for line in file:lines() do
        local name, seconds = line:match("^(%S+) ([%d%.]+)")
        if name then times[name] = tonumber(seconds) end
    end
    file:close()
    return times
end

---Minutes and seconds.
---@param seconds number
---@return string
local function clock(seconds)
    seconds = math.max(0, math.floor(seconds + 0.5))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

---@param label string What the time line calls the run ("Benchmark")
---@param kind string The run's kind, for its times' file
---@param seed integer
---@param legs table[] The run's legs, in order
---@return table
function Progress.new(label, kind, seed, legs)
    local path = timesPath(kind, seed)
    return setmetatable({ label = label, path = path, legs = legs, startedAt = Engine:getTime(), took = {},
        last = readTimes(path) }, Progress)
end

---Records how long a leg took: 0 for one skipped.
---@param leg table
---@param seconds number
function Progress:legEnded(leg, seconds)
    self.took[leg.name] = seconds
end

---Writes each leg's time for the next run's estimate, keeping the last run's for legs this one left
---out (LTHEORY_TOUR_LEGS).
function Progress:save()
    local times = {}
    for name, seconds in pairs(self.last or {}) do times[name] = seconds end
    for name, seconds in pairs(self.took) do times[name] = seconds end
    Directory.Create(Config.paths.files .. "tour/")
    local file = io.open(self.path, "w")
    if not file then return end
    local names = {}
    for name in pairs(times) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do file:write(string.format("%s %.1f\n", name, times[name])) end
    file:close()
end

---The lines: the time so far and the expected total when the last run's times are known; the leg,
---with what the leg tells of itself ("Leg 4/10: Battle (48 vs 48)").
---@param index integer The running leg's (0 before the first)
---@param legStartedAt number|nil When the running leg started (`Engine:getTime`)
---@param detail string|nil The leg's few words (`leg.detail`)
---@return string time, string|nil leg
function Progress:lines(index, legStartedAt, detail)
    local now = Engine:getTime()
    local elapsed = now - self.startedAt
    local text = self.label .. " " .. clock(elapsed)
    if self.last then
        -- What is left: the running leg's expected time past what it has run, and the legs after it.
        local left = 0
        for i = math.max(index, 1), #self.legs do
            local expected = self.last[self.legs[i].name] or 0
            if i == index and legStartedAt then expected = math.max(0, expected - (now - legStartedAt)) end
            left = left + expected
        end
        text = text .. " of ~" .. clock(elapsed + left)
    end
    local leg = self.legs[index]
    if not leg then return text end
    local title = detail and string.format("%s (%s)", leg.title, detail) or leg.title
    return text, string.format("Leg %d/%d: %s", index, #self.legs, title)
end

---A line of text centred across the window at `y`, with its shadow.
local function centred(text, y, w)
    DrawEx.TextAlpha(FONT, text, SIZE, 1, y + 1, w, 20, 0, 0, 0, 0.8, 0.5, 0.5)
    DrawEx.TextAlpha(FONT, text, SIZE, 0, y, w, 20, 1, 1, 1, 0.9, 0.5, 0.5)
end

---Draws the lines at the top of the window, over whatever the game drew; a shadow under each keeps
---it readable on bright fog.
---@param index integer
---@param legStartedAt number|nil
---@param detail string|nil
function Progress:draw(index, legStartedAt, detail)
    local time, leg = self:lines(index, legStartedAt, detail)
    local w = Window:width()
    centred(time, 10, w)
    if leg then centred(leg, 30, w) end
end

return Progress

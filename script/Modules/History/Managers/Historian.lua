local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/history.md

---@class HistoryProcess
---@field name string
---@field restrict fun(self: HistoryProcess, state: table) Reads its quantities from the entities into `state`
---@field measure fun(self: HistoryProcess, before: table, after: table, seconds: number)|nil Takes its rates from a spell
---@field safeStep fun(self: HistoryProcess, state: table): number|nil The longest step its quantities stay valid over
---@field project fun(self: HistoryProcess, state: table, seconds: number)|nil Steps its quantities forward
---@field events fun(self: HistoryProcess, state: table, from: number, to: number, historian: Historian)|nil Draws its events over a step
---@field lift fun(self: HistoryProcess, state: table)|nil Writes its quantities back into the entities

---Runs a star system's history (doc/script/history.md): spells of the real systems, then a projection
---of the slow quantities over a long step, again and again. The game runs the spells: `update` is
---called every frame with the economy clock and, after `settleS` of settling and `spellS` of a spell,
---asks each registered process (`HistoryProcess`) for its rates, chooses a step (at most `maxStepS`,
---shortened to what every process says its quantities stay valid over, at least `minStepS`), projects
---the quantities over it, draws the processes' events, writes the new state into the entities and
---moves the economy clock on by the step. The events and a summary at each step are its log.
---@class Historian
local Historian = Class("Historian", function(self, options)
    options = options or {}
    self.settleS = options.settleS or 1800
    self.spellS = options.spellS or 3600
    self.maxStepS = options.maxStepS or 365 * 86400
    self.minStepS = options.minStepS or 3600
    ---@type HistoryProcess[]
    self.processes = {}
    self.rng = RNG.Create(options.seed or 1)
    ---@type { time: number, text: string }[]
    self.log = {}
    self.onLog = options.onLog
    self.phase = "settle"
    self.phaseStart = nil
    -- Real time, for the log: where a history spends it.
    self.realStart = TimeStamp.Now()
    self.before = nil
    self.steps = 0
end)

---@param process HistoryProcess
function Historian:register(process)
    self.processes[#self.processes + 1] = process
end

---Logs a line of the history at the economy time now.
---@param text string
function Historian:note(text, ...)
    if select("#", ...) > 0 then text = string.format(text, ...) end
    local entry = { time = MarketplaceSystem:now(), text = text }
    self.log[#self.log + 1] = entry
    if self.onLog then self.onLog(entry) end
end

---The slow quantities now, as every process reads them.
---@return table
function Historian:restrict()
    local state = { time = MarketplaceSystem:now() }
    for _, process in ipairs(self.processes) do process:restrict(state) end
    return state
end

---Follows the spell; at its end, projects a step. Call every frame.
function Historian:update()
    local now = MarketplaceSystem:now()
    self.phaseStart = self.phaseStart or now
    if self.phase == "settle" then
        if now - self.phaseStart < self.settleS then return end
        self.before = self:restrict()
        self.phase, self.phaseStart = "spell", now
    elseif now - self.phaseStart >= self.spellS then
        self:note("spell done (real %.1f s since the start)", self.realStart:getElapsed())
        self:advance(self.before, self:restrict())
        self.phase, self.phaseStart = "settle", MarketplaceSystem:now()
    end
end

---Takes the processes' rates from the spell between `before` and `after`, and projects a step.
---@param before table
---@param after table
function Historian:advance(before, after)
    local advanceStart = TimeStamp.Now()
    local seconds = after.time - before.time
    for _, process in ipairs(self.processes) do
        if process.measure then process:measure(before, after, seconds) end
    end
    local step = self.maxStepS
    for _, process in ipairs(self.processes) do
        local safe = process.safeStep and process:safeStep(after)
        if safe then step = math.min(step, safe) end
    end
    step = math.max(self.minStepS, step)
    local from = after.time
    for _, process in ipairs(self.processes) do
        if process.project then process:project(after, step) end
    end
    for _, process in ipairs(self.processes) do
        if process.events then process:events(after, from, from + step, self) end
    end
    for _, process in ipairs(self.processes) do
        if process.lift then process:lift(after) end
    end
    MarketplaceSystem.time = MarketplaceSystem.time + step
    self.steps = self.steps + 1
    self:note("step %d: %.1f days ahead (real %.1f s since the start, %.2f s in this advance)", self.steps,
        step / 86400, self.realStart:getElapsed(), advanceStart:getElapsed())
end

return Historian

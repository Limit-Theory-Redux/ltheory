-- History testbed: the game's star system and its planned economy (as Testbeds/EconomySim) run for
-- simulated years by a `Historian` (doc/script/history.md): spells of the real game, the slow
-- quantities projected between them (credits, ore), ships wearing out. Logs the history's events and
-- a summary each simulated year (also to LTHEORY_HISTORY_LOG), and the economy's samples go on into
-- LTHEORY_ECONOMY_LOG across the jumps.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_HISTORY_YEARS=100 ./bin/ltr.exe Testbeds/History
--
-- Environment (all optional; and those of Testbeds/EconomySim):
--   LTHEORY_HISTORY_YEARS   simulated years to run (default 10)
--   LTHEORY_HISTORY_DAYS    instead of years: days to run (for checking the projection)
--   LTHEORY_HISTORY_STEP    the longest step between spells, in days (default 365)
--   LTHEORY_HISTORY_SPELL   a spell's seconds of measuring (default 3600), after LTHEORY_HISTORY_SETTLE
--   LTHEORY_HISTORY_SETTLE  seconds of settling after a step (default 1800)
--   LTHEORY_HISTORY_LOG     a text file for the history's log
-- Design: doc/script/history.md

local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local History           = require('Modules.History')
local EconomySim        = require('States.App.Tests.Testbeds.EconomySim')

---@class HistoryTestbed: EconomySimTestbed
local HistoryTest = Subclass("HistoryTestbed", EconomySim)

local YEAR_S = 365 * 86400
local DAYS = tonumber(os.getenv('LTHEORY_HISTORY_DAYS'))
local RUN_S = DAYS and DAYS * 86400 or (tonumber(os.getenv('LTHEORY_HISTORY_YEARS')) or 10) * YEAR_S
-- Summaries a simulated year, or a day in a run of days.
local SUMMARY_S = DAYS and 86400 or YEAR_S

function HistoryTest:onInit()
    EconomySim.onInit(self)
    local logPath = os.getenv('LTHEORY_HISTORY_LOG')
    self.logFile = logPath and io.open(logPath, "w")
    self.historian = History.Historian({
        maxStepS = (tonumber(os.getenv('LTHEORY_HISTORY_STEP')) or 365) * 86400,
        spellS = tonumber(os.getenv('LTHEORY_HISTORY_SPELL')) or 3600,
        settleS = tonumber(os.getenv('LTHEORY_HISTORY_SETTLE')) or 1800,
        seed = self.autostartSeed,
        onLog = function(entry) self:writeLog(entry.time, entry.text) end,
    })
    self.historian:register(History.Processes.Credits())
    self.historian:register(History.Processes.Ore())
    self.historian:register(History.Processes.Stock())
    self.historian:register(History.Processes.ShipWear())
    self.historian:register(History.Processes.Loss())
    -- Last: it buys from the credits and hulls the others have lifted.
    self.historian:register(History.Processes.Fleet())
    self.nextSummary = SUMMARY_S
    self.realStart = TimeStamp.Now()
end

---@param time number Economy seconds
---@param text string
function HistoryTest:writeLog(time, text)
    local line = string.format("%8.2f y  %s", time / YEAR_S, text)
    Log.Info("History: %s", line)
    if self.logFile then
        self.logFile:write(line, "\n")
        self.logFile:flush()
    end
end

---A summary of the economy now: credits, ships, how the stations fare (from the sampler's last sample).
function HistoryTest:summary()
    local last = self.sampler.last
    if not last then return end
    local broke = 0
    local AccountManager = require('Modules.Economy.Managers.AccountManager')
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if AccountManager:balanceOf(station.entity) < 100 then broke = broke + 1 end
    end
    self:writeLog(MarketplaceSystem:now(), string.format(
        "summary: stations %.0f cr, all %.0f cr, %d ships, %d trips so far, %d stations broke, real %.0f s",
        last.stationCredits, last.allCredits, #SpawnerSystem:getAgents(), last.trips, broke,
        self.realStart:getElapsed()))
end

---@param data EventData
function HistoryTest:onPreSim(data)
    EconomySim.onPreSim(self, data)
    if not self.playerShip or self.historyDone then return end
    self.historian:update()
    local now = MarketplaceSystem:now()
    while now >= self.nextSummary do
        self:summary()
        self.nextSummary = self.nextSummary + SUMMARY_S
    end
    if now >= RUN_S then
        self.historyDone = true
        self:summary()
        if self.logFile then self.logFile:close() end
        self.sampler:finish()
        self:quit()
    end
end

return HistoryTest

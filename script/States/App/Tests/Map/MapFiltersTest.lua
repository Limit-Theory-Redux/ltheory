-- The map's legend filters, all of them: starts the Galaxy scenario with its economy and everything
-- known, opens the map, and in each set of modes (the map's, then Command's) goes through every mode's
-- legend at the galaxy and then in the player's system, filtering by each entry for a few frames and
-- clearing the filter. The map must draw through every filter (no error) and each filter must hold
-- while it is set.
---@class MapFiltersTest: LimitTheoryRedux
local Game = require('States.App.LTheoryRedux')
local Scenarios = require('Config.Scenarios')

---@class MapFiltersTest: LimitTheoryRedux
local MapFiltersTest = Subclass("MapFiltersTest", Game)

-- Frames before the map opens: the economy's ships take their first jobs.
local SETTLE_FRAMES = 600
-- Frames each filter shows; frames for the camera to move between the galaxy and the system.
local FILTER_FRAMES, MOVE_FRAMES = 3, 30
-- The sets of modes, in turn.
local SETS = { "map", "command" }

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "everything"
MapFiltersTest.autostartScenario = scenario
MapFiltersTest.autostartSeed = 19

function MapFiltersTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MapFiltersTest: FAILED: " .. what, ...)
    end
    return ok
end

function MapFiltersTest:finish()
    Log.Info("MapFiltersTest: %d filters, %d checks passed, %d failed", self.filtered or 0, self.passed or 0,
        self.failed or 0)
    self:setMapMode(0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Every (mode, key) the legends offer in this view: at the galaxy or in the system.
local function filtersOf(map, inSystem)
    local list = {}
    for index, mode in ipairs(map.modes) do
        local ok, legend
        if inSystem then
            ok, legend = pcall(mode.systemLegend or function() return {} end, map)
        else
            ok, legend = pcall(function() return mode.legend and map.data.count > 0 and mode.legend(map.data) or {} end)
        end
        if ok then
            for _, entry in ipairs(legend or {}) do
                if entry.key ~= nil then list[#list + 1] = { mode = index, key = entry.key, label = entry.label } end
            end
        else
            list[#list + 1] = { mode = index, error = tostring(legend) }
        end
    end
    return list
end

---The next set of modes, from the galaxy; done after the last.
function MapFiltersTest:nextSet(map)
    self.set = self.set + 1
    if not SETS[self.set] then return self:finish() end
    -- The menu's tab sets the map's modes (its Map tab or Command).
    require("Modules.Map.GameMenu").show(SETS[self.set])
    local x, y, z = map:systemCenter()
    map.camera:set(x, y, z, (map.sysRadius or 1) * 60)
    self.phase, self.frames = "toGalaxy", 0
end

function MapFiltersTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local map = self.mapOpen and self:map()
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:setMapMode(2)
        self.mapOpen = true
        map = self:map()
        map:select({ system = map.here })
        map.follow = nil
        self.set = 0
        self:nextSet(map)
    elseif self.phase == "toGalaxy" or self.phase == "toSystem" then
        if self.frames < MOVE_FRAMES then return end
        self:check(map.modeSet == SETS[self.set], "the map shows the %s modes (%s)", SETS[self.set], map.modeSet)
        local inSystem = self.phase == "toSystem"
        self.inSystem = inSystem
        self.list, self.index, self.frames = filtersOf(map, inSystem), 0, FILTER_FRAMES
        Log.Info("MapFiltersTest: %s: %d filters %s", map.modeSet, #self.list,
            inSystem and "in the system" or "at the galaxy")
        self:check(#self.list > 0, "the legends offer filters %s", inSystem and "in the system" or "at the galaxy")
        self.phase = "filters"
    elseif self.phase == "filters" then
        local current = self.list[self.index]
        if current and self.frames == FILTER_FRAMES then
            self:check(map.filter.key == current.key, "%s mode %d %s: the filter %s holds", map.modeSet, current.mode,
                self.inSystem and "in the system" or "at the galaxy", tostring(current.label))
        end
        if self.frames < FILTER_FRAMES then return end
        self.index, self.frames = self.index + 1, 0
        local nextOne = self.list[self.index]
        if not nextOne then
            map:setFilter(nil)
            if self.inSystem then return self:nextSet(map) end
            -- Into the player's system.
            local x, y, z = map:systemCenter()
            map.camera:set(x, y, z, (map.sysRadius or 1) * 0.4)
            self.phase, self.frames = "toSystem", 0
            return
        end
        if nextOne.error then
            self:check(false, "mode %d: its legend builds (%s)", nextOne.mode, nextOne.error)
            return
        end
        if map.mode ~= nextOne.mode then map:setMode(nextOne.mode) end
        map:setFilter(nextOne.key)
        self.filtered = (self.filtered or 0) + 1
    end
end

return MapFiltersTest

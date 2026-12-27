-- The map's legend filters, all of them: starts the Galaxy scenario with its economy and everything
-- known, opens the map, and in each set of modes (the map's, then Command's) goes through every mode's
-- legend at the galaxy and then in the player's system, filtering by each entry for a few frames and
-- clearing the filter. The map must draw through every filter (no error) and each filter must hold
-- while it is set. First the jump lines: a link with a closed, a damaged or no gate draws its own way,
-- and a route draws over them.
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

---The jump lines by their gates (`MapBuffer`): the texels of links made closed, damaged and gateless,
---and of a route over them.
function MapFiltersTest:checkGates(map)
    local gates = require("Modules.Travel.Managers.GateManager").gates
    local MapStyle = require("Modules.Map.MapStyle")
    local graph = map.data.graph
    local picked = {}
    for j, link in ipairs(graph.links) do
        if link.kind ~= "stable" and gates:crossable(link.a, link.b) and #picked < 4 then picked[#picked + 1] = j end
    end
    if not self:check(#picked == 4, "the galaxy has four links to fly (%d)", #picked) then return end
    ---The colour, width and dash written for link `j`.
    local function texels(j)
        local buf, f = map.galaxyBuffer, (map.linkBase + (j - 1) * 4) * 4
        return { r = buf[f + 4], g = buf[f + 5], a = buf[f + 7], width = buf[f + 8], dash = buf[f + 10] }
    end
    local function near(a, b) return math.abs(a - b) < 1e-3 end
    local states = { "closed", "damaged", "none" }
    for i, state in ipairs(states) do gates.byLink[picked[i]][1].state = state end
    map:writeStyles(false)
    for i, state in ipairs({ "closed", "damaged" }) do
        local t, c = texels(picked[i]), MapStyle.GateStates[state].color
        self:check(near(t.r, c[1]) and near(t.g, c[2]), "a link with a %s gate shows in its colour", state)
    end
    self:check(texels(picked[1]).dash > 0 and texels(picked[2]).dash == 0, "a closed link is dashed, a damaged one not")
    local none, open = texels(picked[3]), texels(picked[4])
    self:check(none.dash > 0 and none.a < open.a, "a link without a gate is faint and dashed (%.2f, %.2f)", none.a, open.a)
    self:check(open.dash == 0 and open.a >= 0.6, "a link to fly is clear (%.2f)", open.a)
    for _, state in ipairs({ "closed", "damaged", "none", "active" }) do
        self:check(map.linkStates[state], "the key lists the %s look", state)
    end
    for i = 1, #states do gates.byLink[picked[i]][1].state = "active" end
    -- A route over the lines.
    local there
    for _, gate in ipairs(gates.bySystem[map.here]) do
        if gates:crossable(map.here, gate.toward) then there = gate.toward end
    end
    local selected = map.selected
    map:select({ system = there })
    map:writeStyles(false)
    local route = map.route
    local over = route ~= nil and #route >= 2
    for j, link in ipairs(graph.links) do
        if over and ((link.a == route[1] and link.b == route[2]) or (link.b == route[1] and link.a == route[2])) then
            over = near(texels(j).width, 2.6)
        end
    end
    self:check(over, "the route draws over its links")
    map:select(selected)
    map:writeStyles(false)
end

---The view changes from the galaxy's to the system's by the system's size on the screen, and back at a
---smaller size; the system's bodies come in before it does.
function MapFiltersTest:checkSwitch(map)
    self:check(map:systemAlpha() == 1, "the map opens on the system's view")
    local x, y, z = map:systemCenter()
    local framed = map:systemDistance()
    map.camera:set(x, y, z, framed)
    local full = map:systemSize()
    local steps = { { 0.3, 0 }, { 0.75, 0 }, { 0.9, 1 }, { 0.75, 1 }, { 0.6, 0 }, { 0.75, 0 } }
    map.inSystem = false
    for _, step in ipairs(steps) do
        local size, shown = step[1], step[2]
        map.camera:set(x, y, z, framed * full / size)
        self:check(map:systemAlpha() == shown, "%.2f of the screen's height: the %s view", size,
            shown == 1 and "system" or "galaxy")
        map.inSystem = map:systemAlpha() == 1
        if size == 0.3 then self:check(map:bodiesAlpha() > 0.5, "its planets and orbits show already") end
    end
    map.camera:set(x, y, z, framed)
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
        self:checkGates(map)
        self:checkSwitch(map)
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

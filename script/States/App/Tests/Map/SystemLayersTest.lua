-- The map modes' layers in the player's system (doc/script/map.md, "In the player's system"): starts
-- the Galaxy scenario with its economy and everything known, lets the economy run until its ships
-- work, opens the map in the system and shows each mode for a few frames: its marks, its system
-- legend and its panel lines for every body must build, and what each mode is about must show (the
-- stations' guard ranges, the ore fields, a working ship's lane, the habitable zone, the hostile
-- ships' reach). A legend entry's filter must hold, and be dropped when the view leaves the system for
-- the galaxy (whose legend's keys are others).
--
--   LTHEORY_LAYER_SHOTS   a folder: a screenshot of each mode
local Scenarios = require('Config.Scenarios')
local Game = require('States.App.LTheoryRedux')
local BandOre = require('Modules.Map.Modes.BandOre')
local DiscoveryDefs = require('Shared.Definitions.DiscoveryDefs')

---@class SystemLayersTest: LimitTheoryRedux
local SystemLayersTest = Subclass("SystemLayersTest", Game)

local SHOTS = os.getenv('LTHEORY_LAYER_SHOTS')
-- Frames before the map opens: the economy's ships take their first jobs.
local SETTLE_FRAMES = 1200
-- Frames each mode shows.
local MODE_FRAMES = 20

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "everything"
SystemLayersTest.autostartScenario = scenario
SystemLayersTest.autostartSeed = 19

function SystemLayersTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function SystemLayersTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("SystemLayersTest: saved %s", path)
end

function SystemLayersTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SystemLayersTest: FAILED: " .. what, ...)
    end
    return ok
end

function SystemLayersTest:finish()
    Log.Info("SystemLayersTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The marks of the current mode this frame, counted by kind ("ring" or "lane") and by key.
local function tally(map)
    local rings, lanes, byKey = 0, 0, {}
    for _, m in ipairs(map:modeMarks()) do
        if m.from then lanes = lanes + 1 else rings = rings + 1 end
        if m.key ~= nil then byKey[m.key] = (byKey[m.key] or 0) + 1 end
    end
    return rings, lanes, byKey
end

---The Resources mode's belts and rings: in stretches of their ores once surveyed, grey before.
function SystemLayersTest:checkBands(map, mode, lanes, byKey)
    local bands, unsurveyed, others = 0, 0, 0
    for _, o in ipairs(map.orbits) do
        if o.kind == "belt" and #BandOre.arcsOf(o.entity) > 0 then bands = bands + 1 end
    end
    Log.Info("SystemLayersTest: Resources: %d belts and rings with ore", bands)
    if bands == 0 then return end
    self:check(lanes >= bands * 12 and not byKey.Unsurveyed, "Resources: every belt's ore shows (%d stretches, %d belts)",
        lanes, bands)
    local levels = {}
    for _, e in ipairs(map.entries) do levels[e], e.knownLevel = e.knownLevel or false, DiscoveryDefs.Level.Located end
    mode.lanes(map, function(m)
        if m.key == "Unsurveyed" then unsurveyed = unsurveyed + 1 else others = others + 1 end
    end)
    for e, level in pairs(levels) do e.knownLevel = level or nil end
    self:check(unsurveyed == lanes and others == 0, "Resources: an unsurveyed belt doesn't tell its ore (%d of %d)",
        others, lanes)
end

---Checks the mode shown now: its legend and panel lines build, and what it is about shows.
function SystemLayersTest:checkMode(map)
    local mode = map.modes[map.mode]
    local name = mode.name
    local ok, legend = pcall(mode.systemLegend or function() return {} end, map)
    self:check(ok, "%s: the system legend builds (%s)", name, ok and "" or tostring(legend))
    legend = ok and legend or {}
    for _, e in ipairs(map.entries) do
        local fine, err = pcall(mode.bodyInfo or function() end, map, e)
        if not self:check(fine, "%s: the panel of %s builds (%s)", name, e.label or e.kind, tostring(err)) then break end
    end
    local rings, lanes, byKey = tally(map)
    local stations, hostiles, fields = 0, 0, 0
    for _, e in ipairs(map.entries) do
        if e.kind == "station" and e.factionColor then stations = stations + 1 end
        if e.kind == "ship" and e.stance == "hostile" then hostiles = hostiles + 1 end
        if e.kind == "field" then fields = fields + 1 end
    end
    Log.Info("SystemLayersTest: %s: %d rings, %d lanes, %d legend rows", name, rings, lanes, #legend)
    if name == "Factions" then
        self:check(rings >= stations * 2 and stations > 0, "Factions: every station's guard range rings it (%d rings, %d stations)", rings, stations)
        self:check(#legend > 0, "Factions: the legend lists the factions present")
    elseif name == "Resources" then
        self:check(fields > 0 and rings >= fields, "Resources: every ore field is ringed (%d rings, %d fields)", rings, fields)
        self:check(#legend > 0 and legend[1].count ~= nil, "Resources: the legend lists the ores with what is left")
        self:checkBands(map, mode, lanes, byKey)
    elseif name == "Economy" then
        self:check(lanes + rings > 0, "Economy: a working ship's job shows (%d lanes, %d rings)", lanes, rings)
        self:check(#legend > 0, "Economy: the legend lists the ships by job")
    elseif name == "Security" then
        if hostiles > 0 then self:check((byKey.hostile or 0) > 0, "Security: the hostile ships' weapon reach shows") end
        self:check(#legend > 0, "Security: the legend lists ships by stance")
    elseif name == "Physical" then
        self:check((byKey.habitable or 0) == 3, "Physical: the star's habitable zone shows (%d)", byKey.habitable or 0)
    end
    -- A legend entry's filter: the marks of other keys step back, and the bodies still build.
    local first = legend[1]
    if first and first.key ~= nil then
        map:setFilter(first.key)
        self:check(map.filter.key == first.key, "%s: the legend filters by its first entry", name)
        local fine, err = pcall(map.writeSystem, map, 1)
        self:check(fine, "%s: the system draws filtered (%s)", name, tostring(err))
        map:setFilter(first.key)
    end
end

function SystemLayersTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:setMapMode(2)
        local map = self:map()
        map:select({ system = map.here })
        local x, y, z = map:systemCenter()
        map.camera:set(x, y, z, (map.sysRadius or 1) * 0.4)
        map.follow = nil
        self.phase, self.modeIndex, self.frames = "modes", 1, 0
        map:setMode(1)
    elseif self.phase == "modes" then
        if self.frames < MODE_FRAMES then return end
        local map = self:map()
        if self.frames == MODE_FRAMES then
            self:checkMode(map)
            if SHOTS then self.shot = string.format("%s/layer-%d-%s.png", SHOTS, map.mode, map.modes[map.mode].name) end
        end
        -- The mode stays until its screenshot is taken.
        if self.frames < MODE_FRAMES + 2 then return end
        if self.modeIndex >= #map.modes then
            -- A filter from the system's legend, then out to the galaxy.
            map:setMode(1)
            local legend = map.modes[1].systemLegend(map)
            self.filterKey = legend[1] and legend[1].key
            if self.filterKey ~= nil then map:setFilter(self.filterKey) end
            self.phase, self.frames = "filter", 0
            return
        end
        self.modeIndex, self.frames = self.modeIndex + 1, 0
        map:setMode(self.modeIndex)
    elseif self.phase == "filter" then
        local map = self:map()
        if self.frames == 5 then
            self:check(self.filterKey ~= nil and map.filter.key == self.filterKey, "the system legend's filter holds in the system")
            local x, y, z = map:systemCenter()
            map.camera:set(x, y, z, (map.sysRadius or 1) * 60)
        elseif self.frames >= 25 then
            self:check(map:systemAlpha() < 0.5, "the view is out at the galaxy (%.2f)", map:systemAlpha())
            self:check(map.filter.key == nil, "the system legend's filter is dropped at the galaxy (%s)", tostring(map.filter.key))
            self:setMapMode(0)
            return self:finish()
        end
    end
end

return SystemLayersTest

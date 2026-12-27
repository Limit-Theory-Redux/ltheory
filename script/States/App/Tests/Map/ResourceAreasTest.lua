-- The map's resource areas (doc/script/map.md, "Resource areas"): starts the Galaxy scenario with what the
-- player knows at a game's start, opens the map's Resources mode in the system and raises what is known
-- step by step, checking that
--   1. a located body's ring and a located ore field are grey: nothing tells their ore; "Unsurveyed" picked
--      lists them, and a click on a line, a ring's or a field's, flies there;
--   2. a pulse's record of one ring rock colours that part of the ring alone;
--   3. the system scan makes the rest likely, the same each time it is read, and says so;
--   4. a survey shows the ore each holds, in zones at its rocks, each ore in a colour of its own; the marks of
--      the fields have theirs in every frame, the one after a body scan too, and the areas go with their mode;
--   5. picking an ore lists its known places and its buyer, and a click on one flies there, to a rock of that
--      ore; a picked ore that leaves the legend is no longer picked.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_AREA_SHOTS   a folder: a screenshot of each step, and close views of a ring and a field
local Scenarios = require('Config.Scenarios')
local Game = require('States.App.LTheoryRedux')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local Knowledge = require('Modules.Discovery.Managers.Knowledge')
local DiscoverySystem = require('Modules.Discovery.Systems.DiscoverySystem')
local DiscoveryDefs = require('Shared.Definitions.DiscoveryDefs')
local RockKnowledge = require('Modules.Economy.Managers.RockKnowledge')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local ResourceAreas = require('Modules.Map.Modes.ResourceAreas')
local Prospecting = require('Modules.Economy.Managers.Prospecting')

---@class ResourceAreasTest: LimitTheoryRedux
local ResourceAreasTest = Subclass("ResourceAreasTest", Game)

local SHOTS = os.getenv('LTHEORY_AREA_SHOTS')
-- Frames before the map opens, and before a step's checks.
local SETTLE_FRAMES, STEP_FRAMES = 300, 90
local Stage, Level = ResourceAreas.Stage, DiscoveryDefs.Level

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "home"
ResourceAreasTest.autostartScenario = scenario
ResourceAreasTest.autostartSeed = 19

function ResourceAreasTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function ResourceAreasTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("ResourceAreasTest: saved %s", path)
end

function ResourceAreasTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ResourceAreasTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ResourceAreasTest: FAILED: " .. what, ...)
    end
    return ok
end

function ResourceAreasTest:finish()
    Log.Info("ResourceAreasTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Raises everything in the system to a level.
local function learnAll(level)
    for _, thing in ipairs(DiscoverySystem.things) do
        if thing.what ~= "signal" then
            Knowledge:learn(thing.space, thing.key, level, "test", thing.what, { entity = thing.entity })
        end
    end
end

---The areas the map has, and their zones by key.
local function areasOf(map)
    local list, keys = {}, {}
    for _, area in ipairs(ResourceAreas.of(map)) do
        list[#list + 1] = area
        for _, zone in ipairs(area.zones) do keys[zone.key] = (keys[zone.key] or 0) + 1 end
    end
    return list, keys
end

---Whether every one of `areas` is at `stage`.
local function allAt(areas, stage)
    for _, area in ipairs(areas) do
        if area.stage ~= stage then return false end
    end
    return #areas > 0
end

---Looks at a place of the system from `dist` (game units), or at the whole of it.
local function look(map, pos, dist)
    map:select(nil)
    map:letGo()
    if pos then
        local x, y, z = map:toMap(pos)
        map.camera:set(x, y, z, dist * map.sysScale)
    else
        -- The system out to its widest belt, close enough to read it.
        local reach = 0
        for _, area in ipairs(ResourceAreas.of(map)) do
            local body = area.field and map.bodyAbove(area.field)
            if area.field and not (body and body:get(CelestialComponents.Planet)) then
                reach = math.max(reach, area.reach)
            end
        end
        local x, y, z = map:systemCenter()
        map.camera:set(x, y, z, reach > 0 and reach * map.sysScale * 2.8 or map.sysRadius * 2.1)
    end
end

local function ringArea(map)
    for _, area in ipairs((areasOf(map))) do
        local body = area.field and map.bodyAbove(area.field)
        if body and not body:get(CelestialComponents.Star) then return area end
    end
end

---Looks at the ring close by.
local function lookAtRing(self, map)
    local area = ringArea(map)
    if not self:check(area ~= nil, "a planet has a ring") then return end
    self.ring = area.field
    look(map, map:entityPos(map.bodyAbove(area.field)), area.reach * 2.6)
end

---Every ore a rock may hold, or a scan may take it for, has a colour of its own.
local function checkColors(self)
    local _, unknown = ResourceAreas.look(nil)
    for _, itemId in ipairs(Prospecting.ores()) do
        local name, color = ResourceAreas.look(itemId)
        self:check(color ~= unknown, "surveyed: %s has a colour", name)
    end
end

---The rock a surveyed stretch is flown to at holds the ore it was picked for.
local function checkRocks(self, areas)
    local stretches, wrong = 0, 0
    for _, area in ipairs(areas) do
        local rocks = area.field and area.field:get(CelestialComponents.AsteroidBeltData):getAsteroidData()
        for _, part in pairs(rocks and area.ores or {}) do
            for _, stretch in ipairs(part.stretches) do
                stretches = stretches + 1
                if rocks[stretch.rock].ore ~= part.itemId then wrong = wrong + 1 end
            end
        end
    end
    self:check(stretches > 0 and wrong == 0, "surveyed: each stretch is flown to at a rock of its ore (%d of %d aren't)",
        wrong, stretches)
end

---The marks of the ore fields in the frame of a body scan, which makes their entries anew.
local function checkMarks(self, map)
    local mode, marks, grey = map.modes[map.mode], 0, 0
    local body = mode.body
    mode.body = function(data, entry, out)
        if entry.kind == "field" then
            marks = marks + 1
            if not entry.oreColor then grey = grey + 1 end
        end
        return body(data, entry, out)
    end
    map.rescanIn = 0
    map:prepare(0)
    mode.body = body
    self:check(marks > 0 and grey == 0, "surveyed: right after a scan the fields' marks have their colours (%d of %d don't)",
        grey, marks)
end

---The areas and marks of a mode go when another set's mode of the same number shows.
local function checkSwitch(self, map)
    local number = map.mode
    map:modeAreas()
    map:useModeSet("command")
    local was = map.mode
    map.mode = number
    local other = map.modes[number]
    self:check(other ~= nil and not other.areas and #map:modeAreas() == 0,
        "surveyed: the Command tab's mode %d (%s) shows no areas", number, tostring(other and other.name))
    map.mode = was
    map:useModeSet("map")
end

---The line of the picked "Unsurveyed" list that flies to a field (or, with `field` false, to anything else).
local function unsurveyedLine(map, field)
    local info = map:keyInfo()
    for i, place in ipairs(ResourceAreas.places(map, ResourceAreas.Unsurveyed, #(info and info.lines or {}))) do
        if (place.entry.kind == "field") == field then return info.lines[i] end
    end
end

---The autopilot flies to what was clicked or selected.
local function checkFlies(what)
    return function(self, map)
        self:check(map.selected ~= nil and map:selectedEntry() ~= nil, "unsurveyed: %s is selected", what)
        self:check(map.pilot ~= nil and map.pilot.active(), "unsurveyed: the autopilot flies to %s", what)
        if map.pilot then map.pilot.cancel() end
    end
end

local Steps = {
    {
        name = "1-rocks", start = function(_, map)
            -- The start system's star is surveyed, and its belts with it: here the player comes as to any other.
            for _, thing in ipairs(DiscoverySystem.things) do
                if thing.what == "star" then Knowledge:recordOf(thing.space, thing.key).level = Level.Located end
            end
            learnAll(Level.Located)
            look(map)
        end,
        check = function(self, map)
            local areas, keys = areasOf(map)
            self:check(allAt(areas, Stage.Rocks), "located: %d rings and fields, none tells its ore", #areas)
            local grey = keys[ResourceAreas.Unsurveyed] or 0
            for key, n in pairs(keys) do
                if key ~= ResourceAreas.Unsurveyed then self:check(false, "located: %d zones tell of %s", n, key) end
            end
            self:check(grey > 0 and map.areasDrawn == #areas, "located: they show grey (%d zones, %d areas drawn)",
                grey, map.areasDrawn)
        end,
    },
    {
        name = "1b-unsurveyed", start = function(_, map) map:setFilter(ResourceAreas.Unsurveyed) end,
        check = function(self, map)
            local info = map:keyInfo()
            self:check(info ~= nil and #info.lines > 0, "unsurveyed: picked, it lists the places")
            for _, line in ipairs(info and info.lines or {}) do Log.Info("ResourceAreasTest:   %s: %s", line[1], line[2]) end
        end,
    },
    {
        name = "1c-ring-line", start = function(self, map)
            local line = unsurveyedLine(map, false)
            if self:check(line ~= nil, "unsurveyed: a ring or belt is listed") then line.go(map) end
        end,
        check = checkFlies("a rock of a ring or belt"),
    },
    {
        name = "1d-field-line", start = function(self, map)
            local line = unsurveyedLine(map, true)
            if self:check(line ~= nil, "unsurveyed: an ore field is listed") then line.go(map) end
        end,
        check = checkFlies("an ore field"),
    },
    {
        name = "1e-field-entry", start = function(self, map)
            map:setFilter(nil)
            map:select(nil)
            for _, area in ipairs(areasOf(map)) do
                if area.entry then
                    map:select({ entry = area.entry })
                    map:flyTo(map.selected)
                    if map:pilotAction() == "engage" then map:runPilotAction() end
                    return
                end
            end
        end,
        check = checkFlies("the field's map entry"),
    },
    {
        name = "2-pulse", start = function(self, map)
            lookAtRing(self, map)
            local area = ringArea(map)
            if not area then return end
            local data = area.field:get(CelestialComponents.AsteroidBeltData)
            for index, rock in ipairs(data:getAsteroidData()) do
                if rock.ore then
                    RockKnowledge:learn(RockKnowledge.Player, RockKnowledge.fieldRockKey(area.field, index),
                        { level = RockKnowledge.Level.Signal, itemId = rock.ore, bars = 2, radiusM = 500, at = 0 })
                    self.pulsed = ResourceAreas.look(rock.ore)
                    break
                end
            end
        end,
        check = function(self, map)
            local ringed, others = nil, {}
            for _, area in ipairs(areasOf(map)) do
                if area.field and self.ring and area.field.id == self.ring.id then ringed = area else others[#others + 1] = area end
            end
            if not ringed then return end
            local told, grey = 0, 0
            for _, zone in ipairs(ringed.zones) do
                if zone.key == self.pulsed then told = told + 1 else grey = grey + 1 end
            end
            self:check(ringed.stage == Stage.Likely and told > 0 and told * 10 < told + grey,
                "pulsed: only that part of the ring is likely %s (%d zones of %d)", self.pulsed, told, told + grey)
            self:check(#others == 0 or allAt(others, Stage.Rocks), "pulsed: nothing else tells its ore")
        end,
    },
    {
        name = "3-likely", start = function(_, map)
            DiscoverySystem:scan(PlayerManager:getShip())
            look(map)
        end,
        check = function(self, map)
            local areas, keys = areasOf(map)
            self:check(allAt(areas, Stage.Likely), "scanned: the ore of all %d is likely", #areas)
            self:check(not keys[ResourceAreas.Unsurveyed], "scanned: none is grey")
            local before = areas[1].zones
            map.resourceAreas = nil
            self:check((areasOf(map))[1].zones == before, "scanned: read again, it is the same")
            for _, area in ipairs(areas) do
                for _, part in pairs(area.ores) do
                    if part.units then self:check(false, "scanned: an amount shows") end
                end
            end
        end,
    },
    {
        name = "3b-ring", start = lookAtRing,
    },
    {
        name = "4-known", start = function(_, map)
            learnAll(Level.Surveyed)
            look(map)
        end,
        check = function(self, map)
            local areas = areasOf(map)
            self:check(allAt(areas, Stage.Known), "surveyed: the ore of all %d is known", #areas)
            local wrong = 0
            for _, area in ipairs(areas) do
                if area.entry and not area.ores[ResourceAreas.look(area.entry.item)] then wrong = wrong + 1 end
            end
            self:check(wrong == 0, "surveyed: every field shows its own ore")
            checkColors(self)
            checkRocks(self, areas)
            checkMarks(self, map)
            checkSwitch(self, map)
        end,
    },
    {
        name = "4b-gone", start = function(_, map)
            -- Nothing is unsurveyed any more.
            map:setFilter(ResourceAreas.Unsurveyed)
        end,
        check = function(self, map)
            self:check(map.filter.key == nil, "picked: a filter without an entry in the legend goes (%s)", tostring(map.filter.key))
            if map.filter.key ~= nil then map:setFilter(nil) end
        end,
    },
    {
        name = "5-picked", start = function(self, map)
            self.key = map.modes[map.mode].systemLegend(map)[1].key
            map:setFilter(self.key)
        end,
        check = function(self, map)
            local info = map:keyInfo()
            self:check(info ~= nil and info.title == self.key and #info.lines >= 2, "picked: %s lists its places and buyer", self.key)
            for _, line in ipairs(info and info.lines or {}) do Log.Info("ResourceAreasTest:   %s: %s", line[1], line[2]) end
            self.go = info and info.lines[2] and info.lines[2].go
        end,
    },
    {
        name = "6-course", start = function(self, map)
            if self.go then self.go(map) end
        end,
        check = function(self, map)
            self:check(map.selected ~= nil and map:selectedEntry() ~= nil, "clicked: the place is selected")
            self:check(map.pilot ~= nil and map.pilot.active(), "clicked: the autopilot flies there")
            if map.pilot then map.pilot.cancel() end
            map:setFilter(nil)
        end,
    },
    {
        name = "7-ring", start = lookAtRing,
    },
    {
        name = "8-field", start = function(_, map)
            for _, area in ipairs(areasOf(map)) do
                if area.entry then return look(map, area.entry.pos, area.reach * 4.5) end
            end
        end,
    },
    {
        name = "9-flat", start = function(_, map)
            look(map)
            map.flat = true
        end,
    },
}

function ResourceAreasTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.ended then return end
    self.frames = (self.frames or 0) + 1
    if not self.step then
        if self.frames < SETTLE_FRAMES then return end
        self:setMapMode(2)
        local map = self:map()
        for i, mode in ipairs(map.modes) do
            if mode.name == "Resources" then map:setMode(i) end
        end
        DiscoverySystem:refresh()
        self.step, self.frames = 1, 0
        Steps[1].start(self, map)
        map.rescanIn = 0
        return
    end
    local step, map = Steps[self.step], self:map()
    if self.frames == STEP_FRAMES then
        if step.check then step.check(self, map) end
    elseif self.frames == STEP_FRAMES - 2 then
        if SHOTS then self.shot = string.format("%s/areas-%s.png", SHOTS, step.name) end
    elseif self.frames > STEP_FRAMES + 2 then
        self.step, self.frames = self.step + 1, 0
        if Steps[self.step] then
            Steps[self.step].start(self, map)
            -- Now, not within the second the map takes.
            map.rescanIn = 0
            return
        end
        self.ended = true
        self:setMapMode(0)
        return self:finish()
    end
end

return ResourceAreasTest

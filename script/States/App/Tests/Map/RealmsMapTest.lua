-- The map's Realms mode (`Modules/Map/Modes/Realms`, doc/script/map.md): starts the Galaxy scenario
-- with its history and, in a system with a planet governed apart from the system (jumping to one when
-- the start has none, else to any governed system), opens the map in the Realms mode and checks that:
-- - the legend lists the realms, one with sworn factions counting them;
-- - each realm's filter matches the systems its head and its sworn factions own, and only those;
-- - a system a sworn faction owns or holds stations in carries a ring in that faction's colour;
-- - that system's panel names its realm, holder, the sworn faction's liege and loyalty;
-- - in the player's system, the legend names the system's governor, every planet with a governor of
--   its own is ringed, and a planet's panel names its governor and levy.
-- With LTHEORY_MAP_SHOTS=<dir> it saves the galaxy and the system in the mode.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Map/RealmsMapTest
local Scenarios = require('Config.Scenarios')
local TerritoryManager = require('Modules.Factions.Managers.TerritoryManager')
local DevTools = require('Shared.Tools.DevTools')
local Genesis = require('Modules.History.Managers.Genesis')
local Modes = require('Modules.Map.Modes')
local Game = require('States.App.LTheoryRedux')

---@class RealmsMapTest: LimitTheoryRedux
local RealmsMapTest = Subclass("RealmsMapTest", Game)

local SETTLE_FRAMES = 240
local VIEW_FRAMES = 90
local SHOTS = os.getenv('LTHEORY_MAP_SHOTS')

local REALMS
for i, mode in ipairs(Modes) do if mode.name == "Realms" then REALMS = i end end

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 600
scenario.galaxySettings = { count = 100 }
scenario.economyDensity = 1
scenario.knowledge = "everything"
RealmsMapTest.autostartScenario = scenario
RealmsMapTest.autostartSeed = 7

function RealmsMapTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RealmsMapTest: FAILED: " .. what, ...)
    end
    return ok
end

function RealmsMapTest:finish()
    Log.Info("RealmsMapTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function RealmsMapTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function RealmsMapTest:captureTick()
    if not self.shotPending then return end
    self:captureSave(string.format("%s/realms-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
end

---The system with the most stations among those whose holders differ from their owner, sworn ones
---first: the history's planets governed apart are there.
local function sharedSystem(m)
    local best, bestScore
    for _, s in ipairs(m.systems) do
        if s.owner then
            local score = 0
            for _, h in ipairs(s.holdings) do
                if h.faction ~= s.owner and h.stations >= 1 then
                    local f = m.factions[h.faction]
                    score = score + ((f and f.liege == s.owner) and 100 or 10)
                end
            end
            score = score + s.stations
            if score > 10 and (not best or score > bestScore) then best, bestScore = s, score end
        end
    end
    return best
end

---The realm head of a history faction.
local function headOf(m, id)
    local seen, f = {}, m.factions[id]
    while f and f.liege and not seen[f.id] and m.factions[f.liege] and m.factions[f.liege].alive do
        seen[f.id] = true
        f = m.factions[f.liege]
    end
    return f and f.id or id
end

function RealmsMapTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local m = Genesis.last and Genesis.last.model
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        if not self:check(m ~= nil and REALMS ~= nil, "a history and the Realms mode") then return self:finish() end
        local target = sharedSystem(m)
        self.phase, self.frames = "arrive", 0
        if target and target.id ~= self.galaxySystem then
            Log.Info("RealmsMapTest: jumping to %s", target.name)
            DevTools:jumpTo(target.id)
        end
    elseif self.phase == "arrive" then
        if self.frames < SETTLE_FRAMES then return end
        self:setMapMode(2)
        local map = self:map()
        map:setMode(REALMS)
        local d = map.data
        map.camera:set(0, d.planeY or 0, 0, (d.radius or 1) * 1.7)
        map.follow = nil
        self.phase, self.frames = "galaxy", 0
    elseif self.phase == "galaxy" then
        if self.frames == VIEW_FRAMES - 5 and SHOTS then self.shotPending = "galaxy" end
        if self.frames < VIEW_FRAMES then return end
        self:galaxyChecks(self:map(), m)
        local map = self:map()
        local x, y, z = map:systemCenter()
        map.camera:set(x, y, z, (map.sysRadius or 1) * 3.2)
        map.follow = nil
        self.phase, self.frames = "system", 0
    elseif self.phase == "system" then
        if self.frames == VIEW_FRAMES - 5 and SHOTS then self.shotPending = "system" end
        if self.frames < VIEW_FRAMES then return end
        self:systemChecks(self:map())
        self:setMapMode(0)
        self:finish()
    end
end

function RealmsMapTest:galaxyChecks(map, m)
    local mode, d = Modes[REALMS], map.data
    self:check(map.modes[map.mode] == mode, "the map shows the Realms mode")
    local legend = mode.legend(d)
    local realms, joined = 0, nil
    for _, entry in ipairs(legend) do
        if type(entry.key) == "number" and entry.key ~= 0 then
            realms = realms + 1
            if not joined and entry[4]:find("%+%d+ sworn$") then joined = entry end
        end
    end
    self:check(realms >= 2, "the legend lists the realms (%d)", realms)
    if not self:check(joined ~= nil, "one realm has sworn factions, counted in the legend") then return end
    -- Its filter: the systems its head and its sworn factions own, no other.
    local own, wrong = 0, 0
    for i = 1, d.count do
        local c = d:civ(i)
        local inRealm = c and c.owner and headOf(m, c.owner) == joined.key
        if mode.matches(d, i, joined.key) ~= (inRealm or false) then wrong = wrong + 1 end
        if inRealm then own = own + 1 end
    end
    self:check(wrong == 0, "the realm's filter matches its systems only (%d wrong)", wrong)
    self:check(own > 0, "it has systems (%d)", own)
    -- A system a sworn faction of its realm owns or holds stations in: a ring in a sworn faction's colour.
    local rung = false
    for i = 1, d.count do
        local c = d:civ(i)
        local head = c and c.owner and headOf(m, c.owner)
        local colors = {}
        if head then
            if c.owner ~= head then colors[#colors + 1] = { d.factionColor(c.owner) } end
            for _, h in ipairs(c.holdings or {}) do
                if h.faction ~= head and h.stations >= 1 and headOf(m, h.faction) == head then
                    colors[#colors + 1] = { d.factionColor(h.faction) }
                end
            end
        end
        if #colors > 0 and not rung then
            rung = true
            local out = { a = 1 }
            mode.system(d, i, out)
            local match = false
            for _, col in ipairs(colors) do
                match = match or (out.ra ~= nil and out.ra > 0 and math.abs(out.rr - col[1]) < 1e-6
                    and math.abs(out.rg - col[2]) < 1e-6 and math.abs(out.rb - col[3]) < 1e-6)
            end
            self:check(match, "a system with a sworn faction is ringed in its colour")
            local lines, has = mode.info(d, i), {}
            for _, line in ipairs(lines) do has[line[1]] = line[2] end
            self:check(has.Realm == d:factionName(head), "its panel names its realm (%s)", tostring(has.Realm))
            self:check(has["Sworn to"] ~= nil and has.Loyalty ~= nil, "and the sworn faction's liege and loyalty")
        end
    end
    self:check(rung, "some realm's sworn faction owns or holds stations in one of its systems")
    local info = mode.keyInfo(d, joined.key)
    self:check(info ~= nil and info.note == "Realm", "a realm's key panel")
end

function RealmsMapTest:systemChecks(map)
    local mode = Modes[REALMS]
    local governor = TerritoryManager:systemGovernor()
    local legend = mode.systemLegend(map)
    local named = false
    for _, entry in ipairs(legend) do named = named or entry[4]:find("governs the system", 1, true) ~= nil end
    self:check(governor == nil or named, "the system legend names the system's governor")
    -- Every planet with a governor of its own is ringed; its panel names it.
    local governedPlanets, ringed = 0, 0
    for _, e in ipairs(map.entries or {}) do
        if e.kind == "planet" and e.entity and TerritoryManager.planets[e.entity.id] then
            governedPlanets = governedPlanets + 1
        end
    end
    mode.zones(map, function(mark)
        if mark.at and mark.at.kind == "planet" then ringed = ringed + 1 end
    end)
    self:check(ringed == governedPlanets, "every planet governed apart is ringed (%d of %d)", ringed, governedPlanets)
    for _, e in ipairs(map.entries or {}) do
        if e.kind == "planet" and e.entity then
            local lines, has = mode.bodyInfo(map, e) or {}, {}
            for _, line in ipairs(lines) do has[line[1]] = line[2] end
            local expected = TerritoryManager:governorOf(e.entity)
            self:check((expected == nil) == (has.Levy == nil) and has["Governed by"] ~= nil,
                "a planet's panel names its governor and levy")
            break
        end
    end
    Log.Info("RealmsMapTest: %d planets governed apart here", governedPlanets)
end

return RealmsMapTest

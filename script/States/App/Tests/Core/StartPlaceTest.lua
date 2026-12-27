-- Where the player's ship starts in new games of the Galaxy scenario (`StartPlace`): starts one game after another
-- and checks each: the ship has room round it, faces a station that isn't hostile a few kilometres off, on its
-- sunlit side, with the station's planet behind it in view, and the guided start begins. A system without such a
-- place starts the ship where the scenario's default is: it is told and counted, and may not be most of them.
--
--   LTHEORY_START_SEEDS  the universe seeds ("7,8,9"; 1 to 10 by default)
--   LTHEORY_START_SHOTS  a folder: what the player sees first in each
-- Design: doc/script/galaxy.md

local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local PhysicsComponents   = require('Modules.Physics.Components')
local FactionManager      = require('Modules.Factions.Managers.FactionManager')
local Guide               = require('Modules.Missions').Guide
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')

---@class StartPlaceTest: LimitTheoryRedux
local StartPlaceTest = Subclass("StartPlaceTest", Game)

local SHOTS = os.getenv('LTHEORY_START_SHOTS')
local SEEDS = {}
for seed in (os.getenv('LTHEORY_START_SEEDS') or "1,2,3,4,5,6,7,8,9,10"):gmatch("%d+") do
    SEEDS[#SEEDS + 1] = tonumber(seed)
end
-- Frames of a game before it is checked, and before its picture: its first card has gone in by then.
local CHECK_FRAMES, SHOT_FRAMES = 10, 90
-- The room the ship must have, the furthest it may be off the station's hull, and how far off the middle of its
-- view the planet's middle may be.
local ROOM_M, FURTHEST_M, VIEW_DEG = 500, 16e3, 40

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
StartPlaceTest.autostartScenario = scenario
StartPlaceTest.autostartSeed = SEEDS[1]
StartPlaceTest.autostartNewGame = true

function StartPlaceTest:onInit()
    self.index, self.frames, self.passed, self.failed, self.without = 1, 0, 0, 0, 0
    GameState.ui.tutorials = true
    if SHOTS then self.captureMode = true end
    Game.onInit(self)
end

function StartPlaceTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("StartPlaceTest: FAILED: seed %d: " .. what, SEEDS[self.index], ...)
    end
end

function StartPlaceTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end

---The way from `a` to `b` and how far it is.
local function wayTo(a, b)
    local x, y, z = b.x - a.x, b.y - a.y, b.z - a.z
    local l = math.max(1e-9, math.sqrt(x * x + y * y + z * z))
    return { x = x / l, y = y / l, z = z / l }, l
end

local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end

function StartPlaceTest:checkStart()
    local body = bodyOf(self.playerShip)
    local at, ahead = body:getPos(), body:getRot():getForward()
    local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end
    local crowd = self.world:queryRadius(at, units(ROOM_M), body).len
    self:check(crowd == 0, "nothing is within %d m of the ship (%d)", ROOM_M, crowd)
    self:check(Guide.current() ~= nil, "the guided start begins")

    local station, off
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        local _, d = wayTo(at, bodyOf(entry.entity):getPos())
        d = d - bodyOf(entry.entity):getBoundingRadius()
        if not off or d < off then station, off = entry, d end
    end
    if not off or off > units(FURTHEST_M) then
        self.without = self.without + 1
        Log.Info("StartPlaceTest: seed %d: no station to start before; the default place", SEEDS[self.index])
        return
    end
    local stationAt = bodyOf(station.entity):getPos()
    local planet, planetOff
    for _, entity in ipairs(self.planets) do
        local _, d = wayTo(stationAt, entity:get(PhysicsComponents.Transform):getPos())
        if not planetOff or d < planetOff then planet, planetOff = entity, d end
    end
    local toStation = wayTo(at, stationAt)
    local toPlanet, planetWay = wayTo(at, planet:get(PhysicsComponents.Transform):getPos())
    local toSun = wayTo(stationAt, self.starEntity:get(PhysicsComponents.Transform):getPos())
    local planetDeg = math.deg(math.acos(math.max(-1, math.min(1, dot(ahead, toPlanet)))))
    self:check(not FactionManager:isHostile(FactionManager:factionOf(station.entity), nil), "%s is not hostile",
        station.name)
    self:check(dot(ahead, toStation) > 0.999, "the ship faces %s (%.3f)", station.name, dot(ahead, toStation))
    self:check(planetDeg < VIEW_DEG and planetWay > off, "its planet is behind it in view (%.0f degrees off)",
        planetDeg)
    self:check(dot(toSun, toStation) < 0.05, "the side it sees is sunlit (%.2f)", -dot(toSun, toStation))
    Log.Info("StartPlaceTest: seed %d: %.1f km before %s, its planet %.0f degrees off, light %.2f", SEEDS[self.index],
        off / units(1e3), station.name, planetDeg, -dot(toSun, toStation))
end

function StartPlaceTest:onInput(data)
    Game.onInput(self, data)
    if self.done or self.loadJob or not self.playerShip or not self.player then return end
    self.frames = self.frames + 1
    if self.frames == CHECK_FRAMES then self:checkStart() end
    if self.frames == SHOT_FRAMES and SHOTS then
        self.shot = string.format("%s/start-%d.png", SHOTS, SEEDS[self.index])
    end
    if self.frames < SHOT_FRAMES + 2 or self.shot then return end
    self:returnToMainMenu()
    self.index, self.frames = self.index + 1, 0
    if SEEDS[self.index] then return GameState.startGame(SEEDS[self.index], scenario) end
    self.done = true
    self.index = #SEEDS
    self:check(self.without <= #SEEDS / 2, "most systems have a station to start before (%d of %d without)",
        self.without, #SEEDS)
    Log.Info("StartPlaceTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return StartPlaceTest

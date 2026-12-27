-- Ships and stations near the player's ship show on its sensor by themselves in a normal game
-- (`NearbySignatures`, doc/script/sensors.md): starts the Galaxy scenario with a history and, out in
-- space where the star shines as the Sun does at 1 AU, spawns ships ahead of the player's, with neither a
-- planet nor the star behind them:
-- - close by, a fighter is identified, a hauler farther off classed, a fighter far off only heard, and a
--   freighter identified from even farther away; each has its name, size tier and stance, and gives off
--   what its modules draw; one past the range has no signature;
-- - a marauder reads hostile, and the player's own ship owned;
-- - of a crowd, the nearest `maxShips` have a signature, and the rest none;
-- - far from them all, none of them keeps it, and a station the player comes to has one, by its modules.
-- Logs each failed check and ends with a failure exit code. With LTHEORY_NEARBY_SHOT set, saves a
-- screenshot of the first ships there.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr SensorNearbyTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local NameComponent = require('Modules.Core.Components.NameComponent')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local SensorComponents = require('Modules.Sensors.Components')
local HullSignatures = require('Modules.Sensors.HullSignatures')
local Nearby = require('Modules.Sensors.NearbySignatures')
local StarLight = require('Modules.Sensors.StarLight')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class SensorNearbyTest: LimitTheoryRedux
local SensorNearbyTest = Subclass("SensorNearbyTest", Game)

local SHOT = os.getenv('LTHEORY_NEARBY_SHOT')
-- Seconds the sensor gets to read what changed (it works its model out once a second).
local SETTLE_S = 4
-- Seconds back a signature's last look at the modules can be: it takes one a second.
local LOOK_S = 1.5
local CROWD = 80

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
SensorNearbyTest.autostartScenario = scenario
SensorNearbyTest.autostartSeed = 7

function SensorNearbyTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("SensorNearbyTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SensorNearbyTest: FAILED: " .. what, ...)
    end
end

function SensorNearbyTest:finish()
    self.step = "done"
    Log.Info("SensorNearbyTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The place `ahead` metres off the player's nose and `aside` metres to its right.
function SensorNearbyTest:off(ahead, aside)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, rot = body:getPos(), body:getRot()
    local f, r = rot:getForward(), rot:getRight()
    local a, s = ScaleConfig:toGameUnits(ahead, "starSystem"), ScaleConfig:toGameUnits(aside, "starSystem")
    return Position(p.x + f.x * a + r.x * s, p.y + f.y * a + r.y * s, p.z + f.z * a + r.z * s)
end

function SensorNearbyTest:movePlayer(at)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---The place on the line from the star through `pos` where its light is the Sun's at 1 AU.
---@param pos Position
---@return Position
local function inGoodLight(pos)
    local nextStar, state = Registry:view(CelestialComponents.Star)
    local at, _, flux = EntityPosition.Get(nextStar(state)), StarLight.at(pos)
    local share = math.sqrt(flux)
    return Position(at.x + (pos.x - at.x) * share, at.y + (pos.y - at.y) * share, at.z + (pos.z - at.z) * share)
end

---Turns the player's ship square to the nearest planet and the star: a planet behind a ship drowns it, and a
---star near it hides it in its glare.
function SensorNearbyTest:faceOpenSpace()
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local here = body:getPos()
    local planet
    for _, entity in ipairs(self.planets) do
        local at = EntityPosition.Get(entity)
        if not planet or at:distance(here) < planet:distance(here) then planet = at end
    end
    local p, s = planet:relativeTo(here), EntityPosition.Get(self.starEntity):relativeTo(here)
    p, s = Vec3f(p.x, p.y, p.z):normalize(), Vec3f(s.x, s.y, s.z):normalize()
    body:setRot(Quat.FromLookUp(p:cross(s):normalize(), p))
end

---A ship without work to do; it still flies and fights when a fight comes near.
function SensorNearbyTest:spawn(kind, owner, ahead, aside)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = false,
        position = self:off(ahead, aside) })
    self:watch(ship)
    return ship
end

---Keeps what a hull's modules draw from now on, as far back as a signature's last look can be.
function SensorNearbyTest:watch(entity)
    self.draws = self.draws or {}
    self.draws[entity.id] = { entity = entity, samples = {} }
end

function SensorNearbyTest:sampleDraws()
    for id, watched in pairs(self.draws or {}) do
        if Registry:hasEntity(watched.entity) then
            local samples = watched.samples
            samples[#samples + 1] = { at = self.clock, mw = HullSignatures.drawOf(watched.entity) }
            while samples[1].at < self.clock - LOOK_S do table.remove(samples, 1) end
        else
            self.draws[id] = nil
        end
    end
end

---@return SensorObject|nil object, SensorResult|nil reading
function SensorNearbyTest:readingOf(entity)
    local sensor = self.playerShip:get(SensorComponents.Sensor)
    for _, o in ipairs(sensor:getObjects()) do
        if o.entity == entity then return o, sensor:getReadings()[o] end
    end
    return nil
end

local function isSigned(entity) return entity:get(SensorComponents.SensorSignature) ~= nil end

---Checks what the sensor knows of a ship.
function SensorNearbyTest:checkReads(what, entity, tier, sizeTier, standing)
    local o, r = self:readingOf(entity)
    if not o or not r then return self:check(false, "%s has a reading", what) end
    self:check(r.tier == tier, "%s: tier %d (%s; expected %d)", what, r.tier, r.why, tier)
    self:check(o.sizeTier == sizeTier and o.standing == standing and o.name == entity:get(NameComponent):getName(),
        "%s: its size tier %s, standing %s and name", what, tostring(o.sizeTier), tostring(o.standing))
    self:checkDraws(what, o)
end

---Checks that an object gives off what its modules drew at its signature's last look: no less than the
---least and no more than the most since then. And that it glows with their heat.
function SensorNearbyTest:checkDraws(what, o)
    local least, most = math.huge, 0
    for _, sample in ipairs(self.draws[o.entity.id].samples) do
        least, most = math.min(least, sample.mw), math.max(most, sample.mw)
    end
    self:check(o.mw > 0 and o.spectrum ~= nil and o.mw > 0.99 * least and o.mw < 1.01 * most,
        "%s: gives off %.2f MW (drew %.2f to %.2f)", what, o.mw, least, most)
    self:check(o.hot > 0 and o.hot <= 1, "%s: runs hot by %.2f", what, o.hot)
end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    local neutral, marauders
    for _, entry in ipairs(SpawnerSystem.factions) do
        if FactionManager:isMarauders(entry.entity) then
            marauders = marauders or entry
        elseif not neutral and #entry.stations > 0 then
            neutral = entry
        end
    end
    if not marauders then
        SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, credits = 0 })
    end
    self:check(neutral ~= nil, "a faction with a station is here")
    if not neutral then return self:finish() end
    self.neutral, self.station = neutral, neutral.stations[1]
    local here = inGoodLight(EntityPosition.Get(self.playerShip))
    self:movePlayer(Position(here.x, here.y + ScaleConfig:toGameUnits(3e6, "starSystem"), here.z))
    self:faceOpenSpace()
    self:go("ships")
end

function steps.ships(self)
    local owner = self.neutral.leader
    self.close = self:spawn("Fighter", owner, 900, 250)
    self.mid = self:spawn("Hauler", owner, 4000, -900)
    self.far = self:spawn("Fighter", owner, 7700, 2820)
    self.freighter = self:spawn("Freighter", owner, 11500, -3400)
    self.beyond = self:spawn("Hauler", owner, 130000, 0)
    self.own = self:spawn("Hauler", PlayerManager:getPlayer(), 4000, 2200)
    local boss
    for _, entry in ipairs(SpawnerSystem.factions) do
        if FactionManager:isMarauders(entry.entity) then boss = entry.leader end
    end
    self.pirate = self:spawn("Hauler", boss, 4500, 500)
    self:go("reads")
end

function steps.reads(self)
    if self:elapsed() < SETTLE_S then return end
    local _, flux = StarLight.at(EntityPosition.Get(self.playerShip))
    self:check(math.abs(flux - 1) < 0.05, "the player is in good starlight: %.2f", flux)
    self:checkReads("a fighter close by", self.close, 3, 1, "neutral")
    self:checkReads("a hauler at 4 km", self.mid, 2, 1, "neutral")
    self:checkReads("a fighter at 8.2 km", self.far, 1, 1, "neutral")
    self:checkReads("a freighter at 12 km", self.freighter, 3, 4, "neutral")
    self:checkReads("a marauder", self.pirate, 2, 1, "hostile")
    self:checkReads("the player's own", self.own, 2, 1, "owned")
    self:check(not isSigned(self.beyond), "a ship past the range has no signature")
    self:check(not isSigned(self.playerShip), "the ship the player flies has none")
    if SHOT then self.pendingShot = SHOT end
    self:go("crowd")
end

function steps.crowd(self)
    if not self.crowd then
        if self:elapsed() < 1 then return end
        self.crowd = {}
        for i = 1, CROWD do
            local angle = i * 2.39996
            self.crowd[i] = self:spawn("Hauler", self.neutral.leader, math.cos(angle) * (8000 + i * 300),
                math.sin(angle) * (8000 + i * 300))
        end
        self.crowdAt = self.clock
    end
    if self.clock - self.crowdAt < SETTLE_S then return end
    local signed = 0
    for _, record in ipairs(SpawnerSystem:getAgents()) do
        if Registry:hasEntity(record.entity) and isSigned(record.entity) then signed = signed + 1 end
    end
    self:check(signed == Nearby.maxShips, "of a crowd, %d ships have a signature (expected %d)", signed,
        Nearby.maxShips)
    self:check(isSigned(self.crowd[1]) and not isSigned(self.crowd[CROWD]), "the nearest ones")
    local station = EntityPosition.Get(self.station)
    self:movePlayer(Position(station.x, station.y + ScaleConfig:toGameUnits(20e3, "starSystem"), station.z))
    self:watch(self.station)
    self:go("station")
end

function steps.station(self)
    if self:elapsed() < SETTLE_S then return end
    local left = 0
    for _, ship in ipairs(self.crowd) do
        if Registry:hasEntity(ship) and isSigned(ship) then left = left + 1 end
    end
    self:check(left == 0, "far from the crowd, %d of it still have a signature", left)
    local o, r = self:readingOf(self.station)
    self:check(o ~= nil and o.kind == "station" and r ~= nil and r.tier >= 2,
        "a station 20 km off is classed (tier %s)", tostring(r and r.tier))
    if o then self:checkDraws("the station", o) end
    self:finish()
end

function SensorNearbyTest:go(step) self.step, self.stepAt = step, self.clock end

function SensorNearbyTest:elapsed() return self.clock - self.stepAt end

function SensorNearbyTest:onInput(data)
    Game.onInput(self, data)
    if self.historyTimelapse or (self.loadJob and not self.loadJob.done) or not self.playerShip then return end
    self.clock = (self.clock or 0) + data:deltaTime()
    self:sampleDraws()
    if not self.step then self:go("start") end
    if steps[self.step] then steps[self.step](self) end
end

function SensorNearbyTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        self.pendingShot = nil
    end
end

return SensorNearbyTest

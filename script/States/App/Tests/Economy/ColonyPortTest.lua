-- Colony ports (`Modules/Colonies`, doc/script/colonies.md): starts the Galaxy scenario and, in its
-- system (with a port placed, as the spawner places one, at a world with ground and at a giant when the
-- system has none of that tie yet), checks that:
-- - every colony station is its planet's port, named after the system and the planet's number;
-- - a port over a world with ground orbits low over the equator and an elevator runs from
--   the surface up to it, its climbers moving along their rails between the two;
-- - a port over a giant is tied by shuttles flying between it and the surface;
-- - a port docks and trades like any station;
-- - a port's tie is drawn again from the port and its planet alone (as when a save is loaded);
-- - the history's colonies in the system are seeded as ports: one each, of its faction, over the planet
--   its world is, with its people and size, a city's market running a second colony line and an
--   outpost's no wiring.
-- With LTHEORY_PORT_SHOTS=<dir> it saves a view of a port and its tie.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Economy/ColonyPortTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ColonyPorts = require('Modules.Colonies.Systems.ColonyPortSystem')
local Colonies = require('Modules.Colonies.Components')
local Physics = require('Modules.Physics.Components')
local Economy = require('Modules.Economy.Components')
local NameComponent = require('Modules.Core.Components.NameComponent')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')
local Recipes = require('Shared.Definitions.RecipeDefs')
local Genesis = require('Modules.History.Managers.Genesis')
local FactionManager = require('Modules.Factions.Managers.FactionManager')

---@class ColonyPortTest: LimitTheoryRedux
local ColonyPortTest = Subclass("ColonyPortTest", Game)

local SETTLE_FRAMES = 240
local SHOT_FRAMES = 60
local SHOTS = os.getenv('LTHEORY_PORT_SHOTS')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 200
scenario.galaxySettings = { count = 60 }
scenario.economyDensity = 1
ColonyPortTest.autostartScenario = scenario
ColonyPortTest.autostartSeed = tonumber(os.getenv('LTHEORY_PORT_SEED')) or 3

function ColonyPortTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ColonyPortTest: FAILED: " .. what, ...)
    end
    return ok
end

function ColonyPortTest:finish()
    Log.Info("ColonyPortTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function ColonyPortTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    self.frames = 0
end

function ColonyPortTest:captureTick()
    if not self.shotPending then return end
    self:captureSave(string.format("%s/port-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
end

local function bodyOf(entity)
    local rbc = entity and entity:get(Physics.RigidBody)
    return rbc and rbc:getRigidBody()
end

local function distance(a, b)
    return Vec3f(a.x - b.x, a.y - b.y, a.z - b.z):length()
end

---The spawner's colony stations.
local function colonies()
    local out = {}
    for _, entry in ipairs(SpawnerSystem.stations) do
        if entry.kind == ColonyPorts.PORT_KIND and Registry:hasEntity(entry.entity) then out[#out + 1] = entry end
    end
    return out
end

---Places a colony port, as `SpawnerSystem.populate` places a planned one, at the first planet of each
---tie (elevator, shuttles) no port in the system has yet.
local function placePorts()
    local have = {}
    for _, link in pairs(ColonyPorts.links) do have[link.kind] = true end
    local n, placed = 0, 0
    for planet in Registry:view(CelestialComponents.Planet) do
        n = n + 1
        local kind = ColonyPorts.elevatorFor(planet) and "elevator" or "shuttles"
        if not have[kind] then
            have[kind] = true
            local rb = planet:get(Physics.RigidBody):getRigidBody()
            local centre, radius = rb:getPos(), rb:getBoundingRadius()
            local place = ColonyPorts.portPlace({ planet = n, angleDeg = 40 * n, radii = 3, heightRadii = 1.2 }, planet)
            local angle = math.rad(place.angleDeg)
            local at = Position(centre.x + math.cos(angle) * place.radii * radius,
                centre.y + place.heightRadii * radius, centre.z + math.sin(angle) * place.radii * radius)
            local station = SpawnerSystem:spawnStation({ kind = ColonyPorts.PORT_KIND, position = at,
                name = ColonyPorts:portName(planet, n) })
            ColonyPorts:link(station, planet)
            placed = placed + 1
        end
    end
    Log.Info("ColonyPortTest: placed %d ports (of %d planets)", placed, n)
end

---The positions of the movers of `link`.
local function moverPositions(link)
    local out = {}
    for i, mover in ipairs(link.movers) do
        local p = bodyOf(mover.entity):getPos()
        out[i] = Position(p.x, p.y, p.z)
    end
    return out
end

function ColonyPortTest:checkElevator(link)
    local planetBody, portBody = bodyOf(link.planet), bodyOf(link.station)
    local centre, radius = planetBody:getPos(), planetBody:getBoundingRadius()
    local orbit = distance(portBody:getPos(), centre) / radius
    self:check(math.abs(orbit - ColonyPorts.PORT_RADII) < 0.05, "an elevator's port orbits low (%.2f radii)", orbit)
    local elevator = link.parts[1]
    local base = bodyOf(elevator):getPos()
    self:check(math.abs(distance(base, centre) / radius - 1) < 0.01, "the elevator stands on the ground (%.3f radii)",
        distance(base, centre) / radius)
    local up = Vec3f(base.x - centre.x, base.y - centre.y, base.z - centre.z):normalize()
    local toPort = Vec3f(portBody:getPos().x - centre.x, portBody:getPos().y - centre.y, portBody:getPos().z - centre.z)
        :normalize()
    self:check(up:dot(toPort) > 0.9999, "and runs straight up to the port")
    local climbers, between = 0, 0
    for _, mover in ipairs(link.movers) do
        if mover.kind == "climber" then
            climbers = climbers + 1
            local d = distance(bodyOf(mover.entity):getPos(), centre) / radius
            if d >= 0.99 and d <= orbit + 0.01 then between = between + 1 end
        end
    end
    self:check(climbers > 0 and between == climbers, "its climbers ride between the ground and the port (%d of %d)",
        between, climbers)
    self.elevator = self.elevator or link
end

function ColonyPortTest:checkShuttles(link)
    local planetBody, portBody = bodyOf(link.planet), bodyOf(link.station)
    local centre, radius = planetBody:getPos(), planetBody:getBoundingRadius()
    local orbit = distance(portBody:getPos(), centre) / radius
    local shuttles, between = 0, 0
    for _, mover in ipairs(link.movers) do
        if mover.kind == "shuttle" then
            shuttles = shuttles + 1
            local d = distance(bodyOf(mover.entity):getPos(), centre) / radius
            if d >= 1 and d <= orbit + 0.01 then between = between + 1 end
        end
    end
    self:check(shuttles > 0 and between == shuttles,
        "a shuttle port's shuttles fly between it and the surface (%d of %d)", between, shuttles)
    self.shuttles = self.shuttles or link
end

---How many lines of `recipe` the station's production runs.
local function linesOf(station, recipe)
    local production, n = station:get(Economy.Production), 0
    for _, line in ipairs(production and production:getLines() or {}) do
        if line.recipe == recipe then n = n + 1 end
    end
    return n
end

---The history's colonies in the system against the ports seeded for them.
function ColonyPortTest:seededChecks()
    local taken = Genesis.last and Genesis.last.taken
    if not self:check(taken ~= nil, "the game took a system from its history") then return end
    local model, system = Genesis.last.model, taken.system
    local present = {}
    for _, entry in ipairs(taken.factions) do present[entry.faction.id] = true end
    local wanted = {}
    for _, c in ipairs(system.colonies or {}) do
        if c.faction and present[c.faction] and not taken.settled then wanted[#wanted + 1] = c end
    end
    -- The planets by orbit, as the spawner numbers them.
    local planets = {}
    for planet in Registry:view(CelestialComponents.Planet) do planets[#planets + 1] = planet end
    local seeded, owned, placed, lines = {}, 0, 0, 0
    for _, entry in ipairs(colonies()) do
        local colony = entry.entity:get(Colonies.Colony)
        if colony then
            seeded[#seeded + 1] = entry
            local owner = entry.entity:get(Economy.Ownership)
            local faction = owner and FactionManager:factionOf(owner:getOwner())
            for _, f in ipairs(SpawnerSystem.factions) do
                if f.entity == faction then
                    for _, c in ipairs(wanted) do
                        if c.world == colony:getWorld() and c.faction == f.history then owned = owned + 1 break end
                    end
                end
            end
            local port = entry.entity:get(Colonies.ColonyPort)
            if port then
                for _, planet in ipairs(planets) do
                    if planet.id == port:getPlanet() then placed = placed + 1 break end
                end
            end
            local size = colony:getSize()
            local colonyLines = linesOf(entry.entity, Recipes.Colony)
            local wiring = linesOf(entry.entity, Recipes.ColonyWiring)
            if (size == "city" and colonyLines == 2) or (size == "outpost" and colonyLines == 1 and wiring == 0)
                or (size == "settlement" and colonyLines == 1 and wiring == 1) then
                lines = lines + 1
            end
            Log.Info("ColonyPortTest: %s: a %s of %.2f M on world %d, founded %d",
                entry.entity:get(NameComponent):getName(), size, colony:getPeople(), colony:getWorld(),
                colony:getFounded())
        end
    end
    Log.Info("ColonyPortTest: %d history colonies here, %d seeded ports", #wanted, #seeded)
    self:check(#wanted > 0, "the history has colonies in the system (%d)", #wanted)
    self:check(#seeded == #wanted, "each history colony has its port (%d of %d)", #seeded, #wanted)
    self:check(owned == #wanted, "each port is its colony's faction's (%d of %d)", owned, #wanted)
    self:check(placed == #seeded, "each port is over a planet of the system (%d of %d)", placed, #seeded)
    self:check(lines == #seeded, "each port's market runs its colony's size's lines (%d of %d)", lines, #seeded)
end

function ColonyPortTest:portChecks()
    local list = colonies()
    self:check(#list > 0, "the system has colony stations (%d)", #list)
    local tied, named, docks = 0, 0, 0
    for _, entry in ipairs(list) do
        local port = entry.entity:get(Colonies.ColonyPort)
        local link = ColonyPorts.links[entry.entity.id]
        if port and link then
            tied = tied + 1
            local name = entry.entity:get(NameComponent):getName()
            if name:find("Highport") then named = named + 1 end
            if entry.entity:get(Economy.Marketplace) or entry.entity:get(Economy.Market) then docks = docks + 1 end
            if link.kind == "elevator" then self:checkElevator(link) else self:checkShuttles(link) end
        end
    end
    self:check(tied == #list, "every colony station is a planet's port (%d of %d)", tied, #list)
    self:check(named > 0, "ports are named after their planets (%d of %d)", named, #list)
    self:check(docks == tied, "every port trades like any station (%d of %d)", docks, tied)
    self:check(self.elevator ~= nil, "a port has an elevator")
    if not self.shuttles then Log.Warn("ColonyPortTest: no giant here; the shuttles are not checked") end
    self.before = {}
    for id, link in pairs(ColonyPorts.links) do self.before[id] = { kind = link.kind, at = moverPositions(link) } end
end

function ColonyPortTest:movedChecks()
    local moved, total = 0, 0
    for id, link in pairs(ColonyPorts.links) do
        local before = self.before[id]
        for i, p in ipairs(moverPositions(link)) do
            total = total + 1
            if before and before.at[i] and distance(p, before.at[i]) > 0 then moved = moved + 1 end
        end
    end
    self:check(total > 0 and moved == total, "the climbers and shuttles move (%d of %d)", moved, total)
    -- Drawn again from the ports and their planets alone, as after a load.
    local kinds = {}
    for id, link in pairs(ColonyPorts.links) do kinds[id] = link.kind end
    ColonyPorts:clear()
    ColonyPorts:linkAll()
    local same, count = 0, 0
    for id, kind in pairs(kinds) do
        count = count + 1
        if ColonyPorts.links[id] and ColonyPorts.links[id].kind == kind then same = same + 1 end
    end
    self:check(count > 0 and same == count, "a port's tie is drawn again from the port and its planet (%d of %d)",
        same, count)
end

---Puts the player's ship off to the side of the port and above it, facing the port and the tie below.
function ColonyPortTest:frame(link)
    local port, planet = bodyOf(link.station), bodyOf(link.planet)
    local p, c = port:getPos(), planet:getPos()
    local up = Vec3f(p.x - c.x, p.y - c.y, p.z - c.z):normalize()
    local side = up:cross(Vec3f(0, 1, 0))
    if side:length() < 1e-3 then side = up:cross(Vec3f(1, 0, 0)) end
    side = side:normalize()
    local away = port:getBoundingRadius() * 14
    local look = Position(p.x - up.x * away * 0.5, p.y - up.y * away * 0.5, p.z - up.z * away * 0.5)
    if link.kind == "shuttles" then
        -- The shuttle nearest the port, up close.
        local best, bestD
        for _, mover in ipairs(link.movers) do
            local d = distance(bodyOf(mover.entity):getPos(), p)
            if not bestD or d < bestD then best, bestD = mover, d end
        end
        local q = bodyOf(best.entity):getPos()
        p, look, away = q, Position(q.x, q.y, q.z), ScaleConfig:toGameUnits(500, "starSystem")
    end
    local at = Position(p.x + side.x * away + up.x * away * 0.5, p.y + side.y * away + up.y * away * 0.5,
        p.z + side.z * away + up.z * away * 0.5)
    local dir = Vec3f(look.x - at.x, look.y - at.y, look.z - at.z):normalize()
    self:placeShip(self.playerShip, at, dir, 0)
end

function ColonyPortTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = self.frames + 1
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:seededChecks()
        placePorts()
        self.phase = "ports"
    end
    if self.phase == "ports" then
        self:portChecks()
        self.phase, self.frames = "moved", 0
    elseif self.phase == "moved" then
        if self.frames < 30 then return end
        self:movedChecks()
        self.shots = {}
        if SHOTS then
            if self.elevator and Registry:hasEntity(self.elevator.station) then
                self.shots[#self.shots + 1] = { "elevator", ColonyPorts.links[self.elevator.station.id] }
            end
            if self.shuttles and Registry:hasEntity(self.shuttles.station) then
                self.shots[#self.shots + 1] = { "shuttles", ColonyPorts.links[self.shuttles.station.id] }
            end
        end
        self.phase, self.frames = "shots", 0
    elseif self.phase == "shots" then
        local shot = self.shots[1]
        if not shot or not shot[2] then return self:finish() end
        if self.frames == 1 then self:frame(shot[2]) end
        local at = shot[1] == "shuttles" and 12 or SHOT_FRAMES
        if self.frames == at then self.shotPending = shot[1] end
        if self.frames > SHOT_FRAMES + 5 then
            table.remove(self.shots, 1)
            self.frames = 0
        end
    end
end

return ColonyPortTest

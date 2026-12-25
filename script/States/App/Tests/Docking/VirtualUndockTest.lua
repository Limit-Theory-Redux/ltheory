-- Where a virtual ship's flights start from, and that they end in time: starts the default scenario with its
-- economy, spawns a hauler, makes it virtual and puts it in each port of each station in turn (`DockingSystem:startOf`),
-- and then inside the planets, which its straight legs run through (`DormantShipSystem:legSpeed`).
--   1. In the port, the place it starts from is past the station's hull.
--   2. Let go, its body is there, and the flights to the other stations have an estimate.
--   3. From a port and from inside a planet, a leg to any station takes less than a captain gives it.
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Docking/VirtualUndockTest
-- Design: doc/script/docking.md

local Registry          = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local Docking           = require('Modules.Docking.Components')
local DockingSystem     = require('Modules.Docking.Systems.DockingSystem')
local DormantShipSystem = require('Modules.Presence.Systems.DormantShipSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Nav               = require('Modules.Navigation')
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')

---@class VirtualUndockTest: LimitTheoryRedux
local VirtualUndockTest = Subclass("VirtualUndockTest", Game)

local START_FRAME = 60

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
VirtualUndockTest.autostartScenario = scenario
VirtualUndockTest.autostartSeed = 1

local function body(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

function VirtualUndockTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("VirtualUndockTest: FAILED: " .. what, ...)
    end
    return ok
end

---The legs from where the ship is to the stations end before its captain gives them up.
---@param ship Entity
---@param from string
---@param others Entity[]
---@param but Entity|nil The station the ship is at
function VirtualUndockTest:checkLegs(ship, from, others, but)
    for _, other in ipairs(others) do
        if other ~= but then
            local length = body(ship):getPos():distance(body(other):getPos())
            local seconds = length / DormantShipSystem:legSpeed(ship, other, length)
            self.longest = math.max(self.longest or 0, seconds)
            self:check(seconds < EconomyAgentSystem.maxLegS, "from %s, the leg to %s takes %.0f s", from, tostring(other),
                seconds)
        end
    end
end

---Puts the ship inside a planet, off its centre.
---@param ship Entity
---@param planet Entity
---@param others Entity[]
function VirtualUndockTest:checkInside(ship, planet, others)
    local at, radius = body(planet):getPos(), body(planet):getBoundingRadius()
    body(ship):setPos(Position(at.x + radius * 0.5, at.y, at.z))
    self:checkLegs(ship, "inside " .. tostring(planet), others)
end

---Puts the ship in a port, as a docking does, and lets it go.
---@param ship Entity
---@param station Entity
---@param index integer
---@param others Entity[]
function VirtualUndockTest:checkPort(ship, station, index, others)
    local hull = body(station):getBoundingRadius()
    local docking = ship:add(Docking.Docking(station.id, index))
    docking:setPhase(Enums.DockingPhase.Docked)
    DockingSystem:holdBody(ship)
    local start = DockingSystem:startOf(ship)
    if not self:check(start ~= nil, "%s's port %d has a place to start from", tostring(station), index) then return end
    self:check(start:distance(body(station):getPos()) > hull, "port %d of %s: the start is past the hull (%.2f of %.2f)",
        index, tostring(station), start:distance(body(station):getPos()), hull)
    DockingSystem:release(ship)
    self:check(not ship:get(Docking.Docking) and body(ship):getPos():distance(start) < 1e-3 * hull,
        "port %d of %s: the ship is there once it has left", index, tostring(station))
    for _, other in ipairs(others) do
        if other.id ~= station.id then
            local estimate = Nav.estimate(ship, other)
            self:check(estimate.reachable, "port %d of %s: a flight to %s has an estimate", index, tostring(station),
                tostring(other))
        end
    end
    self:checkLegs(ship, string.format("port %d of %s", index, tostring(station)), others, station)
end

---@param data EventData
function VirtualUndockTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < START_FRAME then return end
    self.done = true
    local stations = {}
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity or station
        if Registry:hasEntity(entity) and entity:get(Docking.DockingPorts) then stations[#stations + 1] = entity end
    end
    self:check(#stations > 1, "the system has stations (%d)", #stations)
    local faction = SpawnerSystem:getFactions()[1]
    local ship = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = faction.leader,
        position = SpawnerSystem:besideStation(stations[1], 40) })
    DormantShipSystem:sleep(ship)
    self:check(DormantShipSystem:isDormant(ship), "the hauler is virtual")
    local ports = 0
    for _, station in ipairs(stations) do
        for index = 1, #station:get(Docking.DockingPorts):getPorts() do
            ports = ports + 1
            self:checkPort(ship, station, index, stations)
        end
    end
    local planets = 0
    for planet in Registry:view(CelestialComponents.Planet) do
        if body(planet) then
            planets = planets + 1
            self:checkInside(ship, planet, stations)
        end
    end
    self:check(planets > 0, "the system has planets")
    Log.Info("VirtualUndockTest: %d ports of %d stations, %d planets; the longest leg takes %.0f s", ports, #stations,
        planets, self.longest or 0)
    Log.Info("VirtualUndockTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return VirtualUndockTest

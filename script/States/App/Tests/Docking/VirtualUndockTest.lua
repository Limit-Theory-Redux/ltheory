-- Where a ship in a port starts its next flight from (`DockingSystem:startOf`): starts the default scenario
-- with its economy, spawns a hauler, makes it virtual and puts it in each port of each station in turn.
--   1. In the port, the place it starts from is past the station's hull.
--   2. Let go, its body is there, and the flights to the other stations have an estimate.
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
    Log.Info("VirtualUndockTest: %d ports of %d stations; %d checks passed, %d failed", ports, #stations,
        self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return VirtualUndockTest

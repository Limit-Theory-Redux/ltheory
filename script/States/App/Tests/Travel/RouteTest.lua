-- Flies a journey of several jumps (`GalaxyRoute`) in a running game: starts the Galaxy scenario and,
-- in the home system, selects on the map a system two jumps away. The map aims the autopilot at the
-- gate of the route's first jump and offers the journey; the autopilot flies through it and, in the
-- system between, on through the gate of the second, which ends the journey at the selected system.
-- Then the developer tools' jump goes to a system not linked to that one, without a gate.
--
-- The ship is put on each gate's axis before it flies, so the test does not wait on the crossing of
-- a whole system.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Travel/RouteTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local Travel = require('Modules.Travel')
local GalaxyRoute = require('Modules.Travel.Managers.GalaxyRoute')
local DevTools = require('Shared.Tools.DevTools')
local Knowledge = require('Modules.Discovery.Managers.Knowledge')
local DiscoveryDefs = require('Shared.Definitions.DiscoveryDefs')
local Game = require('States.App.LTheoryRedux')

---@class RouteTest: LimitTheoryRedux
local RouteTest = Subclass("RouteTest", Game)

-- Frames to settle in a system before flying.
local SETTLE_FRAMES = 90
-- Seconds the autopilot has for each gate.
local GATE_S = 120

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
RouteTest.autostartScenario = scenario
RouteTest.autostartSeed = 7

function RouteTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("RouteTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RouteTest: FAILED: " .. what, ...)
    end
    return ok
end

function RouteTest:finish()
    Log.Info("RouteTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The live system's gate to system `toward`, or nil.
local function gateTo(toward)
    for entity in Registry:view(Travel.Components.Gate) do
        if entity:get(Travel.Components.Gate).toward == toward then return entity end
    end
    return nil
end

---Puts the ship on the axis of the gate to `toward`, 14 mouth radii in front of it, facing it.
function RouteTest:approach(toward)
    local gate = gateTo(toward)
    local _, _, _, f = Travel.GateManager:frameOf(gate)
    self:placeShip(self.playerShip, Travel.GateManager:pointOnAxis(gate, 14), Vec3f(-f.x, -f.y, -f.z))
end

---No journey goes over a closed link of system `here`, which the player is in. Returns how many it has.
---@return integer
function RouteTest:checkClosed(graph, here)
    local gates = Travel.GateManager.gates
    local closed = 0
    for _, a in ipairs(graph.systems[here].links) do
        if not gates:crossable(here, a) then
            closed = closed + 1
            local route = GalaxyRoute.journey(graph, here, a)
            self:check(GalaxyRoute.knownClosed(here, a) and (not route or route[2] ~= a),
                "no journey over the closed link from %d to %d", here, a)
        end
    end
    return closed
end

---A closed link between systems the player has not been to stays in a journey: they can't know.
function RouteTest:checkUnknown(graph, here)
    local gates = Travel.GateManager.gates
    for id, system in pairs(graph.systems) do
        for _, a in ipairs(system.links) do
            if id ~= here and a ~= here and not gates:crossable(id, a) then
                self:check(not GalaxyRoute.knownClosed(id, a), "the closed link from %d to %d is not known yet", id, a)
                return
            end
        end
    end
end

---A system two jumps from home over links whose gates work, and the route; nil when there is none. With
---discovery on, a route through a system the player does not know is refused, until they learn it.
function RouteTest:pickTarget()
    local galaxy, home = self.galaxy, self.galaxySystem
    local graph = { systems = galaxy.systems }
    local direct = {}
    for _, a in ipairs(galaxy.systems[home].links) do direct[a] = true end
    for _, a in ipairs(galaxy.systems[home].links) do
        if not Travel.EntrySystem:closedWhy(a) then
            for _, b in ipairs(galaxy.systems[a].links) do
                if b ~= home and not direct[b] and Travel.GateManager.gates:crossable(a, b) then
                    if Knowledge:enabled() and not Knowledge:knows("system", a, DiscoveryDefs.Level.Located) then
                        self:check(GalaxyRoute.plan(graph, home, b) == nil,
                            "no route to %d through system %d, which the player does not know", b, a)
                        Knowledge:learn("system", a, DiscoveryDefs.Level.Located, "told", "system")
                    end
                    local route = GalaxyRoute.plan(graph, home, b)
                    if route and #route == 3 and route[2] == a then return b, route end
                end
            end
        end
    end
    return nil
end

function RouteTest:enter(phase)
    self.phase, self.phaseAt, self.frames = phase, Engine:getTime(), 0
end

function RouteTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse then return end
    -- A jump is held on to from its start: the game lets go of it once it is over.
    local job = self.loadJob
    if job and job.kind == "jump" and not self.jumpJob then self.jumpJob = job end
    if self.jumpJob then
        job = self.jumpJob
        if not job.done then return end
        self.jumpJob = nil
        self:check(job.ok == true, "the jump to system %d ended well (%s)", job.to, tostring(job.error))
        self:enter(self.phase == "first" and "between" or self.phase == "second" and "arrived" or "dev")
    end
    self.frames = (self.frames or 0) + 1
    local now = Engine:getTime()

    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self.home = self.galaxySystem
        self:checkUnknown({ systems = self.galaxy.systems }, self.home)
        self.target, self.route = self:pickTarget()
        if not self:check(self.target ~= nil, "a system two jumps from home %d is in reach", self.home) then
            return self:finish()
        end
        Log.Info("RouteTest: route %s", table.concat(self.route, " > "))
        self:approach(self.route[2])
        self:setMapMode(2)
        local map = self:map()
        map:scanBodies()
        map:select({ system = self.target })
        self:check(map:pilotTarget() == gateTo(self.route[2]),
            "selecting system %d aims the autopilot at the gate to %d, the route's first jump", self.target, self.route[2])
        self:check(map:pilotJumps() and map:pilotAction() == "engage", "and offers the journey")
        map:runPilotAction()
        self:setMapMode(0)
        self:check(GalaxyRoute:active() and GalaxyRoute:jumpsLeft() == 2, "the journey of 2 jumps is under way")
        self:check(AutoPilotSystem:isActive(self.playerShip), "the autopilot flies to the first gate")
        self:enter("first")
    elseif self.phase == "first" or self.phase == "second" then
        if now - self.phaseAt > GATE_S then
            self:check(false, "the autopilot flies through the gate within %d s (%s)", GATE_S, self.phase)
            return self:finish()
        end
    elseif self.phase == "between" then
        if self.frames == 1 then
            self:check(self.galaxySystem == self.route[2], "the first jump came out in system %d (%s)", self.route[2],
                tostring(self.galaxySystem))
            self:check(GalaxyRoute:active() and GalaxyRoute:nextSystem() == self.route[3],
                "the journey goes on to system %d", self.route[3])
            self:check(AutoPilotSystem:isActive(self.playerShip), "the autopilot flies on to the next gate by itself")
        end
        if self.frames < SETTLE_FRAMES then return end
        -- On toward the next gate's axis, the journey's autopilot still flying.
        self:approach(self.route[3])
        GalaxyRoute:flyOn()
        self:enter("second")
    elseif self.phase == "arrived" then
        if self.frames == 1 then
            self:check(self.galaxySystem == self.target, "the journey ends in system %d (%s)", self.target,
                tostring(self.galaxySystem))
            self:check(not GalaxyRoute:active(), "and the journey is over")
        end
        if self.frames < SETTLE_FRAMES then return end
        -- The developer tools' jump: to a system not linked to this one, without a gate, one with a closed
        -- link for the check there.
        local here = self.galaxy.systems[self.galaxySystem]
        local linked = { [self.galaxySystem] = true }
        for _, id in ipairs(here.links) do linked[id] = true end
        local gates = Travel.GateManager.gates
        for id, system in pairs(self.galaxy.systems) do
            local shut = false
            for _, a in ipairs(system.links) do shut = shut or not gates:crossable(id, a) end
            if shut and not linked[id] and (not self.devTarget or id < self.devTarget) then self.devTarget = id end
        end
        self:check(not self:canSwitchSystem(self.devTarget), "unlinked system %d is out of reach without a gate", self.devTarget)
        local ok, why = DevTools:jumpTo(self.devTarget)
        self:check(ok, "the developer tools jump to it (%s)", tostring(why))
        if not ok then return self:finish() end
        self:enter("devJump")
    elseif self.phase == "dev" then
        self:check(self.galaxySystem == self.devTarget, "the developer tools' jump came out in system %d (%s)",
            self.devTarget, tostring(self.galaxySystem))
        self:check(self:checkClosed({ systems = self.galaxy.systems }, self.galaxySystem) > 0,
            "system %d has a closed link to try", self.galaxySystem)
        self:finish()
    end
end

return RouteTest

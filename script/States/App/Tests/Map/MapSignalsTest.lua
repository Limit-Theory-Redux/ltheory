-- Selects discovery's marks on the map and flies to them: starts the Galaxy scenario knowing only the
-- home planet, runs the system scan (unknown signals show), opens the map, selects the nearest mark
-- and checks the map aims the autopilot at its place, then engages it and checks the autopilot flies
-- there.
--
--   LTHEORY_SIGNAL_SHOTS   a folder: a screenshot of the map with the mark selected
local Scenarios = require('Config.Scenarios')
local PhysicsComponents = require('Modules.Physics.Components')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local Discovery = require('Modules.Discovery')
local DiscoveryRenderSystem = require('Modules.UI.Systems.DiscoveryRenderSystem')
local Game = require('States.App.LTheoryRedux')

---@class MapSignalsTest: LimitTheoryRedux
local MapSignalsTest = Subclass("MapSignalsTest", Game)

local SHOTS = os.getenv('LTHEORY_SIGNAL_SHOTS')
local SETTLE_FRAMES = 120
-- Seconds the scan has to show marks.
local SCAN_S = 20

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.knowledge = "home"
MapSignalsTest.autostartScenario = scenario
MapSignalsTest.autostartSeed = 7

function MapSignalsTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function MapSignalsTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("MapSignalsTest: saved %s", path)
end

function MapSignalsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MapSignalsTest: FAILED: " .. what, ...)
    end
    return ok
end

function MapSignalsTest:finish()
    Log.Info("MapSignalsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The shown mark nearest the player's ship.
function MapSignalsTest:nearestMark()
    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local best, bestD
    for _, mark in ipairs(DiscoveryRenderSystem.marks()) do
        local d = p:distance(mark.pos)
        if not bestD or d < bestD then best, bestD = mark, d end
    end
    return best
end

function MapSignalsTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local now = Engine:getTime()
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:check(Discovery.System:startScan(), "the system scan starts")
        self.phase, self.phaseAt = "scan", now
    elseif self.phase == "scan" then
        if #DiscoveryRenderSystem.marks() == 0 then
            if now - self.phaseAt > SCAN_S then
                self:check(false, "the scan shows marks within %d s", SCAN_S)
                return self:finish()
            end
            return
        end
        self.mark = self:nearestMark()
        Log.Info("MapSignalsTest: %d marks; the nearest is '%s'", #DiscoveryRenderSystem.marks(), DiscoveryRenderSystem.markText(self.mark))
        self:setMapMode(2)
        local map = self:map()
        map:select({ entry = map:markEntry(self.mark) })
        local point = map:pilotPoint()
        self:check(point ~= nil and point:distance(self.mark.pos) < 1e-6, "selecting the mark aims the autopilot at its place")
        self:check(map:pilotAction() == "engage", "and offers to engage it")
        self:check(map:isMarkSelected(self.mark.thing), "the mark shows selected")
        if SHOTS then self.shot = SHOTS .. "/map-signal.png" end
        self.phase, self.phaseAt, self.frames = "map", now, 0
    elseif self.phase == "map" then
        if self.frames < 30 then return end
        local map = self:map()
        map:runPilotAction()
        self:setMapMode(0)
        self:check(AutoPilotSystem:isActive(self.playerShip), "the autopilot flies to the mark")
        local target = AutoPilotSystem:getTargetPosition(self.playerShip)
        self:check(target ~= nil and target:distance(self.mark.pos) < 1e-6, "to its place")
        self:finish()
    end
end

return MapSignalsTest

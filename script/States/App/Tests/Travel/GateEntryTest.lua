-- Takes the player's ship through jump gates in a running game (`GateEntrySystem`): starts the Galaxy
-- scenario and, in the home system, flies the ship backward through a working gate's mouth (no jump).
-- The wormhole in the mouth opens whole once the ship is near, stays so as it moves about before the gate, and
-- closes when it has left.
-- The map lists the system's gates, and selecting the system the gate leads to offers the jump; the
-- autopilot flies the ship through the gate (`GateEntrySystem:flyThrough`), which jumps there. There
-- the ship flies out through the gate home by hand, and is home again.
--
--   LTHEORY_GATE_SHOTS   a folder: screenshots of the map with the gate selected, and of the approach
local Scenarios = require('Config.Scenarios')
local PhysicsComponents = require('Modules.Physics.Components')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local Travel = require('Modules.Travel')
local Registry = require('Core.ECS.Registry')
local Game = require('States.App.LTheoryRedux')

---@class GateEntryTest: LimitTheoryRedux
local GateEntryTest = Subclass("GateEntryTest", Game)

local SHOTS = os.getenv('LTHEORY_GATE_SHOTS')
-- Frames to settle in a system before flying.
local SETTLE_FRAMES = 120
-- Seconds the backward pass is watched for a jump that must not come.
local BACKWARD_S = 3
-- Where the ship stands before the gate one after the other (mouth radii), for how many seconds at least, and
-- whether the wormhole is to be open at the end; `open` places after the first one must not narrow it either.
local PLACES = {
    { at = 9, seconds = 1.8, open = false }, { at = 6, seconds = 0.6, open = false },
    { at = 3.5, seconds = 1.8, open = true, opening = true }, { at = 1.6, seconds = 0.4, open = true },
    { at = 3.9, seconds = 0.4, open = true }, { at = 7, seconds = 0.6, open = true },
    { at = 9, seconds = 1.8, open = false },
}
-- Seconds more the wormhole has to open or close there: it does by the game's time, which falls behind the clock on a
-- slow machine.
local MOUTH_S = 10
-- Seconds the autopilot has to fly through the gate.
local AUTOPILOT_S = 120

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
GateEntryTest.autostartScenario = scenario
GateEntryTest.autostartSeed = 7

function GateEntryTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function GateEntryTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("GateEntryTest: saved %s", path)
end

function GateEntryTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("GateEntryTest: FAILED: " .. what, ...)
    end
    return ok
end

function GateEntryTest:finish()
    Log.Info("GateEntryTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function GateEntryTest:body()
    return self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
end

---The gate of the live system that leads to `toward`, its mouth, radius and axes (`GateManager:frameOf`).
function GateEntryTest:gateGeometry(toward)
    local gate = self.gates[toward]
    return gate, Travel.GateManager:frameOf(gate)
end

---A point on the axis of the gate to `toward`, `k` mouth radii in front of its mouth (behind for k < 0).
function GateEntryTest:onAxis(toward, k)
    return Travel.GateManager:pointOnAxis(self.gates[toward], k)
end

---The working gate of the live system with the lowest system id it leads to (nil when none works).
function GateEntryTest:workingGate()
    local best
    for toward in pairs(self.gates or {}) do
        if not Travel.EntrySystem:closedWhy(toward) and (not best or toward < best) then best = toward end
    end
    return best
end

---Holds the ship moving along the gate's axis at `speed` mouth radii a second (+ into the system).
function GateEntryTest:push(toward, speed)
    local _, _, radius, f = self:gateGeometry(toward)
    local v = speed * radius
    self:body():setVelocity(Vec3f(f.x * v, f.y * v, f.z * v), Vec3f(0, 0, 0))
end

---Whether a ship has a clear way through each working gate's mouth: segments along its axis, from
---two radii in front to half a radius behind (where crossing has begun the jump), through its middle
---and halfway to its rim, hit nothing.
function GateEntryTest:checkMouths()
    local RaycastHelper = require('Shared.Helpers.RaycastHelper')
    local Nav = require('Modules.Navigation')
    local world
    for _, navWorld in Registry:view(Nav.Components.NavWorld) do world = navWorld:getPhysics() end
    if not world then return end
    for toward, gate in pairs(self.gates) do
        if not Travel.EntrySystem:closedWhy(toward) then
            local _, mouth, radius, f, right = self:gateGeometry(toward)
            local blocked = 0
            for _, off in ipairs({ 0, 0.5, -0.5 }) do
                local o = Position(mouth.x + right.x * off * radius, mouth.y + right.y * off * radius, mouth.z + right.z * off * radius)
                local a = Position(o.x + f.x * 2 * radius, o.y + f.y * 2 * radius, o.z + f.z * 2 * radius)
                local b = Position(o.x - f.x * 0.5 * radius, o.y - f.y * 0.5 * radius, o.z - f.z * 0.5 * radius)
                -- The player's ship may lie on the axis (out of the gate it came through).
                local hit = RaycastHelper:castSegment(world, a, b, { ignoreBody = self:body() })
                if hit then
                    blocked = blocked + 1
                    Log.Info("GateEntryTest: the way %.1f radii off the axis of the gate to %d hits at %.2f radii in front",
                        off, toward, 2 - 2.5 * (hit.t or 0))
                end
            end
            self:check(blocked == 0, "the mouth of the gate to %d in system %d is clear (%d of 3 ways blocked)", toward,
                self.galaxySystem, blocked)
        end
    end
end

---How wide the wormhole in the mouth of the gate to `toward` is (0..1).
function GateEntryTest:mouthWidth(toward)
    local mouth = Travel.EntrySystem.mouth
    return mouth and mouth.toward == toward and mouth.lane.width or 0
end

---Stands the ship at the next of `PLACES`, and checks the wormhole there when its time is up.
---@return boolean done
function GateEntryTest:standBefore(now)
    local place = PLACES[self.place]
    if place and self.placedAt then
        self:push(self.through, 0)
        local width = self:mouthWidth(self.through)
        if place.open and not place.opening then self.narrowest = math.min(self.narrowest, width) end
        if SHOTS and not self.shot and (self.shotsAt or 0) <= now and place.at < 8 then
            self.shotsAt = now + 0.35
            self.shot = string.format("%s/mouth-%d-%.1f.png", SHOTS, self.place, now - self.placedAt)
        end
        local stood, wanted = now - self.placedAt, place.open and 1 or 0
        if stood < place.seconds or width ~= wanted and stood < place.seconds + MOUTH_S then return false end
        self:check(width == wanted, "%.1f radii before the gate its wormhole is %s (width %.2f)", place.at,
            place.open and "open" or "closed", width)
    end
    self.place = (self.place or 0) + 1
    place = PLACES[self.place]
    if not place then
        self:check(self.narrowest == 1, "an open wormhole stays open as the ship moves about before it (%.2f)", self.narrowest)
        return true
    end
    self.narrowest = self.narrowest or 1
    local _, _, _, f = self:gateGeometry(self.through)
    self:placeShip(self.playerShip, self:onAxis(self.through, place.at), Vec3f(-f.x, -f.y, -f.z))
    self.placedAt = now
    return false
end

---Starts phase `phase` now.
function GateEntryTest:enter(phase)
    self.phase, self.phaseAt, self.frames = phase, Engine:getTime(), 0
end

function GateEntryTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse then return end
    local job = self.loadJob
    if job and job.kind == "jump" and not self.jumpJob then
        -- A jump began (the gate's crossing starts it before this frame's input).
        if self.phase == "autopilot" then
            self:check(job.to == self.through, "the autopilot flies through the gate to system %d (%s)", self.through, tostring(job.to))
            self:check(not AutoPilotSystem:isActive(self.playerShip), "it lets go for the jump")
        elseif self.phase == "manual" then
            self:check(job.to == self.through, "flying out through the gate jumps to system %d (%s)", self.through, tostring(job.to))
        else
            self:check(false, "no jump begins in phase %s (one to %s did)", tostring(self.phase), tostring(job.to))
        end
        self.jumpJob = job
    end
    if self.jumpJob then
        if not self.jumpJob.done then return end
        local to = self.jumpJob.to
        self:check(self.jumpJob.ok == true, "the jump to system %d ended well (%s)", to, tostring(self.jumpJob.error))
        self:check(self.galaxySystem == to, "the player is in system %d (%s)", to, tostring(self.galaxySystem))
        self.jumpJob = nil
        self:enter(self.phase == "autopilot" and "away" or "done")
        return
    end
    if job then return end
    self.frames = (self.frames or 0) + 1
    local now = Engine:getTime()

    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self.home = self.galaxySystem
        self.through = self:workingGate()
        if not self:check(self.through ~= nil, "the home system %d has a working gate", self.home) then return self:finish() end
        Log.Info("GateEntryTest: home %d, through the gate to %d", self.home, self.through)
        self:checkMouths()
        -- Backward: from behind the mouth into the system.
        self:placeShip(self.playerShip, self:onAxis(self.through, -2), Vec3f(0, 0, 1))
        self:enter("backward")
    elseif self.phase == "backward" then
        self:push(self.through, 1.5)
        if now - self.phaseAt < BACKWARD_S then return end
        self:check(self.loadJob == nil, "crossing a gate's mouth into the system does not jump")
        self:enter("mouth")
    elseif self.phase == "mouth" then
        if not self:standBefore(now) then return end
        self:placeShip(self.playerShip, self:onAxis(self.through, 14), Vec3f(0, 0, 1))
        -- The map: the gates, and the jump offered for the system a gate leads to.
        self:setMapMode(2)
        local map = self:map()
        map:scanBodies()
        local gates, labelled = 0, 0
        for _, e in ipairs(map.entries) do
            if e.kind == "gate" then
                gates = gates + 1
                if e.label:find("^Gate to ") then labelled = labelled + 1 end
            end
        end
        local built = 0
        for _ in pairs(self.gates) do built = built + 1 end
        self:check(gates == built and gates > 0, "the map shows the system's %d gates (%d)", built, gates)
        self:check(labelled == gates, "each is labelled with where it leads (%d of %d)", labelled, gates)
        map:select({ system = self.through })
        self:check(map:pilotTarget() == self.gates[self.through], "selecting system %d aims the autopilot at its gate", self.through)
        self:check(map:pilotJumps() and map:pilotAction() == "engage", "and offers the jump")
        if SHOTS then self.shot = SHOTS .. "/map.png" end
        self:enter("map")
    elseif self.phase == "map" then
        if self.frames < 30 then return end
        local map = self:map()
        Log.Info("GateEntryTest: the map's autopilot action %s, at %s (selected %s)", tostring(map:pilotAction()),
            tostring(map:pilotTarget()), tostring(map.selected and (map.selected.system or map.selected.entry)))
        map:runPilotAction()
        self:setMapMode(0)
        self:check(AutoPilotSystem:isActive(self.playerShip), "the autopilot flies to the gate")
        if SHOTS then self.shot = SHOTS .. "/approach.png" end
        self:enter("autopilot")
    elseif self.phase == "autopilot" then
        -- The approach close up, the gate's guidance round the ship's way in.
        if SHOTS and not self.nearShot then
            local _, mouth, radius, f = self:gateGeometry(self.through)
            local p = self:body():getPos()
            local ahead = ((p.x - mouth.x) * f.x + (p.y - mouth.y) * f.y + (p.z - mouth.z) * f.z) / radius
            if ahead < 7 and ahead > 3 then
                self.nearShot = true
                self.shot = SHOTS .. "/near.png"
            end
        end
        if now - (self.loggedAt or 0) >= 5 then
            -- Where the ship is against the gate's axis, in mouth radii, and what its order does.
            self.loggedAt = now
            local _, mouth, radius, f = self:gateGeometry(self.through)
            local p = self:body():getPos()
            local dx, dy, dz = p.x - mouth.x, p.y - mouth.y, p.z - mouth.z
            local ahead = dx * f.x + dy * f.y + dz * f.z
            local aside = math.sqrt(math.max(0, dx * dx + dy * dy + dz * dz - ahead * ahead))
            local v = Vec3f()
            self:body():getVelocity(v)
            local ap = self.playerShip:get(require('Modules.Constructs.Components').AutoPilot)
            local order = ap and ap:getOrder()
            local Nav = require('Modules.Navigation')
            Log.Info("GateEntryTest: %.1f s: %.2f radii ahead, %.2f aside, %.2f radii/s; order %s", now - self.phaseAt,
                ahead / radius, aside / radius, math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) / radius,
                order and tostring(Nav.status(order)) or "none")
        end
        if now - self.phaseAt > AUTOPILOT_S then
            self:check(false, "the autopilot flies through the gate to system %d within %d s", self.through, AUTOPILOT_S)
            return self:finish()
        end
    elseif self.phase == "away" then
        if self.frames < SETTLE_FRAMES then return end
        -- By hand, out through the gate home.
        self:checkMouths()
        self.through = self.home
        local _, _, _, f = self:gateGeometry(self.through)
        self:placeShip(self.playerShip, self:onAxis(self.through, 3), Vec3f(-f.x, -f.y, -f.z))
        self:enter("manual")
    elseif self.phase == "manual" then
        if self.frames > 2 then self:push(self.through, -2) end
        if now - self.phaseAt > 20 then
            self:check(false, "flying out through the gate to system %d jumps", self.through)
            return self:finish()
        end
    elseif self.phase == "done" then
        self:finish()
    end
end

return GateEntryTest

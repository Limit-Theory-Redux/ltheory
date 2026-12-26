-- Large berths (`DockingPort.berth`): starts the default scenario with its economy and, at its first
-- station, spawns a freighter and a hauler that take no economic work.
--   1. The station has its large berths after its other ports, each starting where its hull ends; ports
--      count by the size of ship they take.
--   2. The freighter asks to dock and takes a berth, the hauler an ordinary port; both dock. The
--      freighter holds outside the hull, its stern `berthGapM` off it along the berth's axis, nose out.
--      The hauler comes straight in at the port's mouth, nose first, and turns nose out in it.
--   3. The berths' holograms: the freighter's berth shows nothing while it holds it, the free one is lit.
--   4. Cargo at the berth: a trade there waits for the station's drones (mass / rate), which fly between
--      a bay and the freighter's side meanwhile; at the hauler's ordinary port nothing waits.
--   5. Both undock and fly free; their ports are free again.
--   6. The freighter's way in, from the far side of the station and then from beside it: its glide starts at
--      the berth's ring or beyond, stays in the hologram's width inside the ring, and it never enters the hull.
-- The economy's ships stay in the scene (no dormancy).
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Docking/BerthDockingTest
-- Environment:
--   LTHEORY_BERTH_SHOTS   a folder: screenshots of the berths, free, with the freighter in one, and its
--                         cargo drones
-- Design: doc/script/docking.md

local PhysicsComponents = require('Modules.Physics.Components')
local Rendering         = require('Modules.Rendering.Components')
local Docking           = require('Modules.Docking.Components')
local DockingSystem     = require('Modules.Docking.Systems.DockingSystem')
local BerthGuideSystem  = require('Modules.Docking.Systems.BerthGuideSystem')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local Scenarios         = require('Config.Scenarios')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local Registry          = require('Core.ECS.Registry')
local Game              = require('States.App.LTheoryRedux')
local DormantShipSystem = require('Modules.Presence.Systems.DormantShipSystem')
local Presence          = require('Modules.Presence.Components')
local Items             = require('Shared.Registries.Items')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local StationDroneSystem = require('Modules.Constructs.Systems.StationDroneSystem')
local NavConfig          = require('Config.Navigation.NavConfig')
local SimClock           = require('Shared.Helpers.SimClock')

---@class BerthDockingTest: LimitTheoryRedux
local BerthDockingTest = Subclass("BerthDockingTest", Game)

-- Sim seconds a step may take: a safety limit that turns a hang into a failure.
local STEP_LIMIT_S = 600
-- How far off the station's radius the freighter starts, metres.
local SPAWN_OUT_M = 3000
-- A station radius, metres, at which the lower berth's ring is too near the centre to line up at.
local LARGE_STATION_M = 10000
-- Metres of rounding allowed where a glide is measured against its ring.
local ROUNDING_M = 1
local SHOTS = os.getenv('LTHEORY_BERTH_SHOTS')

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
BerthDockingTest.autostartScenario = scenario
BerthDockingTest.autostartSeed = 1

local function body(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

local function metres(units) return units / ScaleConfig:toGameUnits(1, "starSystem") end

-- The hauler's way in is watched from this far off its port (metres) to `NEAR_M` off it.
local WATCH_M, NEAR_M = 400, 2

function BerthDockingTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

---How the hauler lies to its port: how far it is from it (metres), how far off the line straight out of its
---mouth, and how much its nose points out along that line (1 straight out, -1 straight in).
---@return number away, number off, number out
function BerthDockingTest:atMouth()
    local port = self.station:get(Docking.DockingPorts):getPort(self.hauler:get(Docking.Docking):getPort())
    local station, ship, o, a = body(self.station), body(self.hauler), port.offsetRadii, port.approachRadii
    local r, turn = station:getBoundingRadius(), station:getRot()
    local d = Vec3f(a.right - o.right, a.up - o.up, o.forward - a.forward):normalize()
    local c, p, f = station:getPos(), ship:getPos(), ship:getRot():getForward()
    local at = turn:inverse():mulV(Vec3f(p.x - c.x, p.y - c.y, p.z - c.z))
    local x, y, z = at.x - o.right * r, at.y - o.up * r, at.z + o.forward * r
    local along = x * d.x + y * d.y + z * d.z
    local away = math.sqrt(x * x + y * y + z * z)
    local out = turn:mulV(d)
    return metres(away), metres(math.sqrt(math.max(away * away - along * along, 0))),
        f.x * out.x + f.y * out.y + f.z * out.z
end

---Keeps the worst of the hauler's last `WATCH_M` metres into its port.
function BerthDockingTest:watchWayIn()
    local docking = self.hauler:get(Docking.Docking)
    if not docking or docking:getPhase() ~= Enums.DockingPhase.Entering then return end
    local away, off, out = self:atMouth()
    if away > WATCH_M or away < NEAR_M then return end
    local seen = self.wayIn or { n = 0, off = 0, out = -1 }
    self.wayIn = { n = seen.n + 1, off = math.max(seen.off, off), out = math.max(seen.out, out) }
end

function BerthDockingTest:checkWayIn()
    local seen = self.wayIn or { n = 0, off = math.huge, out = 1 }
    self:check(seen.n > 0 and seen.off < 5 and seen.out < -0.99,
        "the hauler comes straight in at its port, nose first (%d looks, %.1f m off the line, nose %.3f)", seen.n,
        seen.off, seen.out)
    local _, _, out = self:atMouth()
    self:check(out > 0.99, "it has turned round in it, nose out (%.3f)", out)
end

function BerthDockingTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("BerthDockingTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("BerthDockingTest: FAILED: " .. what, ...)
    end
    return ok
end

function BerthDockingTest:finish()
    Log.Info("BerthDockingTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function BerthDockingTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("BerthDockingTest: saved %s", path)
end

---@param step string
function BerthDockingTest:go(step)
    self.step, self.stepFrames, self.stepStart = step, 0, SimClock:now()
end

---Sim seconds the current step has taken.
function BerthDockingTest:stepTime()
    self.stepStart = self.stepStart or SimClock:now()
    return SimClock:now() - self.stepStart
end

---Where the freighter is against its berth, in game units: how far out along the berth's axis, how far
---off it, and how far from the station's centre.
---@param port DockingPort
---@return number along, number off, number distance
function BerthDockingTest:placeOf(port)
    local station, ship = body(self.station), body(self.freighter)
    local c, p = station:getPos(), ship:getPos()
    local up = station:getRot():getUp()
    local sign = port.offsetRadii.up >= 0 and 1 or -1
    local dx, dy, dz = p.x - c.x, p.y - c.y, p.z - c.z
    local along = (dx * up.x + dy * up.y + dz * up.z) * sign
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    return along, math.sqrt(math.max(0, distance * distance - along * along)), distance
end

---One step of the freighter's way in: where its glide starts, how far off the axis it glides, and whether
---it is inside the station's radius anywhere but in its berth (the hull lies within that radius).
function BerthDockingTest:trackWay()
    local docking = self.freighter:get(Docking.Docking)
    local port = self.station:get(Docking.DockingPorts):getPort(docking:getPort())
    local station, ship = body(self.station), body(self.freighter)
    local radius, shipR = station:getBoundingRadius(), ship:getBoundingRadius()
    local along, off, distance = self:placeOf(port)
    local way = self.way or { widest = 0, inside = 0 }
    self.way = way

    local halfBeam = ScaleConfig:toGameUnits(port.berth.beamM / 2, "starSystem")
    local hull = math.abs(port.offsetRadii.up) * radius
    local inBerth = off <= halfBeam and along - shipR >= hull
    if distance - shipR < radius and not inBerth then way.inside = way.inside + 1 end

    local phase = docking:getPhase()
    if phase ~= Enums.DockingPhase.Entering then return end
    if not way.along then way.along, way.off = along, off end
    local _, ring = DockingSystem.portPlace(port, radius, docking.radiusM)
    if metres(along - ring) < -ROUNDING_M then way.widest = math.max(way.widest, off) end
end

---2a. The way in: the glide starts at the berth's ring or beyond, stays in the hologram's width inside
---the ring, and the hull is never entered.
---@param from string
function BerthDockingTest:checkWay(from)
    local docking = self.freighter:get(Docking.Docking)
    local port = self.station:get(Docking.DockingPorts):getPort(docking:getPort())
    local _, ring = DockingSystem.portPlace(port, body(self.station):getBoundingRadius(), docking.radiusM)
    local way = self.way
    if not self:check(way and way.along ~= nil, "%s: the freighter glides in", from) then return end
    self:check(metres(way.along - ring) >= -ROUNDING_M,
        "%s: the glide starts %.0f m past the berth's ring, %.0f m off its axis", from, metres(way.along - ring),
        metres(way.off))
    self:check(metres(way.widest) <= port.berth.beamM / 2,
        "%s: inside the ring the glide stays in the hologram, %.0f m off the axis at most (%.0f m wide each side)", from,
        metres(way.widest), port.berth.beamM / 2)
    self:check(way.inside == 0, "%s: the freighter never enters the station (%d steps inside)", from, way.inside)
end

---1a. A berth's point: past its ring by the ship's arrival distance, or further out where that is too
---near a large station's centre.
function BerthDockingTest:checkBerthPoint()
    local port
    for _, berth in pairs(self:berths()) do
        if berth.offsetRadii.up < 0 then port = berth end
    end
    if not self:check(port ~= nil, "the station has its lower berth") then return end
    local radius = body(self.station):getBoundingRadius()
    for _, case in ipairs({ radius, ScaleConfig:toGameUnits(LARGE_STATION_M, "starSystem") }) do
        local _, ring = DockingSystem.portPlace(port, case, 138)
        local offset, out = DockingSystem.berthPoint(port, case, 138)
        local margin = ScaleConfig:toGameUnits(DockingSystem.berthArrivalRadii * 138, "starSystem")
        local wanted = math.max((ring + margin) / case, DockingSystem.berthPointMinRadii)
        self:check(math.abs(offset.up - out.up * wanted) < 1e-9 and offset.right == 0 and offset.forward == 0,
            "a %.0f m station's berth point is %.2f radii out, its ring %.2f", metres(case), math.abs(offset.up),
            ring / case)
    end
end

---The station's large berths, by port number.
---@return table<integer, DockingPort>
function BerthDockingTest:berths()
    local out = {}
    for i, port in ipairs(self.station:get(Docking.DockingPorts):getPorts()) do
        if port.berth then out[i] = port end
    end
    return out
end

---The camera (the player's ship, hidden) `distance` out from the station along `dir` (its axes), looking
---at `at` (station axes, game units from its middle).
function BerthDockingTest:look(dir, distance, at)
    local station = body(self.station)
    local rot, c = station:getRot(), station:getPos()
    local d = rot:mulV(dir)
    local l = math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
    local a = rot:mulV(at or Vec3f(0, 0, 0))
    local focus = Position(c.x + a.x, c.y + a.y, c.z + a.z)
    local pos = Position(focus.x + d.x / l * distance, focus.y + d.y / l * distance, focus.z + d.z / l * distance)
    local rb = body(self.playerShip)
    self.heldPos = pos
    self.heldRot = Quat.FromLookUp(Vec3f(-d.x / l, -d.y / l, -d.z / l), rot:getUp())
    rb:setPos(pos)
    rb:setRot(self.heldRot)
    self.playerShip:get(Rendering.Render):setVisible(false)
end

---1. The berths and the port counts.
function BerthDockingTest:checkPorts()
    local ports = self.station:get(Docking.DockingPorts):getPorts()
    local first, count, ordinary = nil, 0, 0
    for i, port in ipairs(ports) do
        if port.berth then
            first, count = first or i, count + 1
        else
            ordinary = ordinary + 1
            self:check(not first, "port %d, an ordinary one, comes before the berths", i)
        end
    end
    self:check(count == 2, "the station has %d large berths after its %d other ports", count, ordinary)
    for i, port in pairs(self:berths()) do
        local up = port.offsetRadii.up
        self:check(math.abs(up) >= 0.2 and math.abs(up) <= 1.5 and port.offsetRadii.right == 0,
            "berth %d starts where the hull and its moving parts end, %.2f station radii along its axis", i, up)
        self:check(port.maxShipRadiusM == port.berth.lengthM / 2, "berth %d takes ships up to %.0f m in radius", i,
            port.maxShipRadiusM)
    end
    local _, small = DockingSystem:countPorts(self.station)
    local _, big = DockingSystem:countPorts(self.station, 200)
    local _, huge = DockingSystem:countPorts(self.station, 2000)
    local _, longest = DockingSystem:countPorts(self.station, 500)
    self:check(small == ordinary and big == 2 and longest == 1 and huge == 0,
        "ports by ship size: %d for a small ship, %d for a 200 m one, %d for a 500 m one, %d for a 2 km one",
        small, big, longest, huge)
end

---2. The freighter docked: in its berth, outside the hull.
function BerthDockingTest:checkHeld()
    local docking = self.freighter:get(Docking.Docking)
    local port = self.station:get(Docking.DockingPorts):getPort(docking:getPort())
    local station, ship = body(self.station), body(self.freighter)
    local c, p = station:getPos(), ship:getPos()
    local up = station:getRot():getUp()
    local sign = port.offsetRadii.up >= 0 and 1 or -1
    local dx, dy, dz = p.x - c.x, p.y - c.y, p.z - c.z
    local along = (dx * up.x + dy * up.y + dz * up.z) * sign
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local hull = math.abs(port.offsetRadii.up) * station:getBoundingRadius()
    local shipR = ship:getBoundingRadius()
    local stern = along - shipR
    self:check(math.abs(d - along) < d * 0.01, "the freighter lies on its berth's axis (%.0f m off it)",
        metres(math.sqrt(math.max(0, d * d - along * along))))
    self:check(math.abs(metres(stern - hull) - DockingSystem.berthGapM) < 5,
        "its stern is %.0f m off the hull where the berth starts (%.0f m wanted)", metres(stern - hull),
        DockingSystem.berthGapM)
    local f = ship:getRot():getForward()
    local facing = (f.x * up.x + f.y * up.y + f.z * up.z) * sign
    self:check(math.abs(facing) > 0.99, "it lies along the berth (%.3f)", facing)
end

---3. The holograms.
function BerthDockingTest:checkGuides()
    local index = self.freighter:get(Docking.Docking):getPort()
    for i, port in pairs(self:berths()) do
        local color, strength = BerthGuideSystem.stateOf(port, self.station.id, self.playerShip, 15)
        if i == index then
            self:check(color == nil, "the freighter's berth shows no hologram while it holds it")
        else
            self:check(color ~= nil and strength > 0, "the free berth %d is lit", i)
            local guide = BerthGuideSystem.meshFor(port.berth.lengthM, port.berth.beamM, DockingSystem.berthApproachM)
            self:check(guide.mesh:getIndexCount() > 0 and guide.zEnd > port.berth.lengthM / (port.berth.beamM / 2),
                "its hologram reaches past the berth into the approach (%.1f half-beams)", guide.zEnd)
            self:check(select(1, BerthGuideSystem.stateOf(port, self.station.id, self.playerShip, 2000)) ~= color,
                "a free berth too short for the player's ship shows so")
        end
    end
end

---4. Cargo at the berth: the drones' time, and their routes.
function BerthDockingTest:checkCargo()
    local job = { itemId = 1, quantity = 300 }
    local definition = Items:getDefinition(1)
    local wanted = 300 * (definition and definition.mass or 1) / EconomyAgentSystem.berthRate
    local seconds = EconomyAgentSystem:handlingS(self.freighter, job, "buy")
    self:check(math.abs(seconds - wanted) < 1e-6, "buying 300 at the berth waits %.1f s for the drones (%.1f s wanted)",
        seconds, wanted)
    self:check(EconomyAgentSystem:handlingS(self.hauler, job, "buy") == 0, "at an ordinary port a trade waits for no drones")
    self:check(not DockingSystem:startTransfer(self.hauler, 30, true), "a ship at an ordinary port gets no cargo drones")
    local docking = self.freighter:get(Docking.Docking)
    self:check(docking.transferUntil ~= nil and docking.loading == true, "the freighter's cargo is moving in")
    -- Long enough for the drones' shot.
    DockingSystem:startTransfer(self.freighter, 60, true)
end

---The station the drones serve, with its cargo routes (once the camera is near it).
function BerthDockingTest:checkDrones()
    local served
    for _, s in ipairs(StationDroneSystem.stations) do
        if s.entity == self.station then served = s end
    end
    self:check(served ~= nil and #served.cargo == 1, "the station's drones fly cargo to the freighter's berth (%s routes)",
        tostring(served and #served.cargo))
    local route = served and served.cargo[1] and served.cargo[1].route
    if route then
        local port = self.station:get(Docking.DockingPorts):getPort(self.freighter:get(Docking.Docking):getPort())
        local sign = port.offsetRadii.up >= 0 and 1 or -1
        local x, y = StationDroneSystem.along(route, 1)
        self:check(y * sign > math.abs(port.offsetRadii.up) and math.abs(x) < 0.05,
            "their route ends beside the freighter, past the hull on the berth's side (%.2f, %.2f radii)", x, y)
    end
end

---@param data EventData
function BerthDockingTest:onPreSim(data)
    if not self.awake then
        self.awake = true
        DormantShipSystem.enabled = false
        local dormant = {}
        for ship in Registry:view(Presence.Dormant) do dormant[#dormant + 1] = ship end
        for _, ship in ipairs(dormant) do DormantShipSystem:wake(ship) end
    end
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    if self.heldPos then
        local rb = body(self.playerShip)
        rb:setPos(self.heldPos)
        rb:setRot(self.heldRot)
        rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    self.stepFrames = (self.stepFrames or 0) + 1
    if self:stepTime() > STEP_LIMIT_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "place"
    if step == "place" then
        local station
        for _, s in ipairs(SpawnerSystem:getStations()) do
            local ports = s.entity:get(Docking.DockingPorts)
            if ports and not ports.traffic then station = s.entity break end
        end
        if not station then return end
        self.station = station
        self:checkPorts()
        self:checkBerthPoint()
        -- The freighter above the station, far from the lower berth it will take; the hauler beside it.
        local c, r = body(station):getPos(), body(station):getBoundingRadius()
        local up = body(station):getRot():getUp()
        local out = r + ScaleConfig:toGameUnits(SPAWN_OUT_M, "starSystem")
        self.freighter = SpawnerSystem:spawnAgent({ kind = "Freighter", economy = false,
            position = Position(c.x + up.x * out, c.y + up.y * out, c.z + up.z * out) })
        self.hauler = SpawnerSystem:spawnAgent({ kind = "Hauler", economy = false,
            position = SpawnerSystem:besideStation(station, 1) })
        self:look(Vec3f(1, 0.15, 0.5), r * 3.2, Vec3f(0, 0, 0))
        if SHOTS then self.shot = SHOTS .. "/berths-free.png" end
        self:go("spawned")
    elseif step == "spawned" then
        if self.stepFrames < 5 or not body(self.freighter) or not body(self.hauler) then return end
        Log.Info("BerthDockingTest: the freighter is %.0f m in radius, the hauler %.0f m",
            metres(body(self.freighter):getBoundingRadius()), metres(body(self.hauler):getBoundingRadius()))
        self:check(DockingSystem:requestDock(self.freighter, self.station), "the freighter asks to dock")
        self:check(DockingSystem:requestDock(self.hauler, self.station), "the hauler asks to dock")
        local fp = self.freighter:get(Docking.Docking):getPort()
        local hp = self.hauler:get(Docking.Docking):getPort()
        self:check(self:berths()[fp] ~= nil, "the freighter takes a large berth (port %s)", tostring(fp))
        self:check(hp and self:berths()[hp] == nil, "the hauler takes an ordinary port (port %s)", tostring(hp))
        self:check(self:berths()[fp] and self:berths()[fp].berth.lengthM == 700,
            "of the berths, the freighter takes the one that fits it most closely")
        self:go("docking")
    elseif step == "docking" then
        self:trackWay()
        self:watchWayIn()
        if not (DockingSystem:isDocked(self.freighter) and DockingSystem:isDocked(self.hauler)) then return end
        self:check(true, "both docked in %.0f s", self:stepTime())
        self:checkWay("from the far side of the station")
        self:checkHeld()
        self:checkWayIn()
        self:checkGuides()
        self:checkCargo()
        -- The freighter from the side, the hull above it.
        local station, ship = body(self.station), body(self.freighter)
        local c, p, shipR = station:getPos(), ship:getPos(), ship:getBoundingRadius()
        local at = station:getRot():inverse():mulV(Vec3f(p.x - c.x, p.y - c.y, p.z - c.z))
        self:look(Vec3f(1, 0.1, 0.45), shipR * 6, at)
        if SHOTS then self.shot = SHOTS .. "/berth-held.png" end
        self:go("held")
    elseif step == "held" then
        -- A few seconds held, for the shots and to see it stays with the station; the free berth up close.
        if self.stepFrames == 60 then
            local station = body(self.station)
            local r = station:getBoundingRadius()
            local top = self:berths()[5]
            if top then
                local out = math.abs(top.offsetRadii.up) * r + ScaleConfig:toGameUnits(600, "starSystem")
                self:look(Vec3f(1, 0.35, 0.3), ScaleConfig:toGameUnits(2500, "starSystem"), Vec3f(0, out, 0))
                if SHOTS then self.shot = SHOTS .. "/berth-free-close.png" end
            end
        end
        if self.stepFrames == 120 then
            -- The freighter's side, near the station, with the drones flying cargo to it.
            self:checkDrones()
            local station, ship = body(self.station), body(self.freighter)
            local c, p, shipR = station:getPos(), ship:getPos(), ship:getBoundingRadius()
            local at = station:getRot():inverse():mulV(Vec3f(p.x - c.x, p.y - c.y, p.z - c.z))
            local toward = 0.55
            self:look(Vec3f(1, 0.25, 0.6), shipR * 1.4, Vec3f(at.x * toward, at.y * toward, at.z * toward))
            if SHOTS then self.shot = SHOTS .. "/berth-cargo.png" end
        end
        if self.stepFrames < 200 then return end
        self:check(DockingSystem:isDocked(self.freighter), "the freighter stays docked")
        self.freighterPort = self.freighter:get(Docking.Docking):getPort()
        DockingSystem:undock(self.freighter)
        DockingSystem:undock(self.hauler)
        self:go("leaving")
    elseif step == "leaving" then
        if self.freighter:get(Docking.Docking) or self.hauler:get(Docking.Docking) then return end
        self:check(true, "both left in %.0f s", self:stepTime())
        local port = self.station:get(Docking.DockingPorts):getPort(self.freighterPort)
        self:check(port.occupant == nil, "the berth is free again")
        self:startBeside()
    elseif step == "beside" then
        self:trackWay()
        if not DockingSystem:isDocked(self.freighter) then return end
        self:checkWay("from beside the station")
        self:finish()
    end
end

---The freighter, moved beside the station at rest, asks for its berth again.
function BerthDockingTest:startBeside()
    local station, ship = body(self.station), body(self.freighter)
    local c, right = station:getPos(), station:getRot():getRight()
    local out = station:getBoundingRadius() + ScaleConfig:toGameUnits(SPAWN_OUT_M, "starSystem")
    ship:setPos(Position(c.x + right.x * out, c.y + right.y * out, c.z + right.z * out))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    self.way = nil
    self:check(DockingSystem:requestDock(self.freighter, self.station), "the freighter asks to dock again")
    self:go("beside")
end

return BerthDockingTest

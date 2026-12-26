-- The holograms of a station's large berths as a pilot sees them (`BerthGuideSystem`), for looking at: starts the
-- default scenario with its economy and, at its first station, gives the player a freighter, then an industry ship,
-- out past a berth. Each takes pictures of the free berths, asks to dock and takes them again on its way in. Last,
-- the player's own small ship passes the free upper berth.
--
--   LTHEORY_HOLO_SHOTS=<folder> LTHEORY_BACKGROUND=1 ./bin/ltr Testbeds/BerthHolograms
-- Design: doc/script/docking.md

local Physics         = require('Modules.Physics.Components')
local Docking         = require('Modules.Docking.Components')
local DockingSystem   = require('Modules.Docking.Systems.DockingSystem')
local PlayerManager   = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem   = require('Modules.Spawning.Systems.SpawnerSystem')
local ScaleConfig     = require('Config.Gen.UniverseScaleConfig')
local Scenarios       = require('Config.Scenarios')
local SimClock        = require('Shared.Helpers.SimClock')
local Game            = require('States.App.LTheoryRedux')

---@class BerthHologramsTestbed: LimitTheoryRedux
local BerthHolograms = Subclass("BerthHologramsTestbed", Game)

local SHOTS = os.getenv('LTHEORY_HOLO_SHOTS')
-- Sim seconds a ship's way in may take, and frames a view settles before its picture.
local STEP_LIMIT_S, SETTLE = 400, 90
-- The ships shown, and how far past the station's hull each starts (metres).
local SHIPS = { { kind = "Freighter", outM = 2600 }, { kind = "IndustryShip", outM = 3600 } }
-- How far a ship still is from its place in the berth at each picture of the way in, metres.
local LOOKS = { 1400, 800, 350 }

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
BerthHolograms.autostartScenario = scenario
BerthHolograms.autostartSeed = 1

local function body(entity)
    local rb = entity and entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end

local function metre() return ScaleConfig:toGameUnits(1, "starSystem") end

function BerthHolograms:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function BerthHolograms:captureTick()
    if not self.shot then return end
    local path = SHOTS .. "/" .. self.shot .. ".png"
    self.shot = nil
    self:captureSave(path)
    Log.Info("BerthHolograms: saved %s", path)
end

---Puts a ship at `offset` (station axes, metres) from the hull's end at the berth on side `sign`, its nose to `at`.
function BerthHolograms:place(ship, offset, at)
    local station, m = body(self.station), metre()
    local rot, c = station:getRot(), station:getPos()
    local function world(v)
        local d = rot:mulV(Vec3f(v[1] * m, v[2] * m, v[3] * m))
        return Position(c.x + d.x, c.y + d.y, c.z + d.z)
    end
    local from, to = world(offset), world(at)
    local rb = body(ship)
    rb:setPos(from)
    rb:setRot(Quat.FromLookUp(Vec3f(to.x - from.x, to.y - from.y, to.z - from.z):normalize(), rot:getForward()))
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---How far the hull reaches along the station's up axis on side `sign`, metres.
function BerthHolograms:hullEnd(sign)
    for _, port in ipairs(self.station:get(Docking.DockingPorts):getPorts()) do
        if port.berth and port.offsetRadii.up * sign > 0 then
            return math.abs(port.offsetRadii.up) * body(self.station):getBoundingRadius() / metre()
        end
    end
end

function BerthHolograms:fly(ship)
    PlayerManager:setShip(ship)
    self.playerShip = ship
    self.player:setShip(ship)
end

function BerthHolograms:go(step)
    self.step, self.frames, self.since = step, 0, SimClock:now()
end

function BerthHolograms:nextShip()
    self.index = (self.index or 0) + 1
    local spec = SHIPS[self.index]
    if not spec then
        self:fly(self.own)
        local top = self:hullEnd(1)
        self:place(self.own, { 900, top + 700, 700 }, { 0, top + 250, 0 })
        return self:go("small")
    end
    self.spec, self.look = spec, 1
    self.ship = SpawnerSystem:spawnAgent({ kind = spec.kind, economy = false,
        position = SpawnerSystem:besideStation(self.station, self.index) })
    self:go("built")
end

---@param data EventData
function BerthHolograms:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.frames = (self.frames or 0) + 1
    local step = self.step
    if not step then
        for _, s in ipairs(SpawnerSystem:getStations()) do
            local ports = s.entity:get(Docking.DockingPorts)
            if ports and not ports.traffic then self.station = s.entity break end
        end
        if not self.station then return end
        self.own = self.playerShip
        self:nextShip()
    elseif step == "built" then
        if self.frames < 10 or not body(self.ship) then return end
        self:fly(self.ship)
        -- The freighter takes the lower berth, the longer industry ship the upper one.
        self.sign = body(self.ship):getBoundingRadius() / metre() <= 350 and -1 or 1
        local out = self:hullEnd(self.sign) + self.spec.outM
        self:place(self.ship, { 500, out * self.sign, 300 }, { 0, self:hullEnd(self.sign) * self.sign, 0 })
        self:go("free")
    elseif step == "free" then
        if self.frames == SETTLE then self.shot = self.spec.kind .. "-free" end
        if self.frames < SETTLE + 5 then return end
        if not DockingSystem:requestDock(self.ship, self.station, true, true) then return end
        require("Modules.Constructs.Systems.ControlOwnerSystem"):setManual(self.ship, false)
        self:go("in")
    elseif step == "in" then
        local docking = self.ship:get(Docking.Docking)
        local port = docking and self.station:get(Docking.DockingPorts):getPort(docking:getPort())
        if not port or SimClock:now() - self.since > STEP_LIMIT_S then
            Log.Warn("BerthHolograms: the %s didn't dock", self.spec.kind)
            return self:nextShip()
        end
        if self.frames == SETTLE then self.shot = self.spec.kind .. "-asked" end
        local station, radius = body(self.station), body(self.station):getBoundingRadius()
        local place = DockingSystem.portPlace(port, radius, docking.radiusM)
        local p, c = body(self.ship):getPos(), station:getPos()
        local up = station:getRot():getUp()
        local along = math.abs((p.x - c.x) * up.x + (p.y - c.y) * up.y + (p.z - c.z) * up.z)
        local left = (along - math.abs(place.up)) / metre()
        if LOOKS[self.look] and left < LOOKS[self.look] then
            self.shot = string.format("%s-%dm", self.spec.kind, LOOKS[self.look])
            self.look = self.look + 1
        elseif DockingSystem:isDocked(self.ship) then
            self:nextShip()
        end
    elseif step == "small" then
        if self.frames == SETTLE then self.shot = "small-ship-passing" end
        if self.frames < SETTLE + 10 then return end
        self.done = true
        self:quit(Core.ExitCode.Success)
    end
end

return BerthHolograms

-- Where the developer tools' teleports leave the player's ship (doc/script/dev-tools.md), in a running game:
-- - put next to each kind of body it is outside that body, stays there at rest and loses no strength;
-- - with the autopilot, the travel drive or a docking under way, or docked, it is let go first and stays where it was
--   put, with its controls the player's and its port free, and it can dock again;
-- - with "No damage to me" on nothing hurts the ship flown, also after a change of ship, and the one left takes damage;
--   its sign shows in flight;
-- - while a jump is under way a teleport is refused and says why, and after it one works again.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/DebugTravelTest
--
--   LTHEORY_DEBUG_SHOTS   a folder: a screenshot of the flight with the signs of the switches

local Scenarios           = require('Config.Scenarios')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Registry            = require('Core.ECS.Registry')
local Celestial           = require('Modules.CelestialObjects.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local AutoPilotSystem     = require('Modules.Constructs.Systems.AutoPilotSystem')
local ControlOwnerSystem  = require('Modules.Constructs.Systems.ControlOwnerSystem')
local CoreComponents      = require('Modules.Core.Components')
local Docking             = require('Modules.Docking.Components')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local Economy             = require('Modules.Economy.Components')
local Reputation          = require('Modules.Factions.Managers.Reputation')
local PhysicsComponents   = require('Modules.Physics.Components')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local ClearOfStations     = require('States.App.Tests.Support.ClearOfStations')
local DamageChain         = require('Shared.Helpers.DamageChain')
local EntityPosition      = require('Shared.Helpers.EntityPosition')
local SimClock            = require('Shared.Helpers.SimClock')
local DevCheats           = require('Shared.Tools.DevCheats')
local DevSpawner          = require('Shared.Tools.DevSpawner')
local DevSwitches         = require('Shared.Tools.DevSwitches')
local DevTools            = require('Shared.Tools.DevTools')
local DevWorld            = require('Shared.Tools.DevWorld')
local Game                = require('States.App.LTheoryRedux')

---@class DebugTravelTest: LimitTheoryRedux
local DebugTravelTest = Subclass("DebugTravelTest", Game)

local SETTLE_FRAMES = 120
-- Seconds a step may take, and one that docks.
local STEP_S, DOCK_S = 90, 280
-- And one that jumps, which builds a whole system.
local JUMP_S = 300
local SHOTS = os.getenv('LTHEORY_DEBUG_SHOTS')
-- Frames the signs are up before their screenshot.
local SHOT_FRAMES = 60
-- Seconds of the game a ship is watched for after a teleport, and how far it may drift in them (metres, or this share
-- of the way to what it was put next to, which may turn and move).
local STAY_S, DRIFT_M, DRIFT_SHARE = 5, 500, 0.02
-- And with the autopilot on, which first turns the ship before it flies off.
local TURN_S = 20
-- How far above the system the drive is tried, and how fast it runs by then (its multiplier).
local EMPTY_M, FAST = 4e8, 50

Config.paths.files = Directory.GetPrefPath(Config.org, 'DebugTravelTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
DebugTravelTest.autostartScenario = scenario
DebugTravelTest.autostartSeed = 7

function DebugTravelTest:onInit()
    Game.onInit(self)
    -- Pictures are saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then self.captureMode = true end
end

function DebugTravelTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("DebugTravelTest: saved %s", path)
end

function DebugTravelTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("DebugTravelTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("DebugTravelTest: FAILED: " .. what, ...)
    end
    return ok
end

function DebugTravelTest:finish()
    Log.Info("DebugTravelTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function metres(length) return ScaleConfig:toRealMeters(length, "starSystem") end

---@param entity Entity
---@return RigidBody
local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end

---@return Entity
local function myShip() return PlayerManager:getShip() end

---What is left of a ship's shield, armor and hull together.
---@param ship Entity
---@return number
local function strengthOf(ship)
    local health, defense = ship:get(CoreComponents.Health), ship:get(ConstructComponents.Defense)
    return health:getCurrentHealth() + (defense and defense:getArmor() + defense:getCurrentShield() or 0)
end

---Metres from the player's ship to the surface of `entity`.
---@param entity Entity
---@return number
local function gapTo(entity)
    local body = bodyOf(entity)
    return metres(bodyOf(myShip()):getPos():distance(body:getPos()) - body:getBoundingRadius())
end

---@class DebugTravelStep
---@field name string
---@field run fun(self: DebugTravelTest, s: table): boolean|nil Called once a frame until it returns true
---@field seconds number

---@type DebugTravelStep[]
local steps = {}

---@param name string
---@param run fun(self: DebugTravelTest, s: table): boolean|nil `s` is the step's own
---@param seconds number|nil
local function step(name, run, seconds) steps[#steps + 1] = { name = name, run = run, seconds = seconds or STEP_S } end

---Whether the ship has been watched for long enough since `s.since`: `s.watch` seconds, or `STAY_S`.
---@param s table
---@return boolean
local function watched(s) return SimClock:now() - s.since >= (s.watch or STAY_S) end

---Puts the ship next to `entity` and starts to watch it.
---@param s table
---@param entity Entity
---@param go (fun(entity: Entity): boolean)|nil `DevTools:teleportTo` when nil
---@return boolean ok
local function put(s, entity, go)
    local ok = go and go(entity) or not go and DevTools:teleportTo(entity)
    s.target, s.gap, s.since = entity, gapTo(entity), SimClock:now()
    return ok
end

---Checks that the ship is still where `put` left it.
---@param s table
---@param what string
function DebugTravelTest:checkStays(s, what)
    local gap = gapTo(s.target)
    self:check(s.gap > 0 and math.abs(gap - s.gap) < math.max(DRIFT_M, DRIFT_SHARE * s.gap),
        "%s: the ship stays there (%.0f m off it, %.0f m after %d s)", what, s.gap, gap, s.watch or STAY_S)
end

-- Arrivals -------------------------------------------------------------------------------------------

---@param name string
---@param find fun(): Entity|nil
---@param go (fun(entity: Entity): boolean)|nil
local function arrival(name, find, go)
    step(name, function(self, s)
        if not s.target then
            local entity = find()
            if not entity then
                Log.Info("DebugTravelTest: no %s here", name)
                return true
            end
            DevCheats.repair(myShip())
            s.full = strengthOf(myShip())
            self:check(put(s, entity, go), "the ship is put by the %s", name)
            return
        end
        if not watched(s) then return end
        self:checkStays(s, name)
        self:check(strengthOf(myShip()) >= s.full, "%s: nothing hurts it there (%.0f of %.0f left)", name,
            strengthOf(myShip()), s.full)
        return true
    end)
end

local function nearest(component)
    return function() return DevTools:nearest(component) end
end

arrival("station", nearest(Economy.Marketplace))
arrival("planet", nearest(Celestial.Planet))
arrival("moon", nearest(Celestial.Moon))
arrival("asteroid", nearest(Celestial.Asteroid))
arrival("gate", function() return (DevTools:nextGate()) end, function(gate) return DevTools:teleportToGate(gate) end)

step("ore field", function(self, s)
    if not s.since then
        DevCheats.repair(myShip())
        s.full = strengthOf(myShip())
        self:check(DevWorld.toField(), "the ship is put by the ore field")
        s.at, s.since = bodyOf(myShip()):getPos(), SimClock:now()
        return
    end
    if not watched(s) then return end
    self:check(strengthOf(myShip()) >= s.full, "ore field: nothing hurts it there (%.0f of %.0f left)",
        strengthOf(myShip()), s.full)
    return true
end)

-- What the ship was doing ----------------------------------------------------------------------------

step("with the autopilot on", function(self, s)
    local ship = myShip()
    if not s.engaged then
        AutoPilotSystem:engage(ship, DevTools:nearest(Celestial.Planet))
        s.engaged, s.watch = SimClock:now(), TURN_S
        self:check(AutoPilotSystem:isActive(ship), "the autopilot flies")
        return
    end
    if not s.target then
        if SimClock:now() - s.engaged < 2 then return end
        put(s, DevTools:nearest(Economy.Marketplace))
        return
    end
    if not watched(s) then return end
    self:check(not AutoPilotSystem:isActive(ship), "the teleport ends the autopilot's flight")
    self:checkStays(s, "with the autopilot on")
    AutoPilotSystem:disengage(ship)
    return true
end)

step("with the travel drive on", function(self, s)
    local ship = myShip()
    local drive = ship:get(ConstructComponents.TravelDrive)
    if not s.home then
        s.home = bodyOf(ship):getPos()
        DevTools:teleportToPoint(Position(s.home.x, s.home.y + units(EMPTY_M), s.home.z))
        ClearOfStations(ship)
        DevSwitches.fullPower = true
        ship:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Engage)
        return
    end
    if not s.to then
        if not drive:isActive() or drive:getCurrentMult() < FAST then return end
        self:check(true, "the drive runs (%.0f times the ship's top speed)", drive:getCurrentMult())
        s.to = Position(s.home.x, s.home.y + 2 * units(EMPTY_M), s.home.z)
        DevTools:teleportToPoint(s.to)
        s.since = SimClock:now()
        return
    end
    if not watched(s) then return end
    local off = metres(bodyOf(ship):getPos():distance(s.to))
    self:check(not drive:isActive(), "the teleport ends the drive's run (%s)", drive:getState())
    self:check(off < DRIFT_M, "with the travel drive on: the ship stays there (%.0f m off after %d s)", off, STAY_S)
    DevSwitches.fullPower = false
    ship:get(ConstructComponents.ControlInput):setDriveRequest(Enums.TravelDriveRequest.Disengage)
    DevTools:teleportToPoint(s.home)
    return true
end)

---The nearest station with a free port that lets the player in, no cave's (its way in is long).
---@return Entity|nil
local function openStation()
    local at, best, bestD = EntityPosition.Get(myShip()), nil, nil
    for station, docks in Registry:view(Docking.DockingPorts) do
        local port, body = docks:getPorts()[1], station:get(PhysicsComponents.RigidBody)
        local isOpen = port and not port.pathRadii and body and body:getRigidBody()
            and DockingSystem:countPorts(station) > 0 and not Reputation:refusal(station)
        local d = isOpen and at:distance(EntityPosition.Get(station))
        if d and (not bestD or d < bestD) then best, bestD = station, d end
    end
    return best
end

---Whether a port of the station is the ship's.
---@param station Entity
---@param ship Entity
---@return boolean
local function holdsPort(station, ship)
    for _, port in ipairs(station:get(Docking.DockingPorts):getPorts()) do
        if port.occupant == ship.id then return true end
    end
    return false
end

---Checks that a ship taken out of a docking is where it was put, free of the station.
---@param s table
---@param what string
function DebugTravelTest:checkFree(s, what)
    local ship = myShip()
    self:check(DockingSystem:phaseOf(ship) == nil, "%s: the docking is over (%s)", what,
        tostring(DockingSystem:phaseOf(ship)))
    self:check(not holdsPort(self.station, ship), "%s: its port is free", what)
    self:check(ControlOwnerSystem:ownerOf(ship) == Enums.ControlOwner.Manual, "%s: the player has the controls (%s)",
        what, tostring(ControlOwnerSystem:ownerOf(ship)))
    self:check(not self.dockedView, "%s: the docked screens are gone", what)
    self:checkStays(s, what)
end

---A teleport out of a docking once it has come to `phase`.
---@param name string
---@param phase DockingPhase
local function outOfDocking(name, phase)
    step(name, function(self, s)
        local ship = myShip()
        if not s.asked then
            self.station = s.there or openStation()
            if not s.there then
                if not self:check(self.station ~= nil, "%s: there is a station to dock at", name) then return true end
                s.there = self.station
                DevTools:teleportTo(self.station)
            end
            if PlayerDockingSystem.inReach ~= self.station then return end
            s.asked = self:check(PlayerDockingSystem:dock() and DockingSystem:phaseOf(ship) ~= nil,
                "%s: the ship docks", name)
            if s.asked then DevSwitches.setSpeed(3) end
            return not s.asked
        end
        if not s.target then
            if DockingSystem:phaseOf(ship) ~= phase then return end
            DevSwitches.setSpeed(1)
            put(s, DevTools:nearest(Celestial.Planet))
            return
        end
        if not watched(s) then return end
        self:checkFree(s, name)
        -- The next step starts from open space whatever became of this one.
        DockingSystem:release(ship)
        ControlOwnerSystem:setManual(ship, true)
        return true
    end, DOCK_S)
end

outOfDocking("docked", Enums.DockingPhase.Docked)
outOfDocking("on the way into a port", Enums.DockingPhase.Entering)
outOfDocking("on the way to a station", Enums.DockingPhase.Approaching)

-- No damage ------------------------------------------------------------------------------------------

step("no damage", function(self, s)
    if DevSpawner:isBusy() then return end
    if not s.left then
        s.left = myShip()
        DevSpawner:spawn({ kind = "Fighter", side = DevSpawner.Side.Mine, count = 1, distanceM = 0, fly = true })
        return
    end
    local flown = myShip()
    self:check(flown ~= s.left, "the player flies another ship (%s)", tostring(DevSpawner:status()))
    DevCheats.repair(flown)
    DevCheats.repair(s.left)
    local mine, left = strengthOf(flown), strengthOf(s.left)
    DevCheats.setSafe(true)
    DamageChain.deal(flown, mine / 4)
    DamageChain.deal(s.left, left / 4)
    self:check(strengthOf(flown) == mine, "nothing hurts the ship flown now (%.0f of %.0f left)", strengthOf(flown),
        mine)
    self:check(strengthOf(s.left) < left, "the ship left takes damage (%.0f of %.0f left)", strengthOf(s.left), left)
    DevCheats.setSafe(false)
    DamageChain.deal(flown, mine / 4)
    self:check(strengthOf(flown) < mine, "switched off, the ship flown takes damage again (%.0f of %.0f left)",
        strengthOf(flown), mine)
    return true
end)

---The signs that show in flight now.
---@return string
local function signs()
    local shown = {}
    for _, sign in ipairs(DevSwitches.Signs) do
        if sign.isOn() then shown[#shown + 1] = sign.text end
    end
    return table.concat(shown, ", ")
end

step("the signs", function(self, s)
    if not s.frames then
        self:check(signs() == "", "with nothing on no sign shows (%s)", signs())
        DevCheats.setSafe(true)
        DevSwitches.fullPower = true
        self:check(signs() == "NO DAMAGE, ALWAYS CHARGED", "both switches have their sign (%s)", signs())
        s.frames = 0
    end
    s.frames = s.frames + 1
    if s.frames == SHOT_FRAMES and SHOTS then self.shot = SHOTS .. "/signs.png" end
    if s.frames <= SHOT_FRAMES then return end
    DevCheats.setSafe(false)
    DevSwitches.fullPower = false
    return true
end)

-- A jump ---------------------------------------------------------------------------------------------

step("during a jump", function(self, s)
    if not s.to then
        for _, system in ipairs(DevWorld.systems()) do
            if system.id ~= self.galaxySystem then s.to = system.id break end
        end
        local planet, started = DevTools:nearest(Celestial.Planet), DevWorld.jumpTo(s.to)
        self:check(started, "the jump starts")
        local ok, why = DevTools:teleportTo(planet)
        self:check(ok == false and why ~= nil, "a teleport is refused meanwhile (%s)", tostring(why))
        return not started
    end
    if self.galaxySystem ~= s.to then return end
    local planet = DevTools:nearest(Celestial.Planet)
    self:check(planet == nil or DevTools:teleportTo(planet), "after the jump a teleport works again")
    return true
end, JUMP_S)

-- Last, since a ship put too close burns up, and no other step can run in its wreck.
arrival("star", nearest(Celestial.Star))

function DebugTravelTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    if self.loadJob and not self.loadJob.done then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    self.step = self.step or 1
    local now = steps[self.step]
    if not now then return self:finish() end
    if not self.own then
        self.own, self.stepStart = {}, Engine:getTime()
        Log.Info("DebugTravelTest: at %.0f s: %s", self.stepStart, now.name)
    end
    local late = Engine:getTime() - self.stepStart > now.seconds
    if late then self:check(false, "%s in time", now.name) end
    if late or now.run(self, self.own) then self.step, self.own = self.step + 1, nil end
end

return DebugTravelTest

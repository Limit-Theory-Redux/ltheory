-- The Ship Sizes scenario, pressed through (`regenerate`, the B key) from ship to ship:
-- - Each ship is its kind's: its flight profile, its mass, its hull at its size, its weapons if it has any.
-- - Its hull can turn and roll at its profile's rates.
-- - It takes the last one's place, faces the same way, and lies still there: nothing pushes it off.
-- - P gives it the former flight, faster and with turns that start at once, and back; the overlay says which.
-- - The player flies it, and in first person its hull isn't drawn.
-- - After the last ship the first comes again.
-- - A battleship called for beside a station, where its hull has no room, backs off to where it has.
--
--   LTHEORY_SIZES_SHOTS   a folder: a screenshot of each ship from the chase camera
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/ShipSizesTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/flight.md

local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local ConstructComponents = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local ShipFlightSystem = require('Modules.Constructs.Systems.ShipFlightSystem')
local RenderComp = require('Modules.Rendering.Components').Render
local HullClasses = require('Shared.Economy.HullClasses')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local FlightProfileRegistry = require('Shared.Registries.FlightProfileRegistry')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SimClock = require('Shared.Helpers.SimClock')
local Game = require('States.App.LTheoryRedux')

---@class ShipSizesTest: LimitTheoryRedux
local ShipSizesTest = Subclass("ShipSizesTest", Game)

local SHOTS = os.getenv('LTHEORY_SIZES_SHOTS')
local SETTLE_FRAMES = 30
-- The scenario's ships in its order, from the one after the first round to the first.
local KINDS = { "Hauler", "Frigate", "Freighter", "Battleship", "Fighter" }
-- Seconds each ship is watched, and what counts as lying still (m/s, m).
local WATCH_S, STILL_SPEED, STILL_DRIFT = 1.5, 1, 5
-- Its bounding radius against its hull's size: hulls are longer than they are wide.
local MIN_RADIUS, MAX_RADIUS = 0.5, 2.5

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'ShipSizesTest')

local scenario = Scenarios.find("ShipSizes")
ShipSizesTest.autostartScenario = scenario
ShipSizesTest.autostartSeed = 1

local function units(metres)
    return ScaleConfig:toGameUnits(metres, "starSystem")
end

local function metres(gameUnits)
    return gameUnits / units(1)
end

local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

function ShipSizesTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function ShipSizesTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ShipSizesTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ShipSizesTest: FAILED: " .. what, ...)
    end
    return ok
end

function ShipSizesTest:finish()
    self.finished = true
    Log.Info("ShipSizesTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function ShipSizesTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("ShipSizesTest: saved %s", path)
end

---Presses B, and checks the ship that comes against its kind and the one it replaces.
---@param kindName string
function ShipSizesTest:nextShip(kindName)
    local before = bodyOf(self.playerShip)
    local at, ahead = before:getPos(), before:getRot():getForward()
    scenario.regenerate(self)

    local ship, kind = self.playerShip, ShipKinds[kindName]
    local body = bodyOf(ship)
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    self:check(profile == FlightProfileRegistry:get(Enums.FlightProfile[kind.flightProfile or "Solo"]),
        "%s flies by its kind's profile (%s)", kindName, profile.name)
    self:check(math.abs(body:getMass() / profile.mass - 1) < 1e-3, "%s has its profile's mass (%.0f of %.0f kg)",
        kindName, body:getMass(), profile.mass)
    local pitchRate, yawRate, rollRate = ShipFlightSystem:maxTurnRates(ship)
    self:check(math.min(pitchRate, yawRate) >= profile.pilotTurnRate and rollRate >= profile.pilotRollRate,
        "%s can turn at %g and roll at %g deg/s (its torque holds %.0f and %.0f)", kindName, profile.pilotTurnRate,
        profile.pilotRollRate, math.min(pitchRate, yawRate), rollRate)
    local radius, size = body:getBoundingRadius(), Config.game.shipHulls.scale[HullClasses:sizeOf(kindName)]
    self:check(kind.big or (radius > size * MIN_RADIUS and radius < size * MAX_RADIUS),
        "%s has its size's hull (%.0f m, its size %.0f m)", kindName, metres(radius), metres(size))
    self:check(PlayerArmament:isArmed() == kind.armed, "%s is %s", kindName, kind.armed and "armed" or "unarmed")
    self:check(self.player:getShip() == ship and PlayerManager:getShip() == ship, "%s is the player's", kindName)
    if not self.crowded then
        local moved = metres(body:getPos():distance(at))
        self:check(moved < 1, "%s takes the last ship's place (%.1f m off)", kindName, moved)
    end
    local facing = body:getRot():getForward():dot(ahead)
    self:check(facing > 0.9999, "%s faces the way the last ship did (%.5f)", kindName, facing)
    self:checkSwitch(kindName, profile)
    self.case = { name = kindName, started = SimClock:now(), at = body:getPos() }
end

---Switches the ship to the former flight and back.
---@param kindName string
---@param profile FlightProfile The one it came with
function ShipSizesTest:checkSwitch(kindName, profile)
    local data = self.scenarioData
    local flight = self.playerShip:get(ConstructComponents.FlightProfile)
    local said = table.concat(data.lines, "\n")
    scenario.switchFlight(self)
    local former = flight:getProfile()
    self:check(former.id == profile.id and former.maxSpeed > profile.maxSpeed and former.turnBuildS <= profile.turnBuildS
        and table.concat(data.lines, "\n") ~= said, "%s flies the former way (%.0f m/s, now %.0f m/s)", kindName,
        metres(former.maxSpeed), metres(profile.maxSpeed))
    scenario.switchFlight(self)
    self:check(flight:getProfile() == profile and table.concat(data.lines, "\n") == said, "%s flies as it did again",
        kindName)
    scenario.changeQuickness(self, 1)
    local quicker = flight:getProfile()
    self:check(quicker.pilotTurnRate > profile.pilotTurnRate and quicker.turnBuildS < profile.turnBuildS,
        "%s turns quicker (%.3g deg/s, in %.2g s)", kindName, quicker.pilotTurnRate, quicker.turnBuildS)
    scenario.changeQuickness(self, -1)
    self:check(flight:getProfile() == profile, "%s turns as defined again", kindName)
end

---The ship that came, a while later: where it was, and still.
function ShipSizesTest:checkStill()
    local case, body = self.case, bodyOf(self.playerShip)
    local speed, drift = metres(body:getSpeed()), metres(body:getPos():distance(case.at))
    self:check(speed < STILL_SPEED and drift < STILL_DRIFT, "%s lies still (%.2f m/s, %.2f m from where it came)",
        case.name, speed, drift)
end

---Moves the ship to where a fighter has room beside the station and a battleship hasn't, and calls for
---the battleship.
function ShipSizesTest:crowd()
    self.crowded = true
    local station = bodyOf(self.stations[1])
    local body, large = bodyOf(self.playerShip), Config.game.shipHulls.scale[Enums.ShipHulls.VeryLarge]
    local at, toShip = station:getPos(), body:getRot():getForward()
    local gap = station:getBoundingRadius() + large
    local spot
    repeat
        spot = Position(at.x - toShip.x * gap, at.y - toShip.y * gap, at.z - toShip.z * gap)
        gap = gap - units(50)
    until gap <= 0 or self.world:queryRadius(spot, large, body).len > 0
    self:check(gap > 0 and self.world:queryRadius(spot, body:getBoundingRadius(), body).len == 0,
        "beside the station there is room for a fighter only")
    body:setPos(spot)
    self.scenarioData.index = 4 -- the one before the battleship
    self:nextShip("Battleship")
    local now = bodyOf(self.playerShip)
    local moved = metres(now:getPos():distance(spot))
    self:check(moved > 1 and self.world:queryRadius(now:getPos(), now:getBoundingRadius(), now).len == 0,
        "the battleship backed off to where it has room (%.0f m)", moved)
end

---In first person, the hull of a ship that comes isn't drawn.
function ShipSizesTest:checkFirstPerson()
    self.player:setMode(Enums.CameraMode.FirstPerson)
    scenario.regenerate(self)
    self:check(not self.playerShip:get(RenderComp):isVisible(), "in first person the new ship's hull isn't drawn")
end

function ShipSizesTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.finished then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end

    if self.case then
        if SimClock:now() - self.case.started < WATCH_S then return end
        if SHOTS and not self.case.shot then
            self.case.shot = true
            self.shot = SHOTS .. "/size-" .. (self.crowded and "crowded-" or "") .. self.case.name:lower() .. ".png"
            return
        end
        self:checkStill()
    end
    self.index = (self.index or 0) + 1
    if KINDS[self.index] then return self:nextShip(KINDS[self.index]) end
    if not self.crowded then return self:crowd() end
    self:checkFirstPerson()
    self:finish()
end

return ShipSizesTest

-- The ships' sizes side by side and a dreadnought at work: starts the default scenario with its economy and lines
-- up the warships, a fighter to a dreadnought, before a shipyard. The player then boards the dreadnought, seen by
-- the chase and the orbit camera, and flies it to a point off its bow by the autopilot; back in a fighter, the player
-- targets it and flies into its flank. Checks each ship's length against its size tier, that the orbit camera stands
-- off a ship by its size and a fighter's stays as it was, that the dreadnought turns and gets where it is sent, and
-- that the fighter meets its hull. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_TIER_SHOTS=<folder>   saves pictures there
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr Testbeds/ShipTiers
-- Design: doc/script/ship-generators.md

local Registry        = require('Core.ECS.Registry')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local CameraManager   = require('Modules.Cameras.Managers.CameraManager')
local Physics         = require('Modules.Physics.Components')
local Economy         = require('Modules.Economy.Components')
local PlayerAim       = require('Modules.Player.Managers.PlayerAim')
local PlayerArmament  = require('Modules.Player.Managers.PlayerArmament')
local PlayerManager   = require('Modules.Player.Managers.PlayerManager')
local PlayerShipSwap  = require('Modules.Player.Managers.PlayerShipSwap')
local SpawnerSystem   = require('Modules.Spawning.Systems.SpawnerSystem')
local DrawEx          = require('UI.DrawEx')
local HudViewSpace    = require('UI.HmGui.Components.Hud.Sensor.HudViewSpace')
local HullClasses     = require('Shared.Economy.HullClasses')
local ShipTierDefs    = require('Shared.Definitions.ShipTierDefs')
local ScaleConfig     = require('Config.Gen.UniverseScaleConfig')
local Scenarios       = require('Config.Scenarios')
local SimClock        = require('Shared.Helpers.SimClock')
local Game            = require('States.App.LTheoryRedux')

---@class ShipTiersTestbed: LimitTheoryRedux
local ShipTiers = Subclass("ShipTiersTestbed", Game)

local SHOTS = os.getenv('LTHEORY_TIER_SHOTS')
-- Frames a view settles before its picture.
local SETTLE = 90
-- The line-up, in the picture's own axes: metres right of the shipyard's hull and up from its middle.
local LINE = {
    { kind = "Dreadnought", right = 2500, up = 900 },
    { kind = "Battleship", right = 1100, up = -500 },
    { kind = "Cruiser", right = 2900, up = -500 },
    { kind = "Destroyer", right = 3600, up = -500 },
    { kind = "Frigate", right = 3990, up = -500 },
    { kind = "Corvette", right = 4210, up = -500 },
    { kind = "Fighter", right = 4320, up = -500 },
}
-- The line-up nearer: the ship in the middle of the picture, how far off (metres) and the picture's name.
local NEARER = {
    { kind = "Cruiser", fromM = 3900, name = "sizes-cruiser" },
    { kind = "Frigate", fromM = 1450, name = "sizes-destroyer" },
    { kind = "Corvette", fromM = 520, name = "sizes-corvette" },
}
-- The ships shown one by one from the bow.
local ALONE = { "Corvette", "Destroyer", "Cruiser" }
-- The names: their size (of the picture's height), how far under a ship's middle they stand (of its size on the
-- screen), and on how many lines, by turns, as the small ships lie close together.
local LABEL = { font = "Unageo-Semibold", size = 1 / 55, under = 0.4, lines = 3 }
-- Where the dreadnought is sent (metres ahead and to its right), how near it has to come (its radii), and the sim
-- seconds it may take.
local TRIP, ARRIVED, TRIP_LIMIT_S = { ahead = 9000, right = 9000 }, 2.2, 900
local TIME_SCALE = 4
-- The fighter's run at the dreadnought's flank: from how far off its middle line, how fast (m/s), and for how long.
local RAM = { fromM = 2600, speed = 250, forS = 14 }

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
ShipTiers.autostartScenario = scenario
ShipTiers.autostartSeed = 1

local function body(entity)
    local rb = entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

---`p` moved by `x` along `a` and `y` along `b` (metres).
local function off(p, a, x, b, y)
    local ax, by = metres(x), metres(y or 0)
    b = b or a
    return Position(p.x + a.x * ax + b.x * by, p.y + a.y * ax + b.y * by, p.z + a.z * ax + b.z * by)
end

local function still(ship, position, forward, up)
    local rb = body(ship)
    rb:setPos(position)
    rb:setRot(Quat.FromLookUp(forward, up))
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function ShipTiers:onInit()
    Game.onInit(self)
    self.passed, self.failed = 0, 0
    if SHOTS then self.captureMode = true end
end

function ShipTiers:check(ok, fmt, ...)
    local what = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("ShipTiers: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("ShipTiers: FAILED: %s", what)
    end
end

function ShipTiers:captureTick()
    if not self.shot then return end
    local path = SHOTS .. "/" .. self.shot .. ".png"
    self.shot = nil
    self:captureSave(path)
    Log.Info("ShipTiers: saved %s", path)
end

---Each ship's name and length under it, in the pictures of the line-up.
---@param dt number
function ShipTiers:drawOverlays(dt)
    Game.drawOverlays(self, dt)
    local view = self.named and HudViewSpace.camera({ W = Window:width(), H = Window:height(), s = 1 })
    if not view then return end
    self:immediateUI(function()
        local size = math.floor(2 * view.cy * LABEL.size)
        for i, spec in ipairs(LINE) do
            local rb = body(self.ships[spec.kind])
            local radius = rb:getBoundingRadius()
            local at = HudViewSpace.project(view, rb:getPos(), radius)
            if at.onScreen then
                local y = at.py + at.size * LABEL.under + size * (1.5 + 1.4 * (i % LABEL.lines))
                DrawEx.TextAlpha(LABEL.font, string.format("%s, %.0f m", spec.kind, 2 * radius / metres(1)), size,
                    at.px - view.cx, y, 2 * view.cx, size, 1, 1, 1, 0.9, 0.5, 0.5)
            end
        end
    end)
end

---The picture `name`, once the view has settled; whether it is time to go on.
function ShipTiers:picture(name)
    if self.frames == SETTLE and SHOTS then self.shot = name end
    return self.frames > SETTLE + 5
end

function ShipTiers:go(step)
    self.step, self.frames, self.since = step, 0, SimClock:now()
end

---Seats the player in a ship as the game does (`PlayerShipSwap`): `entry` is the spawner's for a fleet ship or the
---ship flown before's. The guns of the ship left behind fall silent.
function ShipTiers:fly(entry)
    self.guns = self.guns or PlayerArmament:release()
    PlayerArmament:release()
    PlayerManager:setShip(entry.entity)
    PlayerShipSwap:board(self, entry)
    if entry == self.ownEntry then PlayerArmament:adopt(self.weaponCombat, self.guns) end
    self.player:setShip(entry.entity)
end

---The spawner's entry of a ship.
local function entryOf(ship)
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.entity == ship then return entry end
    end
end

local steps = {}

function steps.start(self)
    -- The script flies: no key or button takes the controls from it.
    self.player:setInputBlocked(true)
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then self.yard = station.entity break end
    end
    if not self.yard then
        self.yard = SpawnerSystem:spawnStation({ kind = "Shipyard", owner = SpawnerSystem:getFactions()[1].leader,
            position = SpawnerSystem:besideStation(SpawnerSystem:getStations()[1].entity, 90), seed = 4242 })
    end
    -- The yard's own ships, which don't fire at it.
    local owner = Registry:getEntityById(self.yard:get(Economy.Ownership):getOwner())
    self.own, self.ships = self.playerShip, {}
    for i, spec in ipairs(LINE) do
        self.ships[spec.kind] = SpawnerSystem:spawnAgent({ kind = spec.kind, economy = false, seed = 4242,
            owner = owner, position = SpawnerSystem:besideStation(self.yard, 90 + i) })
    end
    self:go("built")
end

function steps.built(self)
    for _, ship in pairs(self.ships) do
        if not body(ship) then return end
    end
    if self.frames >= 10 then self:go("line") end
end

function steps.line(self)
    if self.frames == 1 then
        -- Seen from the lit side: the picture's right and up, across the way the camera looks.
        local sun = CameraManager:getStarDir()
        self.yaw, self.pitch = math.atan2(sun.x, sun.z) + 0.6, 0.12
        local right = Vec3f(math.cos(self.yaw), 0, -math.sin(self.yaw))
        local up = Vec3f(0, 1, 0)
        local at, hull = body(self.yard):getPos(), body(self.yard):getBoundingRadius() / metres(1)
        for _, spec in ipairs(LINE) do
            local ship = self.ships[spec.kind]
            still(ship, off(at, right, hull + spec.right, up, spec.up), Vec3f(-right.x, 0, -right.z), up)
            local length = 2 * body(ship):getBoundingRadius() / metres(1)
            local tier = HullClasses:tierOf(spec.kind)
            self:check(ShipTierDefs.ofLength(length) == tier, "a %s is %.0f m long, T%d", spec.kind, length, tier)
        end
        self.hudHidden, self.named = true, true
        self:setOrbitFocus(self.ships.Battleship, self:orbitDistances(metres(hull + 3400) * 0.5))
        self.player:setOrbitAngles(self.yaw, self.pitch)
    end
    if self:picture("sizes") then self:go("nearer") end
end

function steps.nearer(self)
    local view = NEARER[self.view or 1]
    if self.frames == 1 then
        self:setOrbitFocus(self.ships[view.kind], self:orbitDistances(metres(view.fromM) / 3))
        self.player:setOrbitAngles(self.yaw + 0.2, self.pitch)
    end
    if not self:picture(view.name) then return end
    self.view = (self.view or 1) + 1
    self:go(NEARER[self.view] and "nearer" or "alone")
end

function steps.alone(self)
    local kind = ALONE[self.shown or 1]
    if self.frames == 1 then
        self.named = false
        self:setOrbitFocus(self.ships[kind], self:orbitDistances(body(self.ships[kind]):getBoundingRadius() * 0.8))
        self.player:setOrbitAngles(self.yaw - 0.7, 0.3)
    end
    if not self:picture(kind:lower()) then return end
    self.shown = (self.shown or 1) + 1
    self:go(ALONE[self.shown] and "alone" or "close")
end

function steps.close(self)
    if self.frames == 1 then
        local ship = self.ships.Dreadnought
        self:setOrbitFocus(ship, self:orbitDistances(body(ship):getBoundingRadius() * 0.55))
        self.player:setOrbitAngles(self.yaw - 0.7, 0.3)
    end
    if self:picture("dreadnought-close") then self:go("board") end
end

function steps.board(self)
    local ship, orbit = self.ships.Dreadnought, self.player.controllers[Enums.CameraMode.Orbit]
    if self.frames == 1 then
        self.hudHidden = false
        self.player:setOrbitTarget(nil)
        self.fighterDistances = orbit:getDistances()
        self.ownEntry = PlayerShipSwap:entryOfFlown(self, self.own)
        self:fly(entryOf(ship))
        self.player:setMode(Enums.CameraMode.Orbit)
        local radius, distances = body(ship):getBoundingRadius(), orbit:getDistances()
        self:check(distances.distance >= 2.9 * radius and distances.minDistance > radius,
            "aboard a dreadnought the orbit camera stands %.1f radii off, %.1f at the nearest",
            distances.distance / radius, distances.minDistance / radius)
    end
    if self:picture("dreadnought-orbit") then
        self.player:setMode(Enums.CameraMode.Chase)
        self:go("chase")
    end
end

function steps.chase(self)
    if not self:picture("dreadnought-chase") then return end
    local ship = self.ships.Dreadnought
    local rb = body(ship)
    local rot = rb:getRot()
    self.goal = off(rb:getPos(), rot:getForward(), TRIP.ahead, rot:getRight(), TRIP.right)
    self.heading = rot:getForward()
    AutoPilotSystem:engageRoute(ship, { self.goal })
    self:go("trip")
end

function steps.trip(self)
    EventBus:setTimeScale(TIME_SCALE)
    local rb, elapsed = body(self.ships.Dreadnought), SimClock:now() - self.since
    local f = rb:getRot():getForward()
    local turned = math.deg(math.acos(math.max(-1, math.min(1, f:dot(self.heading)))))
    self.turned = math.max(self.turned or 0, turned)
    if elapsed - (self.toldAt or 0) > 30 then
        self.toldAt = elapsed
        Log.Info("ShipTiers: %.0f s: %.1f km to go at %.0f m/s, turned %.0f deg", elapsed,
            rb:getPos():distance(self.goal) / metres(1000), rb:getVelocity():length() / metres(1), turned)
    end
    local near = rb:getPos():distance(self.goal) / rb:getBoundingRadius()
    if near > ARRIVED and elapsed < TRIP_LIMIT_S then return end
    EventBus:setTimeScale(1)
    self:check(near <= ARRIVED and self.turned > 30, "the dreadnought got there in %.0f s (%.1f radii off, turned %.0f "
        .. "degrees)", elapsed, near, self.turned)
    AutoPilotSystem:disengage(self.ships.Dreadnought)
    self:go("target")
end

function steps.target(self)
    local ship = self.ships.Dreadnought
    if self.frames == 1 then
        local rb = body(ship)
        local rot = rb:getRot()
        still(ship, rb:getPos(), rot:getForward(), rot:getUp())
        self:fly(self.ownEntry)
        still(self.own, off(rb:getPos(), rot:getRight(), 7000, rot:getForward(), 3000),
            Vec3f(-rot:getRight().x, -rot:getRight().y, -rot:getRight().z), rot:getUp())
        self.player:setMode(Enums.CameraMode.Chase)
        local distances = self.player.controllers[Enums.CameraMode.Orbit]:getDistances()
        self:check(distances.distance == self.fighterDistances.distance
            and distances.minDistance == self.fighterDistances.minDistance, "back in a fighter it stands as before")
    end
    -- (Just before the picture: the target panel shows for a while.)
    if self.frames == SETTLE - 40 then PlayerAim:pick(ship) end
    if self:picture("dreadnought-target") then self:go("ram") end
end

function steps.ram(self)
    local dread, own = body(self.ships.Dreadnought), body(self.own)
    local right = dread:getRot():getRight()
    if self.frames == 1 then
        local from = off(dread:getPos(), right, RAM.fromM)
        still(self.own, from, Vec3f(-right.x, -right.y, -right.z), dread:getRot():getUp())
        self.nearest = math.huge
    end
    -- Pushed on until it meets the hull, which takes its speed.
    local speed, v = metres(RAM.speed), own:getVelocity()
    local along = -(v.x * right.x + v.y * right.y + v.z * right.z)
    if self.frames > 5 and along < speed / 2 then self.hit = true end
    -- (The dreadnought lies still, whatever its crew does.)
    dread:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    if not self.hit then
        own:setVelocity(Vec3f(-right.x * speed, -right.y * speed, -right.z * speed), Vec3f(0, 0, 0))
    end
    local p, c = own:getPos(), dread:getPos()
    local side = ((p.x - c.x) * right.x + (p.y - c.y) * right.y + (p.z - c.z) * right.z) / metres(1)
    self.nearest = math.min(self.nearest, side)
    if SimClock:now() - self.since < RAM.forS then return end
    self:check(self.hit and self.nearest > 0 and self.nearest < RAM.fromM / 2,
        "a fighter flown at its flank is stopped by its hull (%.0f m from its middle line)", self.nearest)
    Log.Info("ShipTiers: %d checks passed, %d failed", self.passed, self.failed)
    self.done = true
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param data EventData
function ShipTiers:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.frames = (self.frames or 0) + 1
    steps[self.step or "start"](self)
end

return ShipTiers

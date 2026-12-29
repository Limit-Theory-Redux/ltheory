-- A dreadnought's own wormhole (doc/script/travel-and-weather.md, "A ship's own wormhole"): starts the game into the
-- Galaxy scenario, has the player fly a dreadnought and makes a small fleet that follows it. Checks that no charge
-- starts by a station and that one does clear of it, that hits knock charge out, that it can be broken off and starts
-- from nothing again, and that a save and a load keep it. Then the wormhole opens: the fleet goes in first, the player
-- last, and at the far end the fleet waits, still following, while the way out falls shut. After that the player goes
-- over to a fighter and orders the dreadnought and a frigate back to where they came from: its captain opens the way,
-- both go through it as records in transit, and come out of a wormhole there once the player is back too. Most of each
-- charge is skipped. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_JUMP_PART    half of it, with one jump instead of two: "player" ends once the player is through; "captain"
--                        starts with the captain's jump, from the system the game starts in to one next door
--   LTHEORY_JUMP_SHOTS   a folder: screenshots of the charge, the open wormhole, the way in and both far ends
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Travel/OwnWormholeJumpTest

local Scenarios         = require('Config.Scenarios')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local Registry          = require('Core.ECS.Registry')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local DamageEvents      = require('Shared.Helpers.DamageEvents')
local CoreComponents    = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Constructs        = require('Modules.Constructs.Components')
local RenderingComponents = require('Modules.Rendering.Components')
local HullCut           = require('Shared.Rendering.HullCut')
local Economy           = require('Modules.Economy.Components')
local ShipFit           = require('Modules.Fitting.ShipFit')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local CameraEntity      = require('Modules.Cameras.Entities').Camera
local CameraManager     = require('Modules.Cameras.Managers.CameraManager')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipSwap    = require('Modules.Player.Managers.PlayerShipSwap')
local FarAssets         = require('Modules.Player.Managers.FarAssets')
local DevSpawner        = require('Shared.Tools.DevSpawner')
local FrameScheduler    = require('Shared.Tools.FrameScheduler')
local Travel            = require('Modules.Travel')
local GameSave          = require('States.GameSave')
local Game              = require('States.App.LTheoryRedux')

---@class OwnWormholeJumpTest: LimitTheoryRedux
local Test = Subclass("OwnWormholeJumpTest", Game)

local SLOT = "test-own-wormhole-jump"
local SHOTS = os.getenv('LTHEORY_JUMP_SHOTS')
local PART = os.getenv('LTHEORY_JUMP_PART')
-- Simulated seconds a step may take before it counts as failed (a jump holds the clock still), and real ones the
-- whole test may.
local STEP_S, TEST_S = 240, 840
-- The ships that follow the dreadnought: kinds and how many of each.
local FLEET = { { "Fighter", 2 }, { "Frigate", 1 } }
-- The charge the wait is cut short to: a little before the wormhole begins to show, and most of the way through that.
local BEFORE_S, NEARLY_S = 118, 165
-- Metres a second: slower than this, the captain's ship has come to rest.
local REST_MS = 10
-- Metres a second: a ship left at rest that gets faster than this was shoved, or carried off.
local SHOVED_MS = 300
-- Metres: how far astern of the captain's ship the frigate is as the wormhole opens.
local ASTERN_M = 5000
-- Milliseconds a frame for the hulls while the ships are made: a dreadnought's takes minutes at the game's own few when
-- its worker doesn't answer in time.
local BUDGET_MS = 100
-- Seconds the eye has at most for its way back up from the ship's axis at the far end, longer where frames are slow.
local EYE_S = 7
-- How far the ships that went first may be from the player's at the far end (metres).
local WAITS_M = 6000
-- How far from the wormhole a captain's ships come out of they may be at first (metres).
local COMES_M = 30000

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
Test.autostartScenario = scenario
Test.autostartSeed = 1

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function metres(u) return ScaleConfig:toRealMeters(u, "starSystem") end

local function bodyOf(ship) return ship:get(PhysicsComponents.RigidBody):getRigidBody() end

---@return WormholeDriveComponent
local function driveOf(ship) return Travel.WormholeDriveSystem:driveOf(ship) end

---Whether there is an open one, or its gas, at a far end.
local function hasExit() return next(Travel.WormholeDriveSystem.exits) ~= nil end

---The player's ships of one kind, live here.
---@param kind string
---@return Entity[]
local function shipsOf(kind)
    local out = {}
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.kind == kind and PlayerFleet:owns(entry.entity) then out[#out + 1] = entry.entity end
    end
    return out
end

---The player's ship of one kind that is nearest another of theirs.
---@param kind string
---@param to Entity
---@return Entity|nil
local function nearestOf(kind, to)
    local best, least, at = nil, math.huge, EntityPosition.Get(to)
    for _, ship in ipairs(shipsOf(kind)) do
        local d = EntityPosition.Get(ship):distance(at)
        if ship.id ~= to.id and d < least then best, least = ship, d end
    end
    return best
end

local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
---The player's ships that follow theirs.
---@return Entity[]
local function followers()
    local out = {}
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        if PlayerFleet:commandOf(ship) == "follow" then out[#out + 1] = ship end
    end
    return out
end

-- Where a camera of its own looks from and at, in a wormhole's frame: along its right, up and forward axes, in
-- lengths of the ship that opened it, or in the opening's radii.
local VIEWS = {
    whole = { L = true, { 1.25, 0.42, 1.15 }, { 0, 0, 0.75 } },
    fleet = { { 1.0, 0.5, 3.0 }, { 0, 0, 0.5 } },
    half = { L = true, { 0.9, 0.32, 0.8 }, { 0, 0, 0.12 } },
}

function Test:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function Test:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("OwnWormholeJumpTest: saved %s", path)
end

---Has one picture taken under a name, the first time it is asked for; one a frame.
---@param name string
function Test:shoot(name)
    self.shots = self.shots or {}
    if not SHOTS or self.shots[name] or self.shot then return end
    self.shots[name] = true
    self.shot = string.format("%s/%s.png", SHOTS, name)
end

---Looks at a wormhole from one of `VIEWS`, without the HUD; only for pictures.
---@param name string
---@param wormhole OwnWormhole
---@param half number Half the length of the ship
function Test:look(name, wormhole, half)
    if not SHOTS then return end
    if not self.camera or not Registry:hasEntity(self.camera) then
        self.camera = CameraEntity()
        CameraManager:registerCamera("OwnWormholeJump", self.camera)
    end
    local view, frame = VIEWS[name], wormhole.frame
    local scale = view.L and 2 * half or frame.radius
    local function place(p)
        local m, r, u, f = frame.mouth, frame.r, frame.u, frame.f
        local a, b, c = p[1] * scale, p[2] * scale, p[3] * scale
        return Position(m.x + r.x * a + u.x * b + f.x * c, m.y + r.y * a + u.y * b + f.y * c,
            m.z + r.z * a + u.z * b + f.z * c)
    end
    local from, to = place(view[1]), place(view[2])
    local transform = self.camera:get(PhysicsComponents.Transform)
    transform:setPos(from)
    transform:setRot(Quat.FromLookUp(Vec3f(to.x - from.x, to.y - from.y, to.z - from.z):normalize(), frame.u))
    self.hudHidden, self.looks = true, true
    CameraManager:setActiveCamera("OwnWormholeJump")
end

---Looks from near one of the ships that went ahead at it, and past it at the player's ship, without the HUD.
---@param near Entity|nil
---@param wormhole OwnWormhole The one the player's ship came out of
function Test:lookPast(near, wormhole)
    if not SHOTS or not near then return end
    if self.player:getMode() ~= Enums.CameraMode.Chase then self:lookBack() end
    self:look("half", wormhole, self.leads.half)
    local p, q, u = EntityPosition.Get(near), EntityPosition.Get(self.playerShip), wormhole.frame.u
    local reach = bodyOf(near):getBoundingRadius()
    local way = Vec3f(q.x - p.x, q.y - p.y, q.z - p.z):normalize()
    local side = way:cross(u):normalize()
    -- On the far side of it from the player's ship, a little beside and above the line between the two.
    local function off(axis, back, across, above)
        return p[axis] - way[axis] * back * reach + side[axis] * across * reach + u[axis] * above * reach
    end
    local from = Position(off("x", 3.4, 1.7, 0.9), off("y", 3.4, 1.7, 0.9), off("z", 3.4, 1.7, 0.9))
    local toNear = Vec3f(p.x - from.x, p.y - from.y, p.z - from.z):normalize()
    local toFar = Vec3f(q.x - from.x, q.y - from.y, q.z - from.z):normalize()
    local transform = self.camera:get(PhysicsComponents.Transform)
    transform:setPos(from)
    transform:setRot(Quat.FromLookUp((toNear + toFar):normalize(), u))
end

---Follows the bridge view's eye as it goes back up from the ship's axis: how high it is, and its largest step.
---@return number height In the ship's radii
function Test:followEye()
    local eye, p, body = CameraManager:getEye(), EntityPosition.Get(self.playerShip), bodyOf(self.playerShip)
    local u = body:getRot():getUp()
    local height = ((eye.x - p.x) * u.x + (eye.y - p.y) * u.y + (eye.z - p.z) * u.z) / body:getBoundingRadius()
    local seen = self.eye or { from = height, last = height, step = 0 }
    seen.step, seen.last = math.max(seen.step, math.abs(height - seen.last)), height
    self.eye = seen
    return height
end

---Gives the view back to the player's ship.
---@param mode integer|nil The camera mode, the chase view by default
function Test:lookBack(mode)
    if not SHOTS then return end
    self.hudHidden, self.looks = false, false
    self.player:setMode(mode or Enums.CameraMode.Chase)
end

---Takes the pictures of the player's way in: from the bridge before it reaches the opening, then from outside with the
---ship half through, and back on the bridge before the ship is gone: the player goes on in the lane from there.
function Test:shootWayIn()
    local wormhole, gone = self.leads, Travel.PassageSystem:goneOf(self.playerShip)
    if not SHOTS or self.isSeenIn then return end
    if not self.onBridge then
        self.onBridge = true
        return self:lookBack(Enums.CameraMode.FirstPerson)
    end
    if not self.shots["3-bridge"] then
        local eye, m, f = CameraManager:getEye(), wormhole.frame.mouth, wormhole.frame.f
        local before = ((eye.x - m.x) * f.x + (eye.y - m.y) * f.y + (eye.z - m.z) * f.z) / wormhole.frame.radius
        if before < 0.7 then self:shoot("3-bridge") end
        return
    end
    -- The picture is taken at the frame's end.
    if self.shot then return end
    if gone < 0.6 then
        -- The first person view hides the hull it looks out of.
        if self.player:getMode() ~= Enums.CameraMode.Chase then self:lookBack() end
        self:look("half", wormhole, wormhole.half)
    end
    if gone > 0.45 and self.looks and not self.shots["4-half"] then
        self:logDrawn(wormhole)
        self:shoot("4-half")
    end
    if self.shots["4-half"] and not self.shot or gone >= 0.6 then
        self.isSeenIn = true
        self:lookBack(Enums.CameraMode.FirstPerson)
    end
end

---Logs what is drawn near a wormhole, or large in the view: each thing, where it is in the wormhole's frame (metres to
---its right, up and out of it), how large it is, and whether the opening cuts it; and what is drawn without a body.
---@param wormhole OwnWormhole
function Test:logDrawn(wormhole)
    local frame = wormhole.frame
    local m, r, u, f, eye = frame.mouth, frame.r, frame.u, frame.f, CameraManager:getEye()
    local bodiless = {}
    for entity, render in Registry:view(RenderingComponents.Render) do
        local component = entity:get(PhysicsComponents.RigidBody)
        local body = component and component:getRigidBody()
        local p = body and body:getPos()
        local x, y, z = p and p.x - m.x, p and p.y - m.y, p and p.z - m.z
        local off = p and math.sqrt(x * x + y * y + z * z)
        if not p and render:isVisible() then bodiless[#bodiless + 1] = tostring(entity) end
        if off and (off < units(80000) or body:getBoundingRadius() > 0.004 * p:distance(eye)) then
            local cut = HullCut.of(entity.id)
            Log.Info("OwnWormholeJumpTest: drawn %s, %.0f %.0f %.0f m, radius %.0f m, %s", tostring(entity),
                metres(x * r.x + y * r.y + z * r.z), metres(x * u.x + y * u.y + z * u.z),
                metres(x * f.x + y * f.y + z * f.z), metres(body:getBoundingRadius()),
                cut and (cut.inside and "cut, seen inside" or "cut") or "whole")
        end
    end
    Log.Info("OwnWormholeJumpTest: drawn without a body: %s", table.concat(bodiless, ", "))
end

---Follows the ships that wait while the way out stands open: the least gap to the player's ship (from its box to the
---sphere round theirs, so the true gap is no smaller), what they lose, and whether one starts its travel drive.
function Test:watchFleet()
    local own, box = bodyOf(self.playerShip), Box3f()
    own:getBoundingBoxLocal(box)
    local q, rot = own:getPos(), own:getRot()
    local r, u, f = rot:getRight(), rot:getUp(), rot:getForward()
    local w = self.waits or { gap = math.huge, health = {}, lost = 0, drives = 0 }
    self.waits = w
    for _, ship in ipairs(followers()) do
        local p, reach = bodyOf(ship):getPos(), bodyOf(ship):getBoundingRadius()
        local x, y, z = p.x - q.x, p.y - q.y, p.z - q.z
        local a, b, c = x * r.x + y * r.y + z * r.z, x * u.x + y * u.y + z * u.z, -(x * f.x + y * f.y + z * f.z)
        a = math.max(box.lowerx - a, 0, a - box.upperx)
        b = math.max(box.lowery - b, 0, b - box.uppery)
        c = math.max(box.lowerz - c, 0, c - box.upperz)
        w.gap = math.min(w.gap, metres(math.sqrt(a * a + b * b + c * c) - reach))
        local health = ship:get(CoreComponents.Health):getCurrentHealth() + ship:get(Constructs.Defense):getArmor()
        w.lost = w.lost + math.max(0, (w.health[ship.id] or health) - health)
        w.health[ship.id] = health
        if ship:get(Constructs.TravelDrive):getState() ~= "idle" then w.drives = w.drives + 1 end
    end
end

function Test:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("OwnWormholeJumpTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("OwnWormholeJumpTest: FAILED: " .. what, ...)
    end
    return ok
end

function Test:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("OwnWormholeJumpTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function Test:go(step)
    Log.Info("OwnWormholeJumpTest: %s (%.0f s in)", step, self.clock:getElapsed())
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function Test:elapsed() return MarketplaceSystem:now() - self.stepStart end

---Puts the player's ship at a place, at rest, with its fleet beside it.
---@param at Position
function Test:putAt(at)
    local rot = bodyOf(self.playerShip):getRot()
    self:placeShip(self.playerShip, at, rot:getForward(), 0)
    for i, ship in ipairs(self.fleet) do
        bodyOf(ship):setPos(Position(at.x + units(1500) * (i % 2 == 0 and 1 or -1), at.y,
            at.z - units(1200) * math.ceil(i / 2)))
        bodyOf(ship):setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
end

---Has ships of the player's made beside theirs; nil until they are there.
---@param order DevShipOrder
---@return Entity[]|nil
function Test:make(order)
    if DevSpawner:isBusy() then return nil end
    self.asked, self.ready = self.asked or {}, self.ready or {}
    if self.ready[order.kind] then return self.ready[order.kind] end
    local asked = self.asked[order.kind] or 0
    -- Asked once more when a hull took too long: it goes on being made meanwhile.
    if asked == 0 or asked == 1 and #DevSpawner.made == 0 then
        self.budgetMs = self.budgetMs or FrameScheduler.budgetMs
        FrameScheduler.budgetMs = BUDGET_MS
        if DevSpawner:spawn(order) then self.asked[order.kind] = asked + 1 end
        return nil
    end
    FrameScheduler.budgetMs = self.budgetMs
    self.ready[order.kind] = DevSpawner.made
    return DevSpawner.made
end

local steps = {}

-- The player flies a new dreadnought.
function steps.place(self)
    if #SpawnerSystem:getStations() == 0 then return end
    local order = { kind = "Dreadnought", side = DevSpawner.Side.Mine, count = 1, distanceM = 3000, fly = true }
    local made = self:make(order)
    if not made then return end
    if not self:check(made[1] ~= nil and made[1] == self.playerShip and driveOf(self.playerShip) ~= nil,
        "the player flies a dreadnought, which has a drive for wormholes (%s)", tostring(DevSpawner:status())) then
        return self:finish()
    end
    self:go("fleet")
end

-- With two fighters and a frigate behind it.
function steps.fleet(self)
    local fleet = {}
    for _, row in ipairs(FLEET) do
        local made = self:make({ kind = row[1], side = DevSpawner.Side.Mine, count = row[2], distanceM = 1500 })
        if not made then return end
        for _, ship in ipairs(made) do fleet[#fleet + 1] = ship end
    end
    for _, ship in ipairs(fleet) do if not agentOf(ship) then return end end
    self.fleet = fleet
    local result = PlayerFleet:command(self.fleet, "follow")
    self:check(#result.ordered == 3, "three ships take the order to follow it (%d)", #result.ordered)
    self:go(PART == "captain" and "aboard" or "near")
end

---Puts the player's ship and its fleet where a wormhole can open.
---@param to integer
---@return string|nil why It still can't
function Test:goClear(to)
    local WormholeDriveSystem = Travel.WormholeDriveSystem
    local why, centre, reach = WormholeDriveSystem:blockedWhy(self.playerShip, to)
    -- Away from whatever is too near, one after the other.
    local tries = 0
    while centre and tries < 8 do
        self:putAt(WormholeDriveSystem:clearOf(self.playerShip, centre, reach))
        why, centre, reach = WormholeDriveSystem:blockedWhy(self.playerShip, to)
        tries = tries + 1
    end
    return why
end

---The player leaves the dreadnought to its captain and goes over to a fighter of the fleet (not the ship they left
---behind for the dreadnought, which is far off).
---@return boolean ok
function Test:goOver()
    self.capital, self.escort = self.playerShip, nearestOf("Frigate", self.playerShip)
    local fighter = nearestOf("Fighter", self.playerShip)
    if not self:check(fighter ~= nil and self.escort ~= nil, "a fighter to go over to, and a frigate") then
        return false
    end
    return self:check(PlayerShipSwap:flyInSpace(fighter), "the player goes over to a fighter")
end

---Follows how fast a ship left at rest gets, and logs each sudden gain with the ships near it and their drives.
---@param ship Entity
function Test:watchSpeed(ship)
    local body = bodyOf(ship)
    local at, speed = body:getPos(), metres(body:getSpeed())
    if speed > (self.speedWas or 0) + 50 then
        local near = {}
        for other in Registry:view(Constructs.TravelDrive) do
            local rb = other ~= ship and other:get(PhysicsComponents.RigidBody)
            local off = rb and metres(rb:getRigidBody():getPos():distance(at)) or math.huge
            if off < 20000 then
                near[#near + 1] = string.format("%s %.0f m off, drive %s", tostring(other), off,
                    other:get(Constructs.TravelDrive):getState())
            end
        end
        Log.Info("OwnWormholeJumpTest: from %.0f to %.0f m/s at once, %.1f s into '%s', own drive %s; near: %s",
            self.speedWas or 0, speed, self:elapsed(), tostring(self.step),
            ship:get(Constructs.TravelDrive):getState(), table.concat(near, ", "))
    end
    self.speedWas, self.fastest = speed, math.max(self.fastest or 0, speed)
end

---Puts the frigate astern of the captain's ship until the wormhole stands open, and follows from then on how fast the
---ship gets before its own way in, and whether the frigate goes in before it.
---@param wormhole OwnWormhole
function Test:keepAstern(wormhole)
    local passages = Travel.PassageSystem
    if passages:isPassing(self.capital) then return end
    local isOpen = wormhole:standsOpen()
    if wormhole.phase == "tear" or isOpen and not self.drifts then
        local body, escort = bodyOf(self.capital), bodyOf(self.escort)
        local at, forward = body:getPos(), body:getRot():getForward()
        local back = units(ASTERN_M)
        escort:setPos(Position(at.x - forward.x * back, at.y - forward.y * back, at.z - forward.z * back))
        escort:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    if not isOpen then return end
    self.drifts = math.max(self.drifts or 0, metres(bodyOf(self.capital):getSpeed()))
    self.escortWent = self.escortWent or passages:isPassing(self.escort)
end

-- Only the captain's jump: the player goes over to a fighter where a wormhole can open.
function steps.aboard(self)
    self.home = self.galaxy.systems[self.galaxySystem].links[1]
    local why = self:goClear(self.home)
    if not self:check(why == nil, "clear of all that is too near (%s)", tostring(why)) or not self:goOver() then
        return self:finish()
    end
    self:go("order")
end

-- By a station no charge starts; clear of it one does.
function steps.near(self)
    local WormholeDriveSystem = Travel.WormholeDriveSystem
    self.home, self.away = self.galaxySystem, self.galaxy.systems[self.galaxySystem].links[1]
    if not self:check(self.away ~= nil, "a system lies next door") then return self:finish() end
    local station = SpawnerSystem:getStations()[1].entity
    local p, r = EntityPosition.Get(station), bodyOf(station):getBoundingRadius()
    self:putAt(Position(p.x, p.y + r + units(12000), p.z))
    local ok, why, centre = WormholeDriveSystem:begin(self.playerShip, self.away)
    self:check(not ok and centre ~= nil, "12 km from a station no charge starts (%s)", tostring(why))
    ok, why = WormholeDriveSystem:begin(self.playerShip, self.home)
    self:check(not ok, "nor one to the system it is in (%s)", tostring(why))
    why = self:goClear(self.away)
    WormholeDriveSystem:beginForPlayer(self.away)
    if not self:check(driveOf(self.playerShip).to == self.away, "clear of it the charge starts (%s)",
        tostring(why)) then
        return self:finish()
    end
    self:go("charge")
end

-- The charge grows, a hit takes some of it, and it can be broken off.
function steps.charge(self)
    if self:elapsed() < 5 then return end
    local ship, drive = self.playerShip, driveOf(self.playerShip)
    self:check(math.abs(drive.charge - self:elapsed()) < 1, "it charges a second a second (%.1f in %.1f s)",
        drive.charge, self:elapsed())
    self:check(not drive.wormhole, "and shows nothing yet")
    self:check(ship:get(Constructs.TravelDrive):isReserved() == true, "the travel drive is kept off meanwhile")
    drive.charge = 60
    local cfg = Config.game.wormholeDrive
    -- Damage worth half of what empties it.
    local hit = ShipFit.strengthOf(ship) * cfg.hitShare * 0.5
    DamageEvents:report(ship.id, nil, hit)
    self:check(drive.charge < 1, "damage worth half a charge leaves nothing of a third (%.1f)", drive.charge)
    drive.charge = cfg.chargeS - 20
    DamageEvents:report(ship.id, nil, hit)
    self:check(math.abs(drive.charge - (cfg.chargeS * 0.5 - 20)) < 1, "and half of one of a fuller one (%.1f)",
        drive.charge)
    self:check(Travel.WormholeDriveSystem:stop(ship) and drive.to == nil and drive.charge == 0,
        "broken off, the charge is gone")
    Travel.WormholeDriveSystem:beginForPlayer(self.away)
    self:check(drive.charge == 0 and drive.to == self.away, "the next starts from nothing")
    drive.charge = 90
    self:check(self:saveGame(SLOT, { name = "OwnWormholeJumpTest" }), "the game starts saving while it charges")
    self:go("saved")
end

function steps.saved(self)
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self:go("loaded")
end

function steps.loaded(self)
    self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    local drive = driveOf(self.playerShip)
    if not self:check(drive ~= nil and drive.to == self.away and drive.charge >= 89 and drive.charge < 100,
        "it charges on from where it was (%s s, system %s)", tostring(drive and drive.charge),
        tostring(drive and drive.to)) then
        return self:finish()
    end
    self.fleet = followers()
    self:check(#self.fleet == 3, "three still follow it (%d)", #self.fleet)
    drive.charge = BEFORE_S
    self:go("gather")
end

-- The wormhole gathers, the wing takes its places, and it opens.
function steps.gather(self)
    local drive = driveOf(self.playerShip)
    local wormhole = drive.wormhole
    if not wormhole then return end
    if not self.gathers then
        self.gathers = true
        self:check(math.abs(drive.charge - (Config.game.wormholeDrive.chargeS - Config.game.wormholeDrive.gatherS)) < 1,
            "it shows for the last minute only (from %.0f s)", drive.charge)
    end
    self:look("whole", wormhole, wormhole.half)
    if drive.charge > 150 then self:shoot("1-gather") end
    if self:elapsed() > 35 and drive.charge < NEARLY_S then drive.charge = NEARLY_S end
    if not wormhole:standsOpen() then return end
    self:check(not Travel.WormholeDriveSystem:stop(self.playerShip), "once it is open it can't be broken off")
    self.leads = wormhole
    self:go("fleetIn")
end

-- The fleet goes in, then the player.
function steps.fleetIn(self)
    if self.galaxySystem == self.away then
        self:check(self.playerGoes == true, "the player's ship went in after them")
        self:check(self.through == self.leads, "the jump went through the wormhole, to system %d", self.away)
        self:go("landed")
        return steps.landed(self)
    end
    local drive = driveOf(self.playerShip)
    if not drive.isGoing then
        self:look("fleet", self.leads, self.leads.half)
        for _, at in ipairs({ 5, 7, 8, 9, 10 }) do
            if self:elapsed() > at then self:shoot("2-fleet-" .. at) end
        end
    end
    local gone = 0
    for _, t in ipairs(FarAssets.travelling) do if t.isLed then gone = gone + 1 end end
    if not drive.isGoing then return end
    if not self.playerGoes then
        self.playerGoes = true
        self:check(gone == 3, "the fleet is through before the player's ship goes (%d of 3)", gone)
        self:check(gone < 3 or FarAssets.travelling[1].record.ships == 1, "each as a record in transit")
    end
    self:shootWayIn()
end

-- At the far end.
function steps.landed(self)
    self:shoot("5-landed")
    local drive = driveOf(self.playerShip)
    if not self:check(drive ~= nil, "in the dreadnought") then return self:finish() end
    local fleet, far = followers(), 0
    for _, ship in ipairs(fleet) do
        far = math.max(far, metres(EntityPosition.Get(ship):distance(EntityPosition.Get(self.playerShip))))
    end
    self:check(#fleet == 3 and far <= WAITS_M, "the fleet waits there, still following (%d of 3, farthest %.0f m)",
        #fleet, far)
    local gate = self.gates and self.gates[self.home]
    if gate then
        local off = metres(EntityPosition.Get(gate):distance(EntityPosition.Get(self.playerShip)))
        self:check(off > 30000, "it came out beside the gate, not from it (%.0f km off)", off / 1000)
    end
    self:check(hasExit(), "the wormhole it came out of stands open")
    self:check(drive.to == nil and drive.charge == 0, "the drive starts from nothing")
    self:go("shuts")
end

function steps.shuts(self)
    local _, exit = next(Travel.WormholeDriveSystem.exits)
    if exit then self:watchFleet() end
    if not self.eyeUpAt then
        local isUp = not SHOTS or self:followEye() > 0.49 or self:elapsed() > EYE_S
        if self:elapsed() > 1.5 then self:shoot("5-bridge-out") end
        if not isUp then return end
        self.eyeUpAt = self:elapsed()
    end
    if self.eye and not self.eye.isChecked then
        self.eye.isChecked = true
        self:check(self.eye.from < 0.05 and self.eye.last > 0.45 and self.eye.step < 0.03,
            "from the bridge the eye goes back up smoothly (from %.2f to %.2f radii, %.3f at most in a frame)",
            self.eye.from, self.eye.last, self.eye.step)
    end
    if exit then
        self:lookPast(shipsOf("Frigate")[1], exit.wormhole)
        if self:elapsed() > self.eyeUpAt + 1.5 then self:shoot("6-fleet-waits") end
    end
    if exit then return end
    self:lookBack()
    local w = self.waits
    self:check(w ~= nil and w.gap > 0 and w.lost == 0 and w.drives == 0,
        "the fleet keeps clear of it meanwhile (%.0f m at least, %.0f damage, %d frames under the travel drive)",
        w and w.gap or 0, w and w.lost or 0, w and w.drives or 0)
    self:check(self:elapsed() < 60, "it falls shut once all are out (%.0f s)", self:elapsed())
    if PART == "player" or not self:goOver() then return self:finish() end
    self:go("order")
end

-- Its captain opens the way on the order to jump, and the frigate goes with it.
function steps.order(self)
    self:watchSpeed(self.capital)
    if not agentOf(self.capital) or self:elapsed() < 2 then return end
    self.half = Travel.PassageSystem:sizeOf(self.capital)
    local result = PlayerFleet:command({ self.capital, self.escort }, "jump", self.home)
    self:check(#result.ordered == 2, "the dreadnought and the frigate take the order to jump (%d; %s)", #result.ordered,
        tostring(result.ack))
    self:go("captain")
end

-- The dreadnought goes last: with it gone the test goes on, whichever way the frigate took.
function steps.captain(self)
    local own = 0
    for _, t in ipairs(FarAssets.travelling) do
        if t.to == self.home and t.wormhole then own = own + 1 end
    end
    if not Registry:hasEntity(self.capital) then
        self:check(own == 2, "both are on their way through the wormhole, not the gate (%d of 2)", own)
        self:check(self.drifts ~= nil and self.drifts < REST_MS and not self.escortWent,
            "a frigate astern as it opens leaves the dreadnought alone (%.0f m/s at most) and goes on with it (%s)",
            self.drifts or -1, self.escortWent and "it went ahead" or "it waited")
        local most = self.mostGone or 0
        self:check(most > 0.5, "the dreadnought flew into it itself (%.2f of it seen go through)", most)
        self:lookBack()
        for i, t in ipairs(FarAssets.travelling) do
            -- One after the other, as they went in.
            t.arriveAt = MarketplaceSystem:now() + 30 + i
            -- As ships far from the player leave: asleep, which must not keep them from coming out at the wormhole.
            t.record.sections["ecs.entities"].data.recipes[t.record.root].dormant = true
        end
        local ok, why = self:switchSystem(self.home)
        if not self:check(ok, "the player jumps after them (%s)", tostring(why)) then return self:finish() end
        return self:go("home")
    end
    local drive = driveOf(self.capital)
    if drive.to and not self.captainCharges then
        self.captainCharges = true
        self:check(drive.to == self.home, "its captain charges for the system in the order (%s)", tostring(drive.to))
    end
    self:watchSpeed(self.capital)
    -- A full charge leaves a ship time to come to rest: the wait is cut short only once it has.
    if drive.to and drive.charge < NEARLY_S and self:elapsed() > 20
        and metres(bodyOf(self.capital):getSpeed()) < REST_MS then
        drive.charge = NEARLY_S
        self:check(self.fastest < SHOVED_MS, "nothing shoves it off meanwhile (%.0f m/s at most, at rest after %.0f s)",
            self.fastest, self:elapsed())
    end
    local wormhole = drive.wormhole
    if not wormhole then return end
    self:keepAstern(wormhole)
    local gone = Travel.PassageSystem:goneOf(self.capital)
    self.mostGone = math.max(self.mostGone or 0, gone)
    -- From outside as soon as its gas shows, so the view has settled before the first picture.
    self:look(gone > 0 and "half" or "whole", wormhole, wormhole.half)
    if wormhole.phase == "gather" and wormhole.at > 50 then self:shoot("7-captain-gather") end
    if wormhole:standsOpen() then
        self:shoot("7-captain")
        if gone > 0.45 and not self.shots["7-captain-half"] then
            self:shoot("7-captain-half")
            if self.shots["7-captain-half"] then self:logDrawn(wormhole) end
        end
    end
end

-- They come out of a wormhole where the player is.
function steps.home(self)
    self:check(self.galaxySystem == self.home, "the player is back (%s)", tostring(self.galaxySystem))
    self:go("arrive")
end

function steps.arrive(self)
    local _, exit = next(Travel.WormholeDriveSystem.exits)
    if exit then
        self.sawExit, self.exitAt = true, exit.wormhole.frame.mouth
        self:look("whole", exit.wormhole, self.half)
    end
    local capital, escort = shipsOf("Dreadnought")[1], shipsOf("Frigate")[1]
    if not capital then return end
    if not self.cameAt then
        self.cameAt = self:elapsed()
        local far = 0
        for _, ship in ipairs({ capital, escort }) do
            far = math.max(far, self.exitAt and metres(EntityPosition.Get(ship):distance(self.exitAt)) or math.huge)
        end
        self:check(escort ~= nil and far < COMES_M, "both come out at the wormhole (%.0f km from it at most)",
            far / 1000)
    end
    local since = self:elapsed() - self.cameAt
    for _, at in ipairs({ 1, 3, 5, 8, 11, 14 }) do
        if since > at then self:shoot("8-arrive-" .. at) end
    end
    -- Until the dreadnought's stern is out.
    local comes, gone = Travel.PassageSystem:isComing(capital), Travel.PassageSystem:goneOf(capital)
    if gone > 0.05 and gone < 0.55 then self:shoot("8-arrive-half") end
    for _, ship in ipairs({ capital, escort }) do
        if Travel.PassageSystem:isComing(ship) and ship:get(Constructs.TravelDrive):getState() ~= "idle" then
            self.drivesOut = (self.drivesOut or 0) + 1
        end
    end
    if comes and since < 40 or since < 15 then return end
    self:check(not comes, "the dreadnought is out (%.0f s)", since)
    self:check(self.drivesOut == nil, "no travel drive runs on the way out (%d frames)", self.drivesOut or 0)
    self:check(self.sawExit == true, "a wormhole opens for them")
    self:check(#FarAssets.travelling == 0, "nobody is left on the way (%d)", #FarAssets.travelling)
    self:finish()
end

function Test:switchSystem(systemId, through)
    self.through = through
    return Game.switchSystem(self, systemId, through)
end

function Test:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.saveJob then return end
    self.clock = self.clock or TimeStamp.Now()
    if self.clock:getElapsed() > TEST_S then
        self:check(false, "the test in time (at '%s')", tostring(self.step))
        return self:finish()
    end
    if self.loadJob ~= nil and not self.loadJob.done then return end
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    steps[self.step or "place"](self)
end

return Test

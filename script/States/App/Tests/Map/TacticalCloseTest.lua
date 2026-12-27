-- The close look of Command's tactical camera (doc/script/map.md, "The close look"): it opens on the player's ship with
-- the scene shown, marks only what is in view, keeps ships the player's sensors never found asleep and out of the
-- scene, keeps the ships round the player's ship flying while the camera is elsewhere, and gives way to the
-- hologram of the whole system as the view zooms out.
--
--   LTHEORY_CLOSE_SHOTS   a folder: a screenshot close, half way out and far out
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local Presence = require('Modules.Presence')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local Economy = require('Modules.Economy.Components')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local Game = require('States.App.LTheoryRedux')

---@class TacticalCloseTest: LimitTheoryRedux
local TacticalCloseTest = Subclass("TacticalCloseTest", Game)

local SHOTS = os.getenv('LTHEORY_CLOSE_SHOTS')
-- Frames before the map opens: the economy's ships take their first jobs and those far off go virtual.
local SETTLE_FRAMES = 400
-- Seconds in which the presence check has run and its ships have slept or woken.
local PRESENCE_SECONDS = 4

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "home"
TacticalCloseTest.autostartScenario = scenario
TacticalCloseTest.autostartSeed = 19

function TacticalCloseTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function TacticalCloseTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("TacticalCloseTest: saved %s", path)
end

function TacticalCloseTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("TacticalCloseTest: FAILED: " .. what, ...)
    end
    return ok
end

function TacticalCloseTest:finish()
    Log.Info("TacticalCloseTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function shot(self, name)
    if SHOTS then self.shot = string.format("%s/%s.png", SHOTS, name) end
end

local function bodyOf(ship)
    local rb = ship:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

---The economy's ships that are virtual now and that `accept` takes.
---@param accept fun(ship: Entity): boolean
---@return Entity[]
local function virtualShips(accept)
    local list = {}
    for commander in Registry:view(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        if ship and bodyOf(ship) and ship:get(Presence.Components.Dormant) and accept(ship) then list[#list + 1] = ship end
    end
    return list
end

-- The steps in turn: each runs every frame until it returns true. `n` counts its frames, `s` its seconds.
local steps = {}
local function add(run) steps[#steps + 1] = run end

add(function(self, n)
    if n == 1 then self:toggleAssets() end
    if n < 60 then return end
    local map = self:map()
    self:check(map.modeSet == "command" and map:closeAlpha() == 0, "Command opens on its hologram")
    self.wasAt = map.camera.distTarget
    map.camera.distTarget = map:systemDistance()
    self.wide = map.camera.distTarget
    return true
end)
add(function(self, _, s)
    if s < 1.5 then return end
    self:map():setCameraMode("tactical")
    return true
end)
add(function(self, _, s)
    if s < 3 then return end
    local map, cam = self:map(), self:map().camera
    local ship = map:playerEntry()
    self:check(map:closeAlpha() == 1 and map:worldAlpha() == 1, "the scene shows (%.2f)", map:closeAlpha())
    self:check(CameraManager:getActiveCameraName() == "Map", "through the map's camera")
    self:check(map.follow ~= nil and map.follow.entity.id == ship.entity.id, "it goes along with the player's ship")
    local x, y = cam:project(map:toMap(map.posOf(ship)))
    self:check(x and math.abs(x - cam.w * 0.5) < 2 and math.abs(y - cam.h * 0.5) < 2, "which is in the middle")
    self:check(cam.dist / map.sysScale <= ship.radius * 46, "close to it (%.3g radii)", cam.dist / map.sysScale / ship.radius)
    self:check(math.abs(map:planeHeight() - (map.posOf(ship).y - map.originPos.y)) < 1e-6 * math.max(1, math.abs(map:planeHeight())),
        "the active plane is at its height")
    self:check(map:strengthOf("backdrop") == 0 and map:strengthOf("grid") == 0, "the hologram's field gives way")
    local _, count = map:closeMarks()
    local shown = map:closeShown()
    self:check(shown.ringCount >= 2, "rings of distance show (%d)", shown.ringCount)
    self:check(shown.shipCount >= 1 and count >= shown.ringCount + 2 * shown.shipCount, "ships are marked (%d)", shown.shipCount)
    local outside, unfound = 0, 0
    for i = 1, shown.shipCount do
        local e = shown.ships[i]
        local sx, sy = cam:project(map:toMap(map.posOf(e)))
        if not sx or sx < -0.11 * cam.w or sx > 1.11 * cam.w or sy < -0.16 * cam.h or sy > 1.16 * cam.h then outside = outside + 1 end
        if map.unseen[e.entity.id] then unfound = unfound + 1 end
    end
    self:check(outside == 0, "only ships in view are marked (%d outside)", outside)
    self:check(unfound == 0, "and none the sensors never found (%d)", unfound)
    shot(self, "close")
    return true
end)
-- A ship beside the player's, and one nobody has found: the camera goes to that one.
add(function(self, n)
    local map = self:map()
    if n < 3 then return end
    local unseen = map.unseen or {}
    local hidden = virtualShips(function(ship) return unseen[ship.id] == true end)
    self:check(#hidden > 0, "there are ships the sensors never found")
    self.hidden = hidden[1]
    local near = hidden[2]
    if not self.hidden or not near then return self:finish() end
    Presence.DormantShips:wake(near)
    local p = bodyOf(self.playerShip):getPos()
    bodyOf(near):setPos(Position(p.x + ScaleConfig:toGameUnits(5e3, "starSystem"), p.y, p.z))
    self.near = near
    map:letGo()
    return true
end)
add(function(self, _, s)
    local map = self:map()
    if not Registry:hasEntity(self.hidden) or not Registry:hasEntity(self.near) then
        self:check(false, "both ships live on")
        return self:finish()
    end
    -- The camera stays 5 km from the ship nobody found, far from the player's.
    local x, y, z = map:toMap(bodyOf(self.hidden):getPos())
    map.camera:set(x, y, z, ScaleConfig:toGameUnits(5e3, "starSystem") * map.sysScale)
    if s < PRESENCE_SECONDS then return end
    local eye = CameraManager:getEye()
    local function km(ship)
        return bodyOf(ship):getPos():distance(eye) / ScaleConfig:toGameUnits(1e3, "starSystem")
    end
    self:check(map:closeAlpha() == 1 and km(self.hidden) < 30, "the camera is at the ship nobody found (%.0f km)", km(self.hidden))
    self:check(map.unseen[self.hidden.id] == true, "which stays unfound")
    self:check(self.hidden:get(Presence.Components.Dormant) ~= nil, "it isn't brought into the scene")
    self:check(km(self.near) > 45, "the camera is far from the player's ship (%.0f km)", km(self.near))
    self:check(self.near:get(Presence.Components.Dormant) == nil, "the ship beside the player's flies on in the scene")
    map:followEntry(map:playerEntry())
    map.camera:set(map.camera.focus[1], map.camera.focus[2], map.camera.focus[3],
        ScaleConfig:toGameUnits(5e3, "starSystem") * map.sysScale)
    return true
end)
-- Out again by the wheel's way: half, then all the way.
add(function(self, n, s)
    local map = self:map()
    if n == 1 then map.camera.distTarget = ScaleConfig:toGameUnits(220e3, "starSystem") * map.sysScale end
    if s < 2 then return end
    self:check(map:closeAlpha() > 0.05 and map:closeAlpha() < 0.95, "half way out both show (%.2f)", map:closeAlpha())
    shot(self, "between")
    return true
end)
add(function(self, n, s)
    local map = self:map()
    if n == 1 then map.camera.distTarget = self.wide end
    if s < 3 then return end
    self:check(map:closeAlpha() == 0 and map:worldAlpha() == 0, "the whole system is the hologram")
    self:check(map:strengthOf("grid") == 1 and select(2, map:closeMarks()) == 0, "as it was, with no close marks")
    self:check(map:planeHeight() == 0, "the active plane is the ecliptic again")
    self:check(CameraManager:getActiveCameraName() ~= "Map", "the scene's camera is the ship's again")
    shot(self, "far")
    return true
end)
-- Picked again it closes in again, and another camera goes back out.
add(function(self, n, s)
    local map = self:map()
    if n == 1 then
        map:setCameraMode("3d")
        map:setCameraMode("tactical")
    end
    if s < 3 then return end
    self:check(map:closeAlpha() == 1, "picked again it opens close")
    map:setCameraMode("2d")
    return true
end)
add(function(self, _, s)
    local map = self:map()
    if s < 2 then return end
    self:check(math.abs(map.camera.dist / self.wide - 1) < 0.05, "2D goes back to the view before (%.3g)", map.camera.dist / self.wide)
    self:setMapMode(0)
    return true
end)

function TacticalCloseTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.done then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    local now = Engine:getTime()
    self.index = self.index or 1
    if not self.stepAt then self.stepAt, self.stepN = now, 0 end
    self.stepN = self.stepN + 1
    if steps[self.index](self, self.stepN, now - self.stepAt) then
        self.index, self.stepAt = self.index + 1, nil
        if not steps[self.index] then
            self.done = true
            self:finish()
        end
    end
end

return TacticalCloseTest

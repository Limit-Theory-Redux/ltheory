-- The close look of Command's tactical camera (doc/script/map.md, "The close look"): it opens on the player's ship with
-- the scene shown, marks only what is in view, keeps ships the player's sensors never found asleep and out of the
-- scene, keeps the ships round the player's ship flying while the camera is elsewhere, and gives way to the
-- hologram of the whole system as the view zooms out. On one of the player's ships far off it opens with that ship
-- in the scene. However the map is left, the scene is the ship's again (in first person without its own hull); it
-- opens on a docked ship, on a crowd of ships, and outlasts a jump.
--
--   LTHEORY_CLOSE_SHOTS   a folder: a screenshot close, half way out and far out
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local Presence = require('Modules.Presence')
local Economy = require('Modules.Economy.Components')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local Rendering = require('Modules.Rendering.Components')
local RenderCoreSystem = require('Modules.Rendering.Systems.RenderCoreSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local GameMenu = require('Modules.Map.GameMenu')
local Game = require('States.App.LTheoryRedux')

---@class TacticalCloseTest: LimitTheoryRedux
local TacticalCloseTest = Subclass("TacticalCloseTest", Game)

local SHOTS = os.getenv('LTHEORY_CLOSE_SHOTS')
-- Frames before the map opens: the economy's ships take their first jobs and those far off go virtual.
local SETTLE_FRAMES = 400
-- Seconds in which the presence check has run and its ships have slept or woken.
local PRESENCE_SECONDS = 4
-- The ships of the crowd.
local CROWD = 100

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
    self.done = true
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
    self:check(cam.dist / map.sysScale <= ship.radius * 61, "close to it (%.3g radii)", cam.dist / map.sysScale / ship.radius)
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
    -- The way to the eye against the way to the star, both along the plane.
    local p, back = map.posOf(ship), math.sqrt(cam.bx * cam.bx + cam.bz * cam.bz)
    local lx, lz = map.originPos.x - p.x, map.originPos.z - p.z
    local facing = (cam.bx * lx + cam.bz * lz) / (back * math.sqrt(lx * lx + lz * lz))
    self:check(facing > 0.9, "it looks at the side the star lights (%.2f)", facing)
    shot(self, "close")
    return true
end)
-- The same ship from its unlit side, and back.
add(function(self, n, s)
    local cam = self:map().camera
    if n == 1 then cam:turn(math.pi, 0) end
    if s < 1.5 then return end
    shot(self, "unlit-side")
    return true
end)
add(function(self, n, s)
    if n < 3 then return end
    if n == 3 then self:map().camera:turn(-math.pi, 0) end
    return s > 1
end)
-- Three ships far off the system's plane, out of the sensors' reach: they go virtual, and nobody has found them. The
-- first is below it and the others above: one of those is the player's later, and mustn't see the first.
-- One trades (`far`): it flies off to its work at once, and later it is the player's.
add(function(self, n, s)
    local map = self:map()
    if n == 1 then
        local p = bodyOf(self.playerShip):getPos()
        for i, name in ipairs({ "hidden", "near", "far" }) do
            local ship = SpawnerSystem:spawnAgent({ kind = "Hauler", economy = name == "far",
                position = Position(p.x + ScaleConfig:toGameUnits(200e3 * i, "starSystem"),
                    p.y + (name == "hidden" and -0.3 or 0.3) * map.systemReach, p.z) })
            Presence.DormantShips:allow(ship)
            self[name] = ship
        end
    end
    local function away(ship)
        return ship:get(Presence.Components.Dormant) ~= nil and map.unseen[ship.id] == true
    end
    if away(self.hidden) and away(self.near) then
        self:check(true, "ships the sensors never found")
        return true
    end
    if s > 10 then
        self:check(false, "ships far off are asleep and unfound (%s, %s)",
            tostring(self.hidden:get(Presence.Components.Dormant) ~= nil), tostring(map.unseen[self.hidden.id]))
        self:finish()
    end
end)
-- One comes beside the player's ship; the camera goes to the other.
add(function(self)
    local map, near = self:map(), self.near
    Presence.DormantShips:wake(near)
    local p = bodyOf(self.playerShip):getPos()
    bodyOf(near):setPos(Position(p.x + ScaleConfig:toGameUnits(5e3, "starSystem"), p.y, p.z))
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
    return true
end)
-- The trading ship, now the player's: far off, asleep, on its way.
add(function(self, n, s)
    local map = self:map()
    if n == 1 then
        self.far:get(Economy.Ownership):setOwner(PlayerManager:getPlayer().id)
        map:setCameraMode("3d")
    end
    if s < 2.5 then return end
    self:check(self.far:get(Presence.Components.Dormant) ~= nil, "a ship of the player's far off is asleep")
    PlayerFleet:select({ self.far })
    map:setCameraMode("tactical")
    return true
end)
add(function(self, _, s)
    local map = self:map()
    if s < 2.5 then return end
    local lead = map:closeLead()
    self:check(lead ~= nil and lead.entity.id == self.far.id, "it opens on the ship picked")
    self:check(self.far:get(Presence.Components.Dormant) == nil and self.far:get(Rendering.Render):isVisible(),
        "which is in the scene as the view gets there")
    shot(self, "far-ship")
    self:check(map.unseen[self.hidden.id] == true, "the ship nobody found, far from it, stays unfound")
    Presence.DormantShips:wake(self.hidden)
    local p = bodyOf(self.far):getPos()
    bodyOf(self.hidden):setPos(Position(p.x + ScaleConfig:toGameUnits(8e3, "starSystem"), p.y, p.z))
    map:scanBodies()
    self:check(map:entryOf(self.hidden) ~= nil and not map.unseen[self.hidden.id], "beside a ship of the player's it is found")
    return true
end)

---The view open close up on the player's ship.
---@param s number Seconds since it was asked for
---@return boolean opened
local function opened(self, n, s)
    local map = self:map()
    if n == 1 then
        PlayerFleet:select({})
        map.selected = nil
        if self.mapMode ~= 2 then self:setMapMode(2) end
        GameMenu.show("command")
        map:setCameraMode("3d")
        map:setCameraMode("tactical")
    end
    return s >= 2.5
end

---Checks that nothing of the look is left once it is gone.
local function checkGone(self, how)
    local hull = self.playerShip:get(Rendering.Render):isVisible()
    self:check(RenderCoreSystem.unseen == nil, "%s: nothing is left out of the scene", how)
    self:check(CameraManager:getActiveCameraName() == "PlayerFirstPerson" and not hull,
        "%s: first person again, without its hull (%s, %s)", how, tostring(CameraManager:getActiveCameraName()), tostring(hull))
end

-- Every way out, in first person: the menu's key, another tab, another camera, the map closed.
for _, way in ipairs({
    { "the key", function(self) self:toggleMenu("command") end },
    { "another tab", function(self) self:toggleMenu("missions") end },
    { "the Map tab", function(self) self:toggleMenu("map") end },
    { "another camera", function(self) self:map():setCameraMode("2d") end },
    { "the map closed", function(self) self:setMapMode(0) end },
}) do
    add(function(self, n, s)
        if n == 1 then
            if self.mapMode ~= 0 then self:setMapMode(0) end
            self.player:setMode(Enums.CameraMode.FirstPerson)
        end
        if not opened(self, n, s) then return end
        self:check(self:map():closeAlpha() == 1 and RenderCoreSystem.unseen ~= nil
            and self.playerShip:get(Rendering.Render):isVisible(), "%s: first the look shows, with the own hull", way[1])
        way[2](self)
        return true
    end)
    add(function(self, _, s)
        if s < 1.5 then return end
        checkGone(self, way[1])
        return true
    end)
end
-- Docked.
add(function(self, n, s)
    if n == 1 then
        self:setMapMode(0)
        self.player:setMode(Enums.CameraMode.Chase)
        local port = bodyOf(SpawnerSystem:getStations()[1].entity)
        local p, r = port:getPos(), port:getBoundingRadius()
        local body = bodyOf(self.playerShip)
        body:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    if PlayerDockingSystem.inReach and not PlayerDockingSystem.docking and not PlayerDockingSystem:isDocked() then
        PlayerDockingSystem:dock()
    end
    if PlayerDockingSystem:isDocked() then return true end
    if s > 60 then
        self:check(false, "the ship docks")
        self:finish()
    end
end)
add(function(self, n, s)
    if not opened(self, n, s) then return end
    self:check(self:map():closeAlpha() == 1, "it opens on a docked ship")
    shot(self, "docked")
    return true
end)
add(function(self, n, s)
    if n == 1 then
        self:setMapMode(0)
        PlayerDockingSystem:undock()
    end
    return s >= 3 and not PlayerDockingSystem:isDocked() or s > 30
end)
-- A crowd round the player's ship.
add(function(self, n)
    if n == 1 then
        local _, leader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Corporation, seed = 43, credits = 0 })
        self.leader = leader
    end
    local p = bodyOf(self.playerShip):getPos()
    local function off(m) return ScaleConfig:toGameUnits(m, "starSystem") end
    SpawnerSystem:spawnAgent({ kind = n % 3 == 0 and "Hauler" or "Fighter", owner = self.leader, economy = false, lead = false,
        position = Position(p.x + off((n % 10 - 4.6) * 900), p.y + off((n % 5 - 2) * 500 + 150),
            p.z + off((math.floor(n / 10) - 4.6) * 900)) })
    return n >= CROWD
end)
add(function(self, n, s)
    local map = self:map()
    if not opened(self, n, s) then return end
    map.camera.distTarget = ScaleConfig:toGameUnits(12e3, "starSystem") * map.sysScale
    return true
end)
add(function(self, _, s)
    if s < 2 then return end
    local map = self:map()
    local _, count = map:closeMarks()
    local shown = map:closeShown()
    self:check(shown.shipCount >= CROWD * 0.6 and count < 1000, "a crowd is marked (%d ships, %d marks)", shown.shipCount, count)
    shot(self, "crowd")
    return true
end)
-- A jump while the look is open.
add(function(self, n)
    if n < 5 then return end
    self.jumpTo = PlayerFleet:jumpTargets()[1].id
    local ok, why = self:switchSystem(self.jumpTo)
    self:check(ok, "the jump starts (%s)", tostring(why))
    return true
end)
add(function(self, _, s)
    if self.galaxySystem ~= self.jumpTo or s < 4 then return end
    if self.mapMode ~= 0 then self:setMapMode(0) end
    return true
end)
add(function(self, _, s)
    if s < 1 then return end
    self:check(RenderCoreSystem.unseen == nil and CameraManager:getActiveCameraName() ~= "Map",
        "after a jump the scene is the ship's again (%s)", tostring(CameraManager:getActiveCameraName()))
    shot(self, "after-jump")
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
            self:finish()
        end
    end
end

return TacticalCloseTest

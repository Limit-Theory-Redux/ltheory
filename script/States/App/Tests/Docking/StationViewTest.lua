-- The station view (`StationViewSystem`, `StationMenu`): starts the default scenario with its economy and
-- docks the player's ship in turn
--   1. at the shipyard (the largest station): the view opens as the ship touches down, with no jump in
--      where the camera is or looks on its way out, and through no hull or planet; the orbit shows the
--      station right of the middle, stands clear of it, drifts on by itself, turns and zooms when asked,
--      and stays outside at the nearest; the menu lists the way into the screens, the Shipyard among them,
--      and out; the screens open from it and close back to it; the ships in the station's ports are
--      listed, the player's first, as they come and go, and what is told of the station is there in its
--      data; with the setting off the screens show at once and the camera is the flight's; ships move
--      meanwhile; from all round the station the way back to the ship goes through no hull; undocking
--      brings the camera back behind the ship with no jump, and the ship is the player's again;
--   2. at the smallest station, in first person: the ship is drawn in the view and hidden again after; the
--      game is saved and loaded while docked: the ship is loaded in flight, with the flight's camera;
--   3. at an asteroid base built for it: the camera comes out of the cave the way the ship went in, and
--      goes back once the ship is at the mouth;
--   4. at the smallest station again, which dies while the ship is docked: the view goes back to the ship.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Docking/StationViewTest
-- Environment:
--   LTHEORY_STATION_VIEW_SHOTS   a folder: pictures of the glides, the orbits with the menu, and the screens
--   LTHEORY_STATION_VIEW_PARTS   the parts to run, such as "13" (all by default)
-- Design: doc/script/cameras.md

local Registry            = require('Core.ECS.Registry')
local Scenarios           = require('Config.Scenarios')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local StationOrbit        = require('Modules.Cameras.Managers.StationOrbit')
local CinematicShot       = require('Modules.Cameras.Managers.CinematicShot')
local StationViewSystem   = require('Modules.Cameras.Systems.StationViewSystem')
local Celestial           = require('Modules.CelestialObjects.Components')
local CoreComponents      = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Docking             = require('Modules.Docking.Components')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local Factions            = require('Modules.Factions.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Rendering           = require('Modules.Rendering.Components')
local Salvage             = require('Modules.Salvage.Components')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local StationInfo         = require('Modules.Player.Managers.StationInfo')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local SimClock            = require('Shared.Helpers.SimClock')
local CursorManager       = require('Input.CursorManager')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local StationMenu         = require('UI.HmGui.Views.Gameplay.Docked.StationMenu')
local GameSave            = require('States.GameSave')
local Game                = require('States.App.LTheoryRedux')

---@class StationViewTest: LimitTheoryRedux
local StationViewTest = Subclass("StationViewTest", Game)

local SHOTS = os.getenv('LTHEORY_STATION_VIEW_SHOTS')
local PARTS = os.getenv('LTHEORY_STATION_VIEW_PARTS') or "1234"
local SLOT = "test-station-view"
-- Wall-clock seconds a step may take (the way into a base's cave and out of it is long).
local STEP_S = 280
-- A glide's camera changes its speed by less than this share of the station's radius a second from one
-- frame to the next, and turns slower than this, degrees a second. A cut is far past either.
local JOLT, TURN = 0.5, 170
-- The room (metres) the camera keeps to every hull. The frames (seconds) right after the view takes the
-- camera or gives it back.
local ROOM_M, TAKE_S = 2, 0.5
-- How far from the player's start (metres) the base's rock is looked for.
local AWAY_M = 60e3
local BASE_SEED = 217378

local V = CinematicShot.vec

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
StationViewTest.autostartScenario = scenario
StationViewTest.autostartSeed = 1

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

local function bodyOf(entity)
    local rb = entity and Registry:hasEntity(entity) and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

local function plain(p) return { x = p.x, y = p.y, z = p.z } end

function StationViewTest:check(ok, what, ...)
    what = select('#', ...) > 0 and string.format(what, ...) or what
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("StationViewTest: ok - %s", what)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("StationViewTest: FAILED: %s", what)
    end
    return ok
end

function StationViewTest:finish()
    Log.Info("StationViewTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    GameState.ui.stationView = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function StationViewTest:onInit()
    Game.onInit(self)
    -- Pictures are saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then
        Directory.Create(SHOTS)
        self.captureMode = true
    end
end

function StationViewTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("StationViewTest: saved %s", path)
end

---@param name string
function StationViewTest:shoot(name)
    if SHOTS and not self.taken[name] then
        self.taken[name] = true
        self.shot = string.format("%s/%s.png", SHOTS, name)
    end
end

---@param step string
function StationViewTest:go(step)
    if self.stepAt and self.stepFrames > 0 then
        Log.Info("StationViewTest: step %s took %d frames, %.1f s", self.step, self.stepFrames,
            Engine:getTime() - self.stepAt)
    end
    Log.Info("StationViewTest: part %s, step %s", tostring(self.part), step)
    self.step, self.stepAt, self.stepFrames = step, Engine:getTime(), 0
end

-- The camera watched ---------------------------------------------------------------------------------------

---Starts to watch the camera's way, as it goes.
function StationViewTest:watch()
    self.path = { jolt = 0, turn = 0, near = math.huge, frames = 0, ground = math.huge, hits = {}, times = {},
        take = 0 }
end

---Whether the camera went through anything since the frame before: a hull (the player's ship aside, which
---the view leaves from and comes back to), or a planet or moon.
function StationViewTest:watchHulls(path)
    local at, from = CameraManager:getEye(), path.at
    path.at = Position(at.x, at.y, at.z)
    if from then
        local hit = self.world:sphereSweep(from, path.at, metres(ROOM_M), bodyOf(self.playerShip))
        if hit.body ~= nil then
            local station, ship = bodyOf(self.station), bodyOf(self.playerShip)
            local function off(body)
                return V.len(V.sub(plain(at), plain(body:getPos()))) / body:getBoundingRadius()
            end
            path.hits[#path.hits + 1] = string.format("%s, the station being %s, %.2f of its radii off it, %.1f of the "
                .. "ship's off the ship, at %s", tostring(tonumber(hit.id)), tostring(self.station.id), off(station),
                off(ship), self:moment(self.realDt or 0))
        end
    end
    for _, kind in ipairs({ Celestial.Planet, Celestial.Moon }) do
        for entity in Registry:view(kind) do
            local transform = entity:get(PhysicsComponents.Transform)
            local p = transform:getPos()
            path.ground = math.min(path.ground, V.len(V.sub(plain(at), plain(p))) / transform:getScale())
        end
    end
end

---How long the frames take: the longest as the view takes the camera or gives it back, for `checkPath`.
function StationViewTest:watchFrames(path)
    local active, now = StationViewSystem:isActive(), Engine:getTime()
    if active ~= path.active and path.active ~= nil then path.takenAt = now end
    path.active = active
    local dt = self.realDt or 0
    if path.takenAt and now - path.takenAt < TAKE_S then path.take = math.max(path.take, dt) end
    path.times[#path.times + 1] = dt
end

---Where in a glide the camera is, for the log.
---@param dt number
---@return string
function StationViewTest:moment(dt)
    local view = StationViewSystem
    return string.format("frame %d, %.3f s, %s of the way in, %s back, phase %s", self.path.frames, dt,
        view.orbit and string.format("%.2f of %.2f s", view.inS, view.inLength) or "none", tostring(view.back),
        tostring(DockingSystem:phaseOf(self.playerShip)))
end

---The scene as drawn: how the camera moved since the frame before, relative to the station.
function StationViewTest:onRender(data)
    Game.onRender(self, data)
    local path, station = self.path, bodyOf(self.station)
    if not path or not station or not self.playerShip or self.loadJob then return end
    -- The flight's own camera, before the view opens, isn't the view's: its last frame is what counts.
    if not StationViewSystem:isActive() and not path.viewed then
        path.eye, path.speed, path.look = nil, nil, nil
    end
    self:watchFrames(path)
    path.viewed = path.viewed or StationViewSystem:isActive()
    if StationViewSystem:isActive() then self:watchHulls(path) end
    local dt = math.min(self.realDt or 0, 0.1)
    if dt < 1e-3 then return end
    local radius = station:getBoundingRadius()
    local eye = V.scale(V.sub(plain(CameraManager:getEye()), plain(station:getPos())), 1 / radius)
    local look = plain(CameraManager:getForward())
    if path.eye then
        local speed = V.scale(V.sub(eye, path.eye), 1 / dt)
        if path.speed then
            local jolt = V.len(V.sub(speed, path.speed))
            if jolt > path.jolt then path.jolt, path.joltAt = jolt, self:moment(dt) end
        end
        path.speed = speed
        local turn = math.deg(math.acos(math.max(-1, math.min(1, V.dot(look, path.look))))) / dt
        if turn > path.turn then path.turn, path.turnAt = turn, self:moment(dt) end
    end
    path.eye, path.look = eye, look
    path.near = math.min(path.near, V.len(eye))
    path.frames = path.frames + 1
end

---Checks the way watched since `watch`: smooth, all along.
---@param what string
function StationViewTest:checkPath(what)
    local path = self.path
    self.path = nil
    self:check(path.frames > 20 and path.jolt < JOLT,
        "%s: no jump in where the camera is (%d frames, most %.3f radii/s at %s)", what, path.frames,
        path.jolt, tostring(path.joltAt))
    self:check(path.turn < TURN, "%s: it turns smoothly (at most %.0f degrees a second, at %s)", what, path.turn,
        tostring(path.turnAt))
    self:check(#path.hits == 0, "%s: it goes through no hull (%d times: %s)", what, #path.hits,
        table.concat(path.hits, "; ", 1, math.min(4, #path.hits)))
    self:check(path.ground > 1, "%s: and no planet (nearest %.2f radii)", what, path.ground)
    table.sort(path.times)
    Log.Info("StationViewTest: %s: frames of %.0f ms (median), %.0f ms (longest); %.0f ms the longest as the camera "
        .. "changes hands", what, 1000 * (path.times[math.ceil(#path.times / 2)] or 0),
        1000 * (path.times[#path.times] or 0), 1000 * path.take)
end

-- Pieces ---------------------------------------------------------------------------------------------------

---Puts the ship off a station's hull, to the side of its first port, at rest.
function StationViewTest:place(station)
    self.station = station
    local body = bodyOf(station)
    local p, r, rot = body:getPos(), body:getBoundingRadius(), body:getRot()
    local a = station:get(Docking.DockingPorts):getPorts()[1].approachRadii
    local out = rot:mulV(Vec3f(a.right, a.up, -a.forward))
    local k = (r * 1.3 + metres(3000)) / out:length()
    local ship = bodyOf(self.playerShip)
    ship:setPos(Position(p.x + out.x * k, p.y + out.y * k, p.z + out.z * k))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    self:go("reach")
end

---Docks: true once the ship is held in its port. The view's way there is watched from its start.
function StationViewTest:docks()
    if self.step == "reach" then
        if PlayerDockingSystem.inReach == self.station and PlayerDockingSystem:dock() then self:go("docking") end
        return false
    end
    if DockingSystem:phaseOf(self.playerShip) == Enums.DockingPhase.Entering and not self.path then self:watch() end
    if StationViewSystem:isActive() and not self.openedAt then
        self.openedAt = Engine:getTime()
        self:check(not PlayerDockingSystem:isDocked(), "the view opens as the ship touches down")
    end
    return PlayerDockingSystem:isDocked()
end

---The orbit reached: what it shows, and that it stands clear.
function StationViewTest:checkOrbit()
    local body = bodyOf(self.station)
    local radius = body:getBoundingRadius()
    local eye = CameraManager:getEye()
    local to = V.sub(plain(body:getPos()), plain(eye))
    local x, y, along = CameraManager:projectDirection(to, CameraManager.aspect, true)
    self:check(along > 0 and x > 0.02 and x < 0.25 and math.abs(y) < 0.2,
        "the station is between the menu and the ships (%.2f, %.2f)", x, y)
    self:check(V.len(to) > 1.2 * radius, "the camera is outside it (%.2f radii)", V.len(to) / radius)
    local orbit = StationViewSystem.orbit
    local out = V.scale(to, -1 / V.len(to))
    self:check(orbit:clear(out, V.len(to)) >= V.len(to) * 0.999, "nothing stands between them")
    if orbit.light then
        Log.Info("StationViewTest: the light is %.0f degrees off the camera's side, %d bodies round the station",
            math.deg(math.acos(math.max(-1, math.min(1, V.dot(out, orbit.light))))), #orbit.bodies)
    end
    self:check(CameraManager:getActiveCameraName() == "StationCamera" and StationViewSystem:getShare() == 1,
        "the view is the station's, without the pilot's guides")
    self:check(self:isStationShown(), "cards wait")
    self:check(CursorManager:isVisible() and self.player.inputBlocked == true,
        "the cursor is free and the ship's keys rest")
    self:check(not DockedScreen.isOpen(), "the docked screens are closed")
    self:check(self.playerShip:get(Rendering.Render):isVisible(), "the ship is drawn")
end

---The way back to the ship, from places all round the station: through no hull from any of them.
function StationViewTest:checkWaysBack()
    local view, ship = StationViewSystem, bodyOf(self.playerShip)
    if view.cave then return end
    local to = view:flightPose(self.player, 0)
    local distance = V.len(view:stationPose(CameraManager.aspect).eye)
    local places, blocked, out, most = 0, {}, 0, 0
    for _, height in ipairs({ -0.3, 0.1, 0.5 }) do
        for i = 0, 11 do
            local from = { eye = V.scale(StationOrbit.direction(i * math.pi / 6, height), distance) }
            view.swing, view.aside = nil, nil
            local swell, hits = view:swellFor(from, to, ship)
            places = places + 1
            if hits > 0 then blocked[#blocked + 1] = string.format("%d at %d/%.1f", hits, i * 30, height) end
            if swell > 0 then out, most = out + 1, math.max(most, swell) end
        end
    end
    view.swing, view.aside, view.swell = nil, nil, nil
    self:check(#blocked == 0, "from %d places round it the way back goes through no hull (from %d it swings out, "
        .. "%.2f radii at most%s)", places, out, most, #blocked > 0 and "; hits: " .. table.concat(blocked, ", ") or "")
end

---The menu's titles, and the entry of one.
local function menu(title)
    local titles, found = {}, nil
    for _, entry in ipairs(StationMenu.entries()) do
        titles[#titles + 1] = entry.title
        if entry.title == title then found = entry end
    end
    return titles, found
end

---Ships that dock at the station and stay, some the player's.
function StationViewTest:sendShips()
    self.sent = {}
    for i, kind in ipairs({ "Hauler", "Fighter", "Miner", "Hauler" }) do
        local ship = SpawnerSystem:spawnAgent({ kind = kind, economy = false, owner = i <= 2 and
            PlayerManager:getPlayer() or nil, position = SpawnerSystem:besideStation(self.station, i) })
        self.sent[i] = ship
    end
end

---Asks a port for the ships sent, until each has one; how many are docked.
---@return integer
function StationViewTest:docked()
    local docked = 0
    for _, ship in ipairs(self.sent) do
        if not DockingSystem:phaseOf(ship) then DockingSystem:requestDock(ship, self.station) end
        if DockingSystem:isDocked(ship) then docked = docked + 1 end
    end
    return docked
end

---The list of the ships in the station's ports, and what is told of the station.
function StationViewTest:checkInfo()
    local ships, ports = StationInfo.ships(self.station)
    self:check(ships[1] and ships[1].flown and ships[1].ship == self.playerShip,
        "the player's ship is the list's first")
    local ordered, listed = true, {}
    for i, entry in ipairs(ships) do
        listed[entry.ship.id] = entry
        local before = ships[i - 1]
        if before and (entry.own and not before.own or entry.own == before.own and not before.flown
            and entry.name < before.name) then ordered = false end
    end
    self:check(ordered, "the player's come first, then by name (%d ships)", #ships)
    for i, ship in ipairs(self.sent) do
        local entry = listed[ship.id]
        self:check(entry ~= nil and entry.own == (i <= 2) and entry.kind ~= nil,
            "ship %d is in the list (%s, %s, %s)", i, tostring(entry and entry.name),
            tostring(entry and entry.kind), tostring(entry and entry.owner))
    end
    self:check(#ships <= ports, "no more ships than ports (%d of %d)", #ships, ports)
    DockingSystem:undock(self.sent[4])
    DockingSystem:release(self.sent[4], self.sent[4]:get(Docking.Docking))
    local left = StationInfo.ships(self.station)
    local gone = true
    for _, entry in ipairs(left) do if entry.ship == self.sent[4] then gone = false end end
    self:check(gone, "a ship that left its port is off the list")
    self:tellFacts()
end

---What is told of the station, for the log; every fact has words.
function StationViewTest:tellFacts()
    local name = require('Shared.Helpers.EntityName').of(self.station, "")
    local word = StationInfo.stance(self.station)
    Log.Info("StationViewTest: %s: %s; %s", name, tostring(StationInfo.describe(self.station, name)), tostring(word))
    local facts, whole = StationInfo.facts(self.station), true
    for _, fact in ipairs(facts) do
        Log.Info("StationViewTest:   %s: %s", fact.label, fact.text)
        whole = whole and #fact.text > 0
    end
    self:check(whole and #facts > 0, "something is told of it (%d facts)", #facts)
end

---The flight as it was: its camera, its keys and its ship.
function StationViewTest:checkFlight(what)
    self:check(not StationViewSystem:isActive() and StationViewSystem:getShare() == 0,
        "%s: the station view is over", what)
    self:check(not StationMenu.isShown() and not StationMenu.isGoing(), "%s: its menu is gone", what)
    local name = CameraManager:getActiveCameraName()
    self:check(name == "PlayerChase" or name == "PlayerFirstPerson", "%s: the flight's camera is back (%s)", what,
        tostring(name))
    self:check(self.player:getActiveController():isEnabled(), "%s: it follows the ship", what)
    self:check(CameraManager.fovOverride == nil and not CameraManager.steady, "%s: with the flight's view", what)
    self:check(self.player.inputBlocked == false, "%s: the ship's keys work", what)
    local first = self.player:getMode() == Enums.CameraMode.FirstPerson
    self:check(self.playerShip:get(Rendering.Render):isVisible() ~= first, "%s: the ship is %s", what,
        first and "hidden in first person" or "drawn")
end

---Waits for the ship to be out and the view back with it.
---@return boolean
function StationViewTest:leaves(name)
    local back = StationViewSystem.back
    if back and back > 0.35 then self:shoot(name .. "-5-leaving") end
    if back and back > 0.65 then self:shoot(name .. "-6-back") end
    if StationViewSystem:isActive() or DockingSystem:phaseOf(self.playerShip) then
        self.outAt = nil
        return false
    end
    -- A few frames of the flight's own camera, for the last of the way.
    self.outAt = self.outAt or self.stepFrames
    return self.stepFrames > self.outAt + 10
end

local function smallest(least)
    local best
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        local body = bodyOf(entry.entity)
        local base = entry.entity:get(ConstructComponents.AsteroidBase)
        if body and not base and entry.kind ~= "Den" and #entry.entity:get(Docking.DockingPorts):getPorts() > 0 then
            local r = body:getBoundingRadius()
            if not best or (least and r < best.r) or (not least and r > best.r) then
                best = { entity = entry.entity, r = r }
            end
        end
    end
    return best and best.entity
end

---A mining outpost built into a rock of the system's belts.
function StationViewTest:buildBase()
    local start, best, bestD = bodyOf(self.playerShip):getPos(), nil, math.huge
    for field in Registry:view(Celestial.AsteroidBeltData) do
        local Fields = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
        local ox, oy, oz = Fields.originOf(field)
        for _, a in ipairs(field:get(Celestial.AsteroidBeltData):getAsteroidData()) do
            local d = math.sqrt((ox + a.px - start.x) ^ 2 + (oy + a.py - start.y) ^ 2 + (oz + a.pz - start.z) ^ 2)
            if not a.cleared and d > metres(AWAY_M) and d < bestD then
                best, bestD = Position(ox + a.px, oy + a.py, oz + a.pz), d
            end
        end
    end
    local owner
    for _, f in ipairs(SpawnerSystem:getFactions()) do
        if f.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders then owner = owner or f.leader end
    end
    return best and SpawnerSystem:spawnStation({ kind = "Outpost", name = "Hollow Rock", position = best, owner = owner,
        seed = BASE_SEED, base = { type = "miningOutpost" } })
end

-- The parts ------------------------------------------------------------------------------------------------

local parts = {}

---What every docking does until the view has settled: true then.
function StationViewTest:settles(name)
    if self.step == "reach" or self.step == "docking" then
        if self:docks() then
            if not self:check(StationViewSystem:isActive(), "docked, the view is up") then return self:finish() end
            self:go("glide")
        end
        if self.openedAt and Engine:getTime() - self.openedAt > 2.2 then self:shoot(name .. "-1-glide") end
        return false
    end
    if self.step == "glide" then
        if Engine:getTime() - self.openedAt > 4 then self:shoot(name .. "-2-glide") end
        if StationViewSystem:isSettled() then
            self:checkPath(name .. ", in")
            self:go("settled")
        end
        return false
    end
    if self.step ~= "settled" then return true end
    -- (The menu has come up by then; its picture is taken before the step goes on.)
    if Engine:getTime() - self.stepAt > 2 and self.part ~= "1" and not self.again then
        self:shoot(name .. "-3-orbit")
    end
    return Engine:getTime() - self.stepAt > 3
end

parts["1"] = function(self)
    if not self.station then
        self:place(smallest(false))
        return self:sendShips()
    end
    local docked = self:docked()
    if not self:settles("shipyard") then return end
    local orbit = StationViewSystem.orbit
    if self.step == "settled" then
        -- The ships sent come in by now; the picture waits for them a while.
        if docked < #self.sent and Engine:getTime() - self.stepAt < 60 then return end
        self:check(docked == #self.sent, "the ships sent docked (%d)", docked)
        self:shoot("shipyard-3-orbit")
        self:checkOrbit()
        self:checkWaysBack()
        self:checkInfo()
        local titles, yard = menu("Shipyard")
        self:check(titles[1] == "Open station" and titles[#titles] == "Undock",
            "the menu opens the station and undocks (%s)", table.concat(titles, ", "))
        self:check(yard ~= nil, "a shipyard's menu leads to its ships")
        -- The pad's A is the menu's while it shows, and the undock button when it doesn't.
        self:check(StationMenu.isShown(), "the menu shows, and has the pad's A")
        self.azimuth = orbit.shownAzimuth
        self.moving = {}
        for ship in Registry:view(ConstructComponents.ShipData) do
            local body = bodyOf(ship)
            if body and ship.id ~= self.playerShip.id then self.moving[ship] = plain(body:getPos()) end
        end
        self:go("drifts")
    elseif self.step == "drifts" and Engine:getTime() - self.stepAt > 5 then
        local turned = math.abs(orbit.shownAzimuth - self.azimuth)
        self:check(turned > math.rad(3) and turned < math.rad(12), "it drifts round by itself (%.1f degrees in 5 s)",
            math.deg(turned))
        local moved = 0
        for ship, from in pairs(self.moving) do
            local body = bodyOf(ship)
            if body and V.len(V.sub(plain(body:getPos()), from)) > metres(5) then moved = moved + 1 end
        end
        self:check(moved > 0, "ships move meanwhile (%d)", moved)
        self:shoot("shipyard-4-later")
        -- The player's hand: a quarter turn, and as near as the wheel goes.
        self.azimuth = orbit.shownAzimuth
        orbit:input(math.rad(90), math.rad(20), 60, true)
        self:watch()
        self:go("turned")
    elseif self.step == "turned" and Engine:getTime() - self.stepAt > 3 then
        self:check(math.abs(orbit.shownAzimuth - self.azimuth) > math.rad(80), "a drag turns it")
        self:check(self.path.near > 1.04, "at its nearest it is outside the hull's sphere (%.2f radii)", self.path.near)
        self.path = nil
        orbit:input(0, 0, -100, true)
        self.hudHidden = true
        self:go("bare")
    elseif self.step == "bare" and self.stepFrames == 5 then
        self:check(not StationMenu.isShown(), "with the HUD hidden the menu is away, and the pad's A undocks")
        self.hudHidden = false
    elseif self.step == "bare" and self.stepFrames == 10 then
        self:check(StationMenu.isShown(), "and is back with it")
        local _, yard = menu("Shipyard")
        yard.go()
        self:go("screen")
    elseif self.step == "screen" and self.stepFrames == 20 then
        self:check(DockedScreen.isOpen() and StationViewSystem:isActive(), "the Shipyard screen opens over the view")
        self:check(not StationMenu.isShown() and not self:isStationShown(), "the menu is away under it")
        self:check(self.coveredFrames > 10, "the scene stands still behind it")
        self.heldAzimuth = orbit.shownAzimuth
        self:shoot("shipyard-7-screen")
    elseif self.step == "screen" and self.stepFrames == 25 then
        self:check(orbit.shownAzimuth == self.heldAzimuth, "and so does the camera")
        self:check(self:closeDockedScreens(), "Escape closes the screens")
        self:check(not DockedScreen.isOpen() and not self.pauseMenuOpen, "back to the view")
        self:check(not self:closeDockedScreens(), "a second Escape is the pause menu's")
        menu("Open station")
        StationMenu.entries()[1].go()
        self:check(DockedScreen.isOpen(), "Open station opens them again")
        self:closeDockedScreens()
        -- Any menu that closes puts the player's camera mode back: the view keeps the camera.
        self:openPauseMenu()
        self:closePauseMenu()
        GameState.ui.stationView = false
        self:go("off")
    elseif self.step == "off" and self.stepFrames == 5 then
        self:check(DockedScreen.isOpen(), "without the view the screens show while docked")
        self:check(not self:closeDockedScreens(), "and Escape doesn't close them")
        self:check(CameraManager:getActiveCameraName() == "PlayerChase", "the camera is the flight's")
        GameState.ui.stationView = true
    elseif self.step == "off" and self.stepFrames == 15 then
        self:check(StationViewSystem:isActive() and not DockedScreen.isOpen(), "with it on again the view is there")
        self:check(CursorManager:isVisible(), "the cursor is free")
    elseif self.step == "off" and self.stepFrames > 15 and StationViewSystem:isSettled() then
        self:watch()
        self:check(PlayerDockingSystem:undock(), "the ship undocks")
        self:go("leaving")
    elseif self.step == "leaving" and self:leaves("shipyard") then
        self:checkPath("shipyard, back")
        self:checkFlight("undocked")
        self:nextPart()
    end
end

parts["2"] = function(self)
    if self.step == "loaded" then
        if self.stepFrames < 20 then return end
        self:check(not PlayerDockingSystem:isDocked() and not DockedScreen.isOpen(), "loaded, the ship is in flight")
        self:checkFlight("loaded")
        return self:nextPart()
    end
    if not self.station then
        self.player:setMode(Enums.CameraMode.FirstPerson)
        return self:place(smallest(true))
    end
    if not self:settles("small") then return end
    if self.step == "settled" and self.again then
        self:go("save")
    elseif self.step == "settled" then
        self:checkOrbit()
        self:checkWaysBack()
        self:tellFacts()
        local _, yard = menu("Shipyard")
        self:check(yard == nil, "a station that sells no ships doesn't offer them")
        self:watch()
        self:check(PlayerDockingSystem:undock(), "the ship undocks")
        self:go("leaving")
    elseif self.step == "leaving" and self:leaves("small") then
        self:checkPath("small, back")
        self:checkFlight("undocked in first person")
        self.openedAt, self.path = nil, nil
        self.player:setMode(Enums.CameraMode.Chase)
        self.again = true
        self:go("reach")
    end
end

parts["3"] = function(self)
    if not self.station then
        local base = self:buildBase()
        if not self:check(base ~= nil, "an outpost is built into a rock") then return self:finish() end
        return self:place(base)
    end
    if not self:settles("base") then return end
    if self.step == "settled" then
        self:checkOrbit()
        self:checkWaysBack()
        self:tellFacts()
        self:watch()
        self:check(PlayerDockingSystem:undock(), "the ship undocks")
        self:go("leaving")
    elseif self.step == "leaving" and self:leaves("base") then
        self:checkPath("base, back")
        self:checkFlight("out of the base")
        self:nextPart()
    end
end

parts["4"] = function(self)
    if not self.station then return self:place(smallest(true)) end
    if not self:settles("dying") then return end
    if self.step == "settled" then
        self:watch()
        self.station:get(CoreComponents.Health):setCurrentHealth(0)
        self:go("dying")
    elseif self.step == "dying" then
        local dying = Registry:hasEntity(self.station) and self.station:get(Salvage.Dying)
        -- Its last seconds are the station's; the test goes on to its final blast.
        if dying and not self.blast then self.blast, dying.blastAt = true, SimClock:now() end
        if StationViewSystem:isActive() or DockingSystem:phaseOf(self.playerShip) then return end
        self:check(self.blast == true, "the station died")
        self:check(V.len(V.sub(plain(CameraManager:getEye()), plain(bodyOf(self.playerShip):getPos())))
            < 20 * bodyOf(self.playerShip):getBoundingRadius(), "the camera is with the ship")
        self:check(self.path.turn < TURN and self.path.jolt < JOLT,
            "it went back smoothly (%.0f degrees a second at %s, %.3f radii/s at %s, at most)", self.path.turn,
            self.path.turnAt or "-", self.path.jolt, self.path.joltAt or "-")
        self:checkFlight("the station gone")
        self:nextPart()
    end
end

---The next part asked for, or the end.
function StationViewTest:nextPart()
    local at = self.part and PARTS:find(self.part, 1, true) or 0
    self.part = PARTS:sub(at + 1, at + 1)
    self.station, self.path, self.openedAt, self.again = nil, nil, nil, nil
    if self.part == "" then return self:finish() end
    self:go("start")
end

function StationViewTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.taken = self.taken or {}
    self.settle = (self.settle or 0) + 1
    if self.settle < 30 then return end
    if not self.part then self:nextPart() end
    self.stepFrames = self.stepFrames + 1
    if Engine:getTime() - self.stepAt > STEP_S then
        self:check(false, "part %s, step %s in time", tostring(self.part), tostring(self.step))
        return self:finish()
    end
    parts[self.part](self)
end

---Saves and loads the way the menus do, through the frame loop.
function StationViewTest:onInput(data)
    Game.onInput(self, data)
    if self.done or self.step ~= "save" then return end
    if not self.saving then
        self.saving = true
        self:check(PlayerDockingSystem:isDocked() and StationViewSystem:isActive(), "docked again, in the view")
        self:check(self:saveGame(SLOT, { name = "StationViewTest" }), "the game saves while docked")
    elseif not self.saveJob and not self.loading then
        self.loading = true
        self:check(StationViewSystem:isActive(), "the view stays through the save")
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    elseif self.loading and not self.loadJob then
        if not self:check(self.loadError == nil, "the save loaded: %s", tostring(self.loadError)) then
            return self:finish()
        end
        self.loading, self.saving, self.path = nil, nil, nil
        self:go("loaded")
    end
end

return StationViewTest

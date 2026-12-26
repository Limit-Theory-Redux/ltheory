-- Checks the cursor freed in flight (`FlightPointer`, `PlayerController:freeCursor`): starts the default
-- scenario in the chase view with a ship held ahead, and checks that
-- - the cursor steers the ship, then freed it doesn't: the ship holds its heading, no marker drawn;
-- - the ship under the pointer is the one it would pick, a click targets it;
-- - a right click on it opens its menu, and the menu's "Autopilot to it" engages the autopilot;
-- - a click on a HUD panel does what its key does (the exploration strip: the system scan);
-- - a right click on empty space steers again from the screen's middle, the ship not turning.
-- Then it turns the ship to the planet, and points at an object of each kind in turn (`TOUR`): what is under
-- the pointer, that a click picks it, that its menu has the autopilot and the autopilot takes it, that the
-- selection's mark outlasts the free cursor, that a ship in front of a planet wins, that a gate behind one can't
-- be picked, and that a right click on a planet that fills the view steers again. It reports what pointing costs
-- among a belt's rocks.
-- The default scenario has no gates: with LTHEORY_POINTER_GALAXY=1 it makes the tour alone, in the Galaxy
-- scenario.
-- With LTHEORY_POINTER_SHOTS (a folder) it saves a screenshot of the flight's marker over space and over the
-- planet, of the free cursor on the ship and its menu, and of each stop of the tour.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/FlightPointerTest
-- Design: doc/script/player.md

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local ConstructComponents = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local CursorManager = require('Input.CursorManager')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local ScreenProjection = require('Shared.Helpers.ScreenProjection')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local FlightPointer = require('Modules.Player.Managers.FlightPointer')
local FlightObjects = require('Modules.Player.Managers.FlightObjects')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local CanisterSystem = require('Modules.Salvage.Systems.CanisterSystem')
local WreckSystem = require('Modules.Salvage.Systems.WreckSystem')
local DiscoveryRenderSystem = require('Modules.UI.Systems.DiscoveryRenderSystem')
local TravelComponents = require('Modules.Travel.Components')
local QueryKinds = require('Shared.Query.QueryKinds')
local DiscoverySystem = require('Modules.Discovery.Systems.DiscoverySystem')
local ContactNames = require('Modules.Sensors.ContactNames')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class FlightPointerTest: LimitTheoryRedux
local FlightPointerTest = Subclass("FlightPointerTest", Game)

local SHOTS = os.getenv('LTHEORY_POINTER_SHOTS')
local SETTLE_FRAMES = 90
-- How far ahead the other ship is held.
local AHEAD_M = 500

-- With gates, only the tour.
local GALAXY = os.getenv('LTHEORY_POINTER_GALAXY') == '1'

if GALAXY then
    local scenario = {}
    for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
    scenario.historyYears = 100
    FlightPointerTest.autostartScenario = scenario
    FlightPointerTest.autostartSeed = 7
else
    FlightPointerTest.autostartScenario = Scenarios.default
    FlightPointerTest.autostartSeed = 1
end

function FlightPointerTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function FlightPointerTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

function FlightPointerTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FlightPointerTest: FAILED: " .. what, ...)
    end
    return ok
end

function FlightPointerTest:finish()
    Log.Info("FlightPointerTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---The window pixel of the held ship, or nil off screen.
function FlightPointerTest:targetPixel()
    if not (self.target and self.target:isValid()) then return nil end
    return ScreenProjection.toScreen(ScreenProjection.active({}), body(self.target):getPos())
end

---The player's ship and the other one held still: the player's turned as the test put it (its
---steering is read off its controls, not its turn), the other `AHEAD_M` ahead of the camera.
function FlightPointerTest:hold()
    local rb = body(self.playerShip)
    self.heldRot = self.heldRot or rb:getRot()
    rb:setRot(self.heldRot)
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    if self.target and self.target:isValid() and self.targetAt then
        local trb = body(self.target)
        trb:setPos(self.targetAt)
        trb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
end

function FlightPointerTest:spawnTarget()
    local p, f = body(self.playerShip):getPos(), CameraManager:getForward()
    local d = ScaleConfig:toGameUnits(AHEAD_M, "starSystem")
    self.targetAt = Position(p.x + f.x * d, p.y + f.y * d, p.z + f.z * d)
    self.target = SpawnerSystem:spawnAgent({ kind = "Hauler", position = self.targetAt, economy = false })
    -- Without its pilot: the test holds it.
    self.target:remove(ConstructComponents.ControlInput)
end

---The first entity with `component`, or nil.
local function first(component)
    for entity in Registry:view(component) do return entity end
end

---Puts the ship at `at` and turns it to `to`.
function FlightPointerTest:stand(at, to)
    body(self.playerShip):setPos(at)
    local d = to:relativeTo(at)
    self.heldRot = Quat.FromLook(Vec3f(d.x, d.y, d.z):normalize(), Vec3f(0, 1, 0))
end

---Where a ship stands `radii` of an entity's radii from it, a little above its plane.
function FlightPointerTest:awayFrom(entity, radii)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local radius = rb and rb:getRigidBody():getBoundingRadius() or entity:get(PhysicsComponents.Transform):getScale()
    local p, d = QueryKinds.positionOf(entity), radius * radii
    return Position(p.x + d * 0.6, p.y + d * 0.25, p.z + d * 0.76)
end

---Puts the ship out in the open, above everything, and gives the place `AHEAD_M` ahead of it.
---@return Position
function FlightPointerTest:openAhead()
    local p, d = body(self.playerShip):getPos(), ScaleConfig:toGameUnits(AHEAD_M, "starSystem")
    local at = Position(p.x, p.y + 80 * d, p.z)
    local to = Position(at.x + d, at.y, at.z)
    self:stand(at, to)
    return to
end

-- The tour's stops: `go(test)` puts the ship there and gives what to point at (a function, its place now), or nil
-- when the system has none; `kind` is what should be under the pointer.
local TOUR = {
    { name = "planet", kind = "planet", go = function(test)
        local planet = first(CelestialComponents.Planet)
        test:stand(test:awayFrom(planet, 8), QueryKinds.positionOf(planet))
        return function() return QueryKinds.positionOf(planet) end, planet
    end },
    { name = "ship-over-planet", kind = "target", go = function(test)
        local planet = first(CelestialComponents.Planet)
        local at, to = test:awayFrom(planet, 8), QueryKinds.positionOf(planet)
        test:stand(at, to)
        local d = to:relativeTo(at)
        local k = ScaleConfig:toGameUnits(AHEAD_M, "starSystem") / math.sqrt(d.x ^ 2 + d.y ^ 2 + d.z ^ 2)
        test.targetAt = Position(at.x + d.x * k, at.y + d.y * k, at.z + d.z * k)
        return function() return body(test.target):getPos() end, test.target
    end },
    { name = "gate-behind-planet", kind = "planet", go = function(test)
        local gate = first(TravelComponents.Gate)
        if not gate then return nil end
        test.targetAt = nil
        body(test.target):setPos(test:awayFrom(first(CelestialComponents.Planet), 400))
        local planet = first(CelestialComponents.Planet)
        local p, g = QueryKinds.positionOf(planet), QueryKinds.positionOf(gate)
        local d, reach = p:relativeTo(g), body(planet):getBoundingRadius() * 4
        local k = reach / math.sqrt(d.x ^ 2 + d.y ^ 2 + d.z ^ 2)
        test:stand(Position(p.x + d.x * k, p.y + d.y * k, p.z + d.z * k), g)
        return function() return QueryKinds.positionOf(gate) end, planet
    end },
    { name = "world-fills-view", kind = "planet", fills = true, go = function(test)
        local planet = first(CelestialComponents.Planet)
        test:stand(test:awayFrom(planet, 1.4), QueryKinds.positionOf(planet))
        return function() return QueryKinds.positionOf(planet) end, planet
    end },
    { name = "moon", kind = "moon", go = function(test)
        local moon = first(CelestialComponents.Moon)
        if not moon then return nil end
        test:stand(test:awayFrom(moon, 10), QueryKinds.positionOf(moon))
        return function() return QueryKinds.positionOf(moon) end, moon
    end },
    { name = "star", kind = "star", go = function(test)
        local star = first(CelestialComponents.Star)
        test:stand(test:awayFrom(star, 40), QueryKinds.positionOf(star))
        return function() return QueryKinds.positionOf(star) end, star
    end },
    { name = "gate", kind = "gate", jumps = true, go = function(test)
        local gate = first(TravelComponents.Gate)
        if not gate then return nil end
        test:stand(test:awayFrom(gate, 9), QueryKinds.positionOf(gate))
        return function() return QueryKinds.positionOf(gate) end, gate
    end },
    -- Beyond the picking range.
    { name = "far-station", kind = "station", go = function(test)
        local station = first(ConstructComponents.SpaceStation)
        if not station then return nil end
        local p = QueryKinds.positionOf(station)
        local d = ScaleConfig:toGameUnits(Config.game.playerAim.pickRangeM * 1.3, "starSystem")
        test:stand(Position(p.x + d * 0.6, p.y + d * 0.8, p.z), p)
        return function() return QueryKinds.positionOf(station) end, station
    end },
    { name = "wreck", kind = "wreck", go = function(test)
        local to = test:openAhead()
        local wreck = WreckSystem:wreck({ kind = "Hauler", seed = 7, name = "Test Hauler", position = to })
        return function() return QueryKinds.positionOf(wreck) end, wreck
    end },
    { name = "signal", kind = "signal", go = function(test)
        local mark = DiscoveryRenderSystem.marks()[1]
        if not mark then return nil end
        local p, d = mark.pos, ScaleConfig:toGameUnits(200000, "starSystem")
        test:stand(Position(p.x + d * 0.6, p.y + d * 0.8, p.z), p)
        return function()
            local now = DiscoveryRenderSystem.markOf(mark.thing)
            return now and now.pos or p
        end
    end },
    { name = "cargo", kind = "cargo", go = function(test)
        local to = test:openAhead()
        local canister = CanisterSystem:place({ position = to, cargo = { [1] = 5 } })
        return function() return QueryKinds.positionOf(canister) end, canister
    end },
    { name = "belt-rock", kind = "asteroid", times = true, go = function(test)
        for field in Registry:view(CelestialComponents.AsteroidBeltData) do
            local rocks = field:get(CelestialComponents.AsteroidBeltData):getAsteroidData()
            local best
            for i = 1, math.min(#rocks, 5000) do
                if not rocks[i].cleared and (not best or rocks[i].scale > rocks[best].scale) then best = i end
            end
            if best then
                local p, d = AsteroidFieldSystem.rockPosition(field, best), rocks[best].scale * 25
                test:stand(Position(p.x + d * 0.8, p.y + d * 0.6, p.z), p)
                return function() return AsteroidFieldSystem.rockPosition(field, best) end
            end
        end
        return nil
    end },
}
local STOP_FRAMES = 60
-- Seconds the sensor may take to make a ship out.
local SENSOR_S = 10

---A frame of the tour, `f` from its start.
---@return boolean done
function FlightPointerTest:tour(f)
    local stop = TOUR[math.floor(f / STOP_FRAMES) + 1]
    if not stop then return true end
    local player, actions, at = self.player, self:pointerActions(), f % STOP_FRAMES
    if at == 0 then
        FlightPointer:select(nil)
        PlayerAim:clearTarget()
        self.pointAt, self.pointEntity = stop.go(self)
        if not self.pointAt then Log.Info("FlightPointerTest: no %s here", stop.name) end
        if not player:isCursorFree() then player:freeCursor() end
        return false
    end
    if not self.pointAt then return false end
    local x, y = ScreenProjection.toScreen(ScreenProjection.active({}), self.pointAt())
    if at < 50 then
        if x then FlightPointer:pointTo(x, y) end
        return false
    end
    if at == 50 and stop.kind == "target" and not ContactNames.of(self.pointEntity) then
        -- A ship is "Contact" until the sensor has made it out: hold the tour a frame, for so long at most.
        self.unknownAt = self.unknownAt or Engine:getTime()
        if Engine:getTime() - self.unknownAt < SENSOR_S then
            if x then FlightPointer:pointTo(x, y) end
            self.frames = self.frames - 1
            return false
        end
    end
    if at == 50 then
        local hover = FlightPointer.hover
        self:check(x ~= nil, "%s is on screen", stop.name)
        self:check(hover and hover.kind == stop.kind, "%s: the pointer is on a %s (%s)", stop.name, stop.kind,
            hover and hover.kind .. " " .. hover.name or "nothing")
        self:check(hover and (not self.pointEntity or (hover.entity and hover.entity.id == self.pointEntity.id)),
            "%s: the right one", stop.name)
        if hover then
            if stop.kind == "target" or stop.kind == "station" then
                -- As the sensor and the survey know it.
                self:check(hover.name ~= "Contact" and hover.name == ContactNames.of(hover.entity),
                    "%s: its name is what the player knows it by (%s)", stop.name, hover.name)
            end
            Log.Info("FlightPointerTest: %s: %s, %s away, %.0f px", stop.name, hover.name,
                ScaleConfig:formatDistance(hover.distance), hover.half)
        end
        if hover and (stop.kind == "planet" or stop.kind == "moon") and not stop.fills then
            -- Its top edge as the camera shows it.
            local p, up = hover.where(), CameraManager:getUp()
            local r = hover.radius
            local _, ey = ScreenProjection.toScreen(ScreenProjection.active({}),
                Position(p.x + up.x * r, p.y + up.y * r, p.z + up.z * r))
            local edge = ey and math.abs(ey - hover.y) or 0
            self:check(math.abs(hover.half / edge - 1) < 0.05, "%s: the bracket is as large as it (%.0f px, %.0f)",
                stop.name, hover.half, edge)
        end
        if SHOTS then self.shot = SHOTS .. "/tour-" .. stop.name .. ".png" end
        if stop.times then
            local from, n = Engine:getTime(), 200
            for i = 1, n do FlightObjects.at(self.playerShip, x + (i % 20) * 9, y + (i % 7) * 9) end
            Log.Info("FlightPointerTest: pointing among %s costs %.3f ms", stop.name,
                (Engine:getTime() - from) * 1000 / n)
        end
    elseif at == 52 and x then
        FlightPointer:press(player, "primary", x, y, actions)
        local selected, picked = FlightPointer.selected, PlayerAim:getPicked()
        local entity = self.pointEntity
        if entity and FlightObjects.ofEntity(entity, stop.kind).target then
            self:check(picked and picked.id == entity.id and not selected, "%s: a click targets it", stop.name)
        else
            self:check(selected and selected.kind == stop.kind and not picked, "%s: a click selects it", stop.name)
        end
        FlightPointer:press(player, "secondary", x, y, actions)
        if stop.fills then
            self:check(not player:isCursorFree(), "%s: a right click on it steers again", stop.name)
            self:check(FlightPointer.selected ~= nil, "%s: it stays selected", stop.name)
            return false
        end
        local menu, row = FlightPointer.menu, nil
        for _, item in ipairs(menu and menu.items or {}) do
            if item[1] == (stop.jumps and "Jump through it" or "Autopilot to it") then row = item end
        end
        self:check(row ~= nil, "%s: a right click opens its menu, with the autopilot", stop.name)
        if row and not stop.jumps then
            row[2]()
            self:check(AutoPilotSystem:isActive(self.playerShip), "%s: the autopilot flies to it", stop.name)
            local cancels = FlightPointer:itemsFor(FlightObjects.at(self.playerShip, x, y), actions)[1][1]
            self:check(cancels == "Cancel autopilot", "%s: and its menu cancels it (%s)", stop.name, cancels)
            actions.pilot.cancel()
        end
        FlightPointer:close(player)
    elseif at == 54 and FlightPointer.selected and stop.name == "planet" then
        self:check(not player:isCursorFree(), "%s: it stays selected while the cursor steers", stop.name)
        if SHOTS then self.shot = SHOTS .. "/tour-planet-selected.png" end
    end
    return false
end

function FlightPointerTest:steering()
    local flight = self.playerShip:get(ConstructComponents.ShipFlightControl)
    return flight:getYaw(), flight:getPitch()
end

---@param data EventData
function FlightPointerTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local f = self.frames - SETTLE_FRAMES
    if f < 0 then return end
    local player = self.player
    local w, h = Window:width(), Window:height()
    self:hold()
    if f == 0 then
        player:setMode(Enums.CameraMode.Chase)
        self:spawnTarget()
        if GALAXY then self.frames = SETTLE_FRAMES + 209 end
    elseif f > 0 and f < 30 then
        player.cursorX, player.cursorY = 0.5, -0.4
    elseif f == 30 then
        local yaw, pitch = self:steering()
        self:check(yaw > 0.1 and pitch > 0.1, "the cursor steers the ship (yaw %.2f, pitch %.2f)", yaw, pitch)
        player.cursorX, player.cursorY = 0.08, 0.05
    elseif f == 40 then
        if SHOTS then self.shot = SHOTS .. "/marker-space.png" end
    elseif f >= 42 and f < 50 then
        player.cursorX, player.cursorY = 0.5, -0.4
    elseif f == 50 then
        local x, y = player:aimMarker()
        self:check(player:freeCursor() and player:isCursorFree(), "right click frees the cursor")
        self:check(not CursorManager:isVisible() and CursorManager:getGrabMode() == CursorGrabMode.Confined,
            "the system cursor stays hidden (the HUD draws the pointer) and in the window")
        self:check(player:aimMarker() == nil, "no aim marker while it is free")
        self:check(x and math.abs(x - w * 0.75) < 1 and math.abs(y - h * 0.3) < 1,
            "the pointer starts where the marker was (%s, %s)", tostring(x), tostring(y))
        FlightPointer:pointTo(x, y)
    elseif f == 90 then
        local yaw, pitch = self:steering()
        self:check(math.abs(yaw) < 0.02 and math.abs(pitch) < 0.02,
            "free, the ship holds its heading though the cursor was off the middle (yaw %.3f, pitch %.3f)", yaw, pitch)
        self:check(not player:fireHeld(), "free, the trigger doesn't fire")
        local tx, ty = self:targetPixel()
        self:check(tx ~= nil, "the other ship is on screen")
        if tx then FlightPointer:pointTo(tx, ty) end
    elseif f == 92 then
        local hover = FlightPointer.hover
        self:check(hover and hover.entity == self.target, "the ship under the pointer is bracketed (%s)",
            hover and hover.name or "nothing")
        if SHOTS then self.shot = SHOTS .. "/pointer-hover.png" end
    elseif f == 94 then
        PlayerAim:clearTarget()
        local tx, ty = self:targetPixel()
        if tx then FlightPointer:press(player, "primary", tx, ty, self:pointerActions()) end
        self:check(PlayerAim:getPicked() == self.target, "a click on it targets it")
        self:check(player:isCursorFree(), "and the cursor stays free")
    elseif f == 96 then
        local tx, ty = self:targetPixel()
        if tx then FlightPointer:press(player, "secondary", tx, ty, self:pointerActions()) end
        local menu = FlightPointer.menu
        self.autopilotRow = nil
        for i, item in ipairs(menu and menu.items or {}) do
            if item[1] == "Autopilot to it" then self.autopilotRow = i end
        end
        self:check(menu and menu.entity == self.target and self.autopilotRow,
            "a right click on it opens its menu, with the autopilot (%d rows)", menu and #menu.items or 0)
        local mx, my = FlightPointer:menuRowPlace(self.autopilotRow or 1)
        if mx then FlightPointer:pointTo(mx, my) end
        if SHOTS then self.shot = SHOTS .. "/pointer-menu.png" end
    elseif f == 100 then
        local mx, my = FlightPointer:menuRowPlace(self.autopilotRow or 1)
        if mx then FlightPointer:press(player, "primary", mx, my, self:pointerActions()) end
        self:check(AutoPilotSystem:isActive(self.playerShip), "its menu's autopilot flies the ship to it")
        self:check(FlightPointer.menu == nil, "and closes the menu")
        self:pointerActions().pilot.cancel()
    elseif f == 104 then
        local spot = FlightPointer:spotNamed("scan")
        self:check(spot ~= nil, "the exploration strip takes clicks while the cursor is free")
        if spot then
            FlightPointer:pointTo(spot.x + spot.w / 2, spot.y + spot.h / 2)
            FlightPointer:press(player, "primary", spot.x + spot.w / 2, spot.y + spot.h / 2, self:pointerActions())
            self:check(DiscoverySystem:scanState() ~= nil, "a click on it starts the system scan")
        end
    elseif f == 106 then
        if SHOTS then self.shot = SHOTS .. "/pointer-panel.png" end
    elseif f == 108 then
        -- Empty space: up and left, away from the ship ahead and the panels.
        FlightPointer:press(player, "secondary", w * 0.35, h * 0.25, self:pointerActions())
        FlightPointer:pointTo(nil)
        self:check(not player:isCursorFree(), "a right click on empty space steers again")
        self:check(player.cursorX == 0 and player.cursorY == 0, "from the screen's middle")
        self:check(CursorManager:getGrabMode() == CursorGrabMode.Locked, "the system cursor locked again")
    elseif f > 108 and f < 130 then
        local yaw, pitch = self:steering()
        self.mostTurn = math.max(self.mostTurn or 0, math.abs(yaw), math.abs(pitch))
    elseif f == 130 then
        self:check((self.mostTurn or 1) < 0.02, "back to steering, the ship doesn't turn (most %.3f)", self.mostTurn or 1)
        self:check(player:aimMarker() ~= nil, "and the marker is drawn again")
        -- Toward the planet, from above the belt (its rocks out of the view).
        local planet
        for entity in Registry:view(CelestialComponents.Planet) do planet = planet or entity end
        if self:check(planet ~= nil, "the system has a planet") then
            local rb = body(self.playerShip)
            local p = rb:getPos()
            rb:setPos(Position(p.x, p.y + ScaleConfig:toGameUnits(200000, "starSystem"), p.z))
            local here = rb:getPos()
            local d = body(planet):getPos():relativeTo(here)
            self.heldRot = Quat.FromLook(Vec3f(d.x, d.y, d.z):normalize(), Vec3f(0, 1, 0))
        end
        player.cursorX, player.cursorY = 0.08, 0.05
    elseif f == 200 then
        if SHOTS then self.shot = SHOTS .. "/marker-planet.png" end
    elseif f == 202 then
        player:freeCursor()
        FlightPointer:pointTo(w * 0.62, h * 0.58)
    elseif f == 206 then
        if SHOTS then self.shot = SHOTS .. "/pointer-planet.png" end
    elseif f == 208 then
        FlightPointer:close(player)
        player.cursorX, player.cursorY = 0, 0
    elseif f >= 210 and self:tour(f - 210) then
        FlightPointer:pointTo(nil)
        self:finish()
    end
end

return FlightPointerTest

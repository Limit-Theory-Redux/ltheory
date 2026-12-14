-- Checks the cursor freed in flight (`FlightPointer`, `PlayerController:freeCursor`): starts the default
-- scenario in the chase view with a ship held ahead, and checks that
-- - the cursor steers the ship, then freed it doesn't: the ship holds its heading, no marker drawn;
-- - the ship under the pointer is the one it would pick, a click targets it;
-- - a right click on it opens its menu, and the menu's "Autopilot to it" engages the autopilot;
-- - a click on a HUD panel does what its key does (the exploration strip: the system scan);
-- - a right click on empty space steers again from the screen's middle, the ship not turning.
-- Last it turns the ship to the planet. With LTHEORY_POINTER_SHOTS (a folder) it saves a screenshot of
-- the flight's marker over space and over the planet, and of the free cursor on the ship and its menu.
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
local DiscoverySystem = require('Modules.Discovery.Systems.DiscoverySystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class FlightPointerTest: LimitTheoryRedux
local FlightPointerTest = Subclass("FlightPointerTest", Game)

local SHOTS = os.getenv('LTHEORY_POINTER_SHOTS')
local SETTLE_FRAMES = 90
-- How far ahead the other ship is held.
local AHEAD_M = 500

FlightPointerTest.autostartScenario = Scenarios.default
FlightPointerTest.autostartSeed = 1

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
        FlightPointer:pointTo(nil)
        self:finish()
    end
end

return FlightPointerTest

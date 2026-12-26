-- Measures how smoothly things move on the screen, in the real game with uneven frames: it plays a
-- fixed scene and notes where chosen things are each frame, in the world and as drawn, then logs how far
-- each is off the smooth way through its neighbouring frames (`MotionTrace`): median, 95th percentile
-- and worst. For what the HUD draws over a thing (the target's brackets, the aim's reticle) also how far
-- it is off the thing itself, and for all labels and marks the one farthest off its place each frame:
-- those the HUD's page draws, before the scene, and those drawn after it. Pixels are those of a window
-- 1280 wide, whatever the window's size.
--
-- The frames take between 12 and 28 ms, by a seeded pattern, and part of each passes in PreSim, as the
-- game's own work does. The phases:
--   straight  the player's ship at full speed, a hauler ahead as its target, a wingman beside it, guns firing
--   turning   the same with the ship turning hard
--   boost     straight on, the boost pressed and let go: its kicks widen the view from one frame to the next
--   fight     one fighter after another near the camera, their turrets turning
--   docking   a hauler gliding into a station's port, the station's drones about it
--   debris    the pieces of a broken hull drifting by, near and far
--
-- Fails when a limit of `LIMITS` or `LABEL_LIMITS` is passed. LTHEORY_SMOOTH_REPORT=1 only measures.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr Tests/Perf/SmoothMotionTest

local Scenarios           = require('Config.Scenarios')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Registry            = require('Core.ECS.Registry')
local ShipActions         = require('Input.ActionBindings.ShipActions')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local StationDroneSystem  = require('Modules.Constructs.Systems.StationDroneSystem')
local ProjectileSystem    = require('Modules.Constructs.Systems.ProjectileSystem')
local CoreComponents      = require('Modules.Core.Components')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local Nav                 = require('Modules.Navigation')
local PhysicsComponents   = require('Modules.Physics.Components')
local PlayerAim           = require('Modules.Player.Managers.PlayerAim')
local RenderComponents    = require('Modules.Rendering.Components')
local Salvage             = require('Modules.Salvage.Components')
local DebrisFieldSystem   = require('Modules.Salvage.Systems.DebrisFieldSystem')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local HudFeeds            = require('Modules.UI.HudFeeds')
local ScreenProjection    = require('Shared.Helpers.ScreenProjection')
local HudViewSpace        = require('UI.HmGui.Components.Hud.Sensor.HudViewSpace')
local MotionTrace         = require('States.App.Tests.Support.MotionTrace')
local Game                = require('States.App.LTheoryRedux')

---@class SmoothMotionTest: LimitTheoryRedux
local SmoothMotionTest = Subclass("SmoothMotionTest", Game)

SmoothMotionTest.autostartScenario = Scenarios.find("Economy")
SmoothMotionTest.autostartSeed = 7

local REPORT_ONLY = os.getenv("LTHEORY_SMOOTH_REPORT") == "1"
-- A frame's length, seconds, and how much of it passes in PreSim.
local FRAME_MIN_S, FRAME_MAX_S, PRESIM_MAX_S = 0.012, 0.028, 0.002
-- The first frames of a phase aren't measured: ships pick up speed and turn.
local SETTLE_S = 3
-- How far ahead of the player's ship a ship sent on flies (metres): too near for its travel drive, which
-- would take it out of the scene, and too far to arrive while it is measured.
local AHEAD_M = 12000
-- The width of the window pixels are given for.
local WIDTH = 1280
-- The most a thing's 95th percentile may shake, pixels, by its name.
local LIMITS = {
    ["straight: the player's ship"] = 0.1,
    ["straight: the target"] = 0.1,
    ["turning: the camera's turn"] = 0.1,
    ["turning: brackets on the target"] = 0.1,
    ["turning: reticle on the target"] = 0.1,
    ["debris: far debris, piece 2"] = 0.1,
}

local PAGE_LABELS, SCENE_LABELS = "a label of the HUD's page", "a mark drawn after the scene"
-- The farthest a label may ever be off its place, pixels, by its name.
local LABEL_LIMITS = {
    ["turning: " .. PAGE_LABELS] = 0.5,
    ["boost: " .. PAGE_LABELS] = 0.5,
}

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

local function bodyOf(entity)
    local rb = entity and Registry:hasEntity(entity) and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody() or nil
end

-- No fire ends what is measured.
local function toughen(ship)
    local health = ship:get(CoreComponents.Health)
    if not health then return end
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
end

local function spinUntil(at)
    while Engine:getTime() < at do end
end

---The place `right`, `up` and `forward` metres from the player's ship, in the axes it had when the scene began.
function SmoothMotionTest:off(right, up, forward)
    local p, r, u, f = bodyOf(self.playerShip):getPos(), self.right, self.up, self.forward
    local a, b, c = units(right), units(up), units(forward)
    return Position(
        p.x + r.x * a + u.x * b + f.x * c,
        p.y + r.y * a + u.y * b + f.y * c,
        p.z + r.z * a + u.z * b + f.z * c)
end

---Puts the player's ship at `at`, at rest, facing along the scene's axes.
function SmoothMotionTest:place(at)
    local body = bodyOf(self.playerShip)
    body:setPos(at)
    body:setRot(self.rotation)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

-- What is measured -------------------------------------------------------------------------------------

---Watches a thing in the phase under way. `where` gives its place now, or nil; `from`, a second thing its
---metres are measured against (its own movement in the world isn't of interest).
function SmoothMotionTest:watch(name, where, from)
    self.watched[#self.watched + 1] = { name = self.phase .. ": " .. name, where = where, from = from }
end

local function placeOf(entity)
    return function()
        local body = bodyOf(entity)
        return body and body:getPos()
    end
end

---Watches the ends of up to `max` of an armed ship's barrels: a turret's turn shows as well as its place.
function SmoothMotionTest:watchTurrets(name, ship, max)
    for _, battery in ipairs(self.weaponCombat:getBatteries()) do
        if battery.ship == ship then
            for i = 1, math.min(max, #battery.turrets) do
                local turret = battery.turrets[i]
                self:watch(name .. " " .. i, function()
                    local p, f = turret.body:getPos(), turret.body:getRot():getForward()
                    local l = turret.body:getScale()
                    return Position(p.x + f.x * l, p.y + f.y * l, p.z + f.z * l)
                end, placeOf(ship))
            end
        end
    end
end

---Watches one shot after another: a shot is followed while it flies, then the next one is taken.
function SmoothMotionTest:watchShots()
    local followed, entry
    self:watch("a shot", function()
        if not (followed and followed.slot) then
            if followed then entry.jumped = true end
            local shots = ProjectileSystem:allShots()
            followed = nil
            for i = 1, #shots do
                if shots[i].slot and shots[i].component.sourceShip == self.playerShip then followed = shots[i] end
            end
        end
        return followed and followed.pos
    end, placeOf(self.playerShip))
    entry = self.watched[#self.watched]
end

local projector = {}
-- The projection itself, which `listenToHud` puts its ear to.
local toScreen = ScreenProjection.toScreen

---Notes a place of the world and the pixel something is drawn at for it.
function SmoothMotionTest:noteLabel(world, x, y)
    local labels = self.labels
    labels[#labels + 1] = { x = world.x, y = world.y, z = world.z, px = x, py = y,
        name = self.drawing and SCENE_LABELS or PAGE_LABELS }
end

---How far the label farthest off its place is, of the page's and of those drawn after the scene.
function SmoothMotionTest:measureLabels()
    local worst, eye = {}, projector.origin
    for _, l in ipairs(self.labels) do
        local x, y = ScreenProjection.relativeToScreen(projector, l.x - eye.x, l.y - eye.y, l.z - eye.z)
        if x and ScreenProjection.inViewport(projector, x, y) then
            local off = math.sqrt((l.px - x) ^ 2 + (l.py - y) ^ 2) * WIDTH / projector.w
            worst[l.name] = math.max(worst[l.name] or 0, off)
        end
    end
    for name, off in pairs(worst) do
        local key = self.phase .. ": " .. name
        local offs = self.markOff[key] or {}
        self.markOff[key] = offs
        offs[#offs + 1] = off
    end
end

---The places the HUD draws its labels and the target's marks at are noted as it projects them.
function SmoothMotionTest:listenToHud()
    self.marks, self.labels = {}, {}
    local project = HudViewSpace.project
    HudViewSpace.project = function(view, world, radius)
        local m = project(view, world, radius)
        if m.px then self:noteLabel(world, m.px * view.s, m.py * view.s) end
        local target = HudFeeds.sensor and HudFeeds.sensor.target
        if target and world == target.contact.world and m.px then
            self.marks.brackets = { m.px * view.s, m.py * view.s }
        end
        return m
    end
    ScreenProjection.toScreen = function(p, pos)
        local x, y = toScreen(p, pos)
        if x then self:noteLabel(pos, x, y) end
        local target = HudFeeds.aim and HudFeeds.aim.target
        if x and target and pos == target.position then self.marks.reticle = { x, y } end
        return x, y
    end
end

---Notes where everything watched is, once the frame is drawn.
function SmoothMotionTest:measure()
    if self.phaseTime < SETTLE_S then return end
    local trace, t = self.trace, self.frameAt
    ScreenProjection.active(projector)
    local metres, pixels = 1 / units(1), WIDTH / projector.w
    for _, w in ipairs(self.watched) do
        local p = w.where()
        local from = w.from and w.from()
        if w.jumped or not p or (w.from and not from) then
            trace:gap(w.name, "m")
            trace:gap(w.name, "px")
            w.jumped = nil
        end
        if p then
            local o = from or projector.origin
            if from or not w.from then
                trace:add(w.name, "m", t, (p.x - o.x) * metres, (p.y - o.y) * metres, (p.z - o.z) * metres)
            end
            local x, y = toScreen(projector, p)
            if x and ScreenProjection.inViewport(projector, x, y, projector.w) then
                trace:add(w.name, "px", t, x * pixels, y * pixels)
            else
                trace:gap(w.name, "px")
            end
        end
    end
    self:measureLabels()
    local target = PlayerAim:getPicked()
    local body = bodyOf(target)
    local x, y
    if body then x, y = toScreen(projector, body:getPos()) end
    for _, mark in ipairs({ "brackets", "reticle" }) do
        local drawn, name = self.marks[mark], self.phase .. ": " .. mark .. " on the target"
        if drawn and x then
            local dx, dy = (drawn[1] - x) * pixels, (drawn[2] - y) * pixels
            trace:add(name, "px", t, dx, dy)
            local offs = self.markOff[name] or {}
            self.markOff[name] = offs
            offs[#offs + 1] = math.sqrt(dx * dx + dy * dy)
        else
            trace:gap(name, "px")
        end
    end
    -- The stages' own times against the simulation's: what moves by one is off what moves by the other.
    local dts = self.stageDt
    for stage, dt in pairs(dts) do
        local name = "frame time: " .. stage .. " against Sim"
        local list = self.stageOff[name] or {}
        self.stageOff[name] = list
        list[#list + 1] = math.abs(dt - (dts.Sim or dt)) * 1000
    end
end

-- The phases -------------------------------------------------------------------------------------------

local PHASES = {}

---Sends a ship on ahead of the player's for as long as the phases that watch it last, at its normal speed.
function SmoothMotionTest:sendAhead(ship)
    toughen(ship)
    Nav.order(ship, Nav.Orders.MoveTo { target = self:off(0, 0, AHEAD_M) })
end

PHASES[1] = { name = "straight", seconds = 9, start = function(self)
    self:place(self.quiet)
    local target = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = self.boss, economy = false,
        position = self:off(250, 40, 2400) })
    bodyOf(target):setRot(self.rotation)
    self:sendAhead(target)
    -- Unarmed: it has no fight of its own to fly off to.
    local wingman = SpawnerSystem:spawnAgent({ kind = "Hauler", economy = false,
        position = self:off(120, 30, 160) })
    bodyOf(wingman):setRot(self.rotation)
    self.wingOrder = Nav.order(wingman, Nav.Orders.Follow { target = self.playerShip, offset = Vec3d(120, 30, 160) })
    PlayerAim:pick(target)
    self.target, self.wingman = target, wingman
    self.thrust, self.fire, self.cursorX = 1, true, 0
    self:watchFlight()
end }

---What the straight and the turning flight watch.
function SmoothMotionTest:watchFlight()
    self:watch("the player's ship", placeOf(self.playerShip))
    self:watchTurrets("its turret", self.playerShip, 1)
    self:watch("the wingman", placeOf(self.wingman), placeOf(self.playerShip))
    self:watch("the target", placeOf(self.target), placeOf(self.playerShip))
    self:watchShots()
    -- A star: only the camera's turn moves it.
    local f = self.forward
    self:watch("the camera's turn", function()
        local eye = CameraManager:getEye()
        return Position(eye.x + f.x * 1e7, eye.y + f.y * 1e7, eye.z + f.z * 1e7)
    end)
end

PHASES[2] = { name = "turning", seconds = 9, start = function(self)
    self.fire = true
    self:watchFlight()
end, update = function(self)
    -- From one side to the other, so the scene ahead stays in view.
    self.cursorX = math.cos(self.phaseTime * 1.6) * 0.5
end }

PHASES[3] = { name = "boost", seconds = 8, start = function(self)
    self.cursorX, self.fire = 0, false
end, update = function(self)
    self.boost = self.phaseTime % 1 < 0.5 and 1 or 0
end }

PHASES[4] = { name = "fight", seconds = 14, start = function(self)
    self.boost = 0
    self.thrust, self.fire, self.cursorX = 0, false, 0
    Nav.cancelAndRelease(self.wingOrder)
    self:place(self.quiet)
    local foe = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = self.boss, economy = false,
        position = self:off(-300, 40, 900) })
    local fighter = SpawnerSystem:spawnAgent({ kind = "Fighter", economy = false, position = self:off(200, 0, 500) })
    self:sendAhead(foe)
    toughen(fighter)
    Nav.order(fighter, Nav.Orders.Follow { target = foe, offset = Vec3d(60, 0, -300) })
    PlayerAim:pick(foe)
    self:watch("a fighter", placeOf(fighter))
    self:watchTurrets("its turret", fighter, 2)
    self:watch("its foe", placeOf(foe))
    self:watchTurrets("the foe's turret", foe, 2)
end }

PHASES[5] = { name = "docking", seconds = 45, start = function(self)
    PlayerAim:clearTarget()
    local station = self.station
    local body = bodyOf(station)
    local c, r = body:getPos(), body:getBoundingRadius()
    local f = self.forward
    local back = 2.5 * r
    self:place(Position(c.x - f.x * back, c.y - f.y * back, c.z - f.z * back))
    local hauler = SpawnerSystem:spawnAgent({ kind = "Hauler", economy = false,
        position = Position(c.x + self.right.x * r * 1.7, c.y + self.right.y * r * 1.7, c.z + self.right.z * r * 1.7) })
    if not DockingSystem:requestDock(hauler, station, true) then
        Log.Warn("SmoothMotionTest: %s takes no ship in", tostring(station))
    end
    self.over = function() return DockingSystem:phaseOf(hauler) == Enums.DockingPhase.Docked end
    self:watch("a ship gliding in", function()
        if DockingSystem:phaseOf(hauler) ~= Enums.DockingPhase.Entering then return nil end
        return bodyOf(hauler):getPos()
    end)
    for i = 1, 6 do
        self:watch("station drone " .. i, function()
            local drone = StationDroneSystem.drones[i]
            if not (drone and drone:isValid() and drone:get(RenderComponents.Render):isVisible()) then return nil end
            return bodyOf(drone):getPos()
        end)
    end
end }

PHASES[6] = { name = "debris", seconds = 9, start = function(self)
    self:place(self.quiet)
    local hull = self.target:get(RenderComponents.Render):getMeshes()[1]
    local radius, scale = bodyOf(self.target):getBoundingRadius(), bodyOf(self.target):getScale()
    for _, spot in ipairs({ { "near", 1500 }, { "far", 9000 } }) do
        local pose = DebrisFieldSystem.pose(self:off(-spot[2] * 0.3, 0, spot[2]), Quat.Identity(), scale, radius)
        -- Carried on at the speed the ship had.
        local v = self.right * units(300)
        pose.getVelocity = function() return v end
        local field = DebrisFieldSystem:breakUp(pose, hull.mesh, hull.material, 5)
        -- The first piece is the largest, which moves every frame.
        for i = 2, 3 do
            self:watch(string.format("%s debris, piece %d", spot[1], i), function()
                local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
                local body = data and bodyOf(data.chunks[i])
                return body and body:getPos()
            end)
        end
    end
end }

-- The game around it -----------------------------------------------------------------------------------

function SmoothMotionTest:onInit()
    self.trace, self.markOff, self.stageOff, self.stageDt = MotionTrace(), {}, {}, {}
    self.watched = {}
    self.random = RNG.Create(11)
    self:listenToHud()
    -- The flight's keys, as the test holds them.
    ShipActions.ThrustZ.get = function() return self.thrust or 0 end
    ShipActions.Boost.get = function() return self.boost or 0 end
    ShipActions.Fire.get = function() return self.fire and 1 or 0 end
    Game.onInit(self)
end

---Holds the frame until it has its length.
function SmoothMotionTest:eventLoop()
    if self.phase and not self.done then
        spinUntil((self.frameAt or 0) + self.random:getUniformRange(FRAME_MIN_S, FRAME_MAX_S))
        self.frameAt = Engine:getTime()
    end
    Game.eventLoop(self)
end

function SmoothMotionTest:onPreSim(data)
    if self.phase and not self.done then
        self.stageDt.PreSim = data:deltaTime()
        if self.cursorX then self.player.cursorX, self.player.cursorY = self.cursorX, 0 end
        spinUntil(Engine:getTime() + self.random:getUniformRange(0, PRESIM_MAX_S))
    end
    Game.onPreSim(self, data)
end

function SmoothMotionTest:onSim(data)
    self.stageDt.Sim = data:deltaTime()
    Game.onSim(self, data)
end

function SmoothMotionTest:onPostSim(data)
    self.stageDt.PostSim = data:deltaTime()
    Game.onPostSim(self, data)
end

function SmoothMotionTest:onPreRender(data)
    self.stageDt.PreRender = data:deltaTime()
    self.marks, self.labels = {}, {}
    Game.onPreRender(self, data)
end

function SmoothMotionTest:onRender(data)
    self.drawing = true
    Game.onRender(self, data)
    self.drawing = false
end

function SmoothMotionTest:begin()
    local body = bodyOf(self.playerShip)
    GameState.input.holdSpeed = false
    GameState.ui.lowFpsSlowdown = false
    toughen(self.playerShip)
    self.rotation = body:getRot()
    self.right, self.up, self.forward = self.rotation:getRight(), self.rotation:getUp(), self.rotation:getForward()
    local p = body:getPos()
    self.quiet = Position(p.x, p.y + units(3e6), p.z)
    for _, entry in ipairs(SpawnerSystem.stations) do
        if entry.entity:isValid() then self.station = self.station or entry.entity end
    end
    local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
    self.boss = boss
    self.player:setMode(Enums.CameraMode.Chase)
end

---Runs a part of a phase: one that breaks fails the test, and the other phases are still measured.
function SmoothMotionTest:try(what, part)
    local ok, err = xpcall(function() part(self) end, debug.traceback)
    if ok then return end
    self.broken = self.broken or {}
    local key = self.phase .. ", " .. what
    if not self.broken[key] then Log.Error("SmoothMotionTest: %s: %s", key, tostring(err)) end
    self.broken[key] = true
end

function SmoothMotionTest:next()
    self.phaseIndex = (self.phaseIndex or 0) + 1
    local phase = PHASES[self.phaseIndex]
    if not phase then return self:finish() end
    self.phase, self.phaseTime, self.watched, self.frameAt = phase.name, 0, {}, Engine:getTime()
    self.over, self.update = nil, phase.update
    Log.Info("SmoothMotionTest: %s", phase.name)
    self:try("starting", phase.start)
end

function SmoothMotionTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.done or not self.playerShip or (self.loadJob and not self.loadJob.done) then return end
    if not self.phase then
        self.warm = (self.warm or 0) + 1
        if self.warm < 90 then return end
        self:begin()
        return self:next()
    end
    self.phaseTime = self.phaseTime + self.stageDt.Sim
    local phase = PHASES[self.phaseIndex]
    if self.update then self:try("flying", self.update) end
    self:try("measuring", self.measure)
    if self.phaseTime > phase.seconds or (self.over and self.over()) then self:next() end
end

function SmoothMotionTest:finish()
    self.done = true
    self.trace:report(function(line) Log.Info("SMOOTH %s", line) end)
    for _, list in ipairs({ { self.markOff, "px off it" }, { self.stageOff, "ms" } }) do
        local names = {}
        for name in pairs(list[1]) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
            local median, p95, worst, n = MotionTrace.spread(list[1][name])
            Log.Info("SMOOTH %-44s %-10s median %9.4f  p95 %9.4f  worst %9.4f  (%d frames)", name, list[2],
                median, p95, worst, n)
        end
    end
    local held, failed = 0, 0
    for _ in pairs(self.broken or {}) do failed = failed + 1 end
    for name, limit in pairs(LIMITS) do
        local _, p95, _, n = self.trace:shake(name, "px")
        if n == 0 or p95 > limit then
            failed = failed + 1
            Log.Warn("SmoothMotionTest: FAILED: %s shakes %.3f px (at most %.3f), %d frames", name, p95, limit, n)
        else
            held = held + 1
        end
    end
    for name, limit in pairs(LABEL_LIMITS) do
        local _, _, worst, n = MotionTrace.spread(self.markOff[name] or {})
        if n == 0 or worst > limit then
            failed = failed + 1
            Log.Warn("SmoothMotionTest: FAILED: %s is %.3f px off its place (at most %.3f), %d frames", name, worst,
                limit, n)
        else
            held = held + 1
        end
    end
    Log.Info("SmoothMotionTest: %d limits held, %d failures", held, failed)
    self:quit((failed == 0 or REPORT_ONLY) and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SmoothMotionTest

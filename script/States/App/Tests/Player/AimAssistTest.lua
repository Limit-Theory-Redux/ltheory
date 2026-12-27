-- Aiming by hand in a running game (`PlayerAim`): starts the Galaxy scenario, moves a hostile ship
-- across the player's view and holds the flight's cursor where each phase says, with the trigger held.
--
-- Projectiles (an autocannon):
-- - Tab picks the ship nearest the reticle; its lead lies ahead of it along its motion, where the
--   intercept (`WeaponSystem:solveIntercept`) puts it.
-- - Assist off, cursor on the ship: the shots pass behind it (a stray shell of the spread at most).
-- - Assist off, cursor on the lead: they hit.
-- - Assist full, cursor on the ship: the assist pulls the guns to the lead, and they hit.
-- - With no target and the cursor on empty space, the trigger still fires, and the HUD's weapons
--   feed shows the trigger held and the capacitor drained.
-- Beams (a laser): the assist puts the beam on the ship (damage); fired at nothing, a beam is a
-- free beam reaching as far as the laser does.
-- Missiles (a swarm launcher): held in the seeker cone the lock completes; a locked missile homes on
-- the target, one fired without a lock flies straight.
-- Mining: the hand-fired laser turns toward the cursor, within its gimbal.
-- Into empty space, a fighter and a battleship at rest, flying and sliding: the guns fire parallel to the
-- cursor's line with the gun pip on it, how far their shots pass off it at 1.5, 4 and 8 km, and the shots fired
-- carry the ship's velocity (each against its gun's direction and the ship's velocity as it was fired).
--
--   LTHEORY_AIM_SHOTS   a folder: screenshots of each phase
local Scenarios = require('Config.Scenarios')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local ArmamentRecipes = require('Shared.Definitions.ArmamentRecipeDefs')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local PlayerMining = require('Modules.Player.Managers.PlayerMining')
local HudFeeds = require('Modules.UI.HudFeeds')
local WeaponSystem = require('Modules.Constructs.Systems.WeaponSystem')
local WeaponBattery = require('Modules.Constructs.Systems.WeaponBattery')
local ScreenProjection = require('Shared.Helpers.ScreenProjection')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local DormantShipSystem = require('Modules.Presence.Systems.DormantShipSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class AimAssistTest: LimitTheoryRedux
local AimAssistTest = Subclass("AimAssistTest", Game)

local SHOTS = os.getenv('LTHEORY_AIM_SHOTS')
local SETTLE_FRAMES = 120
local SETTLE_S = 1.0
local FIRE_S = 3.0
local LOCK_S = Config.game.playerAim.missile.lockS
-- How far off the ship the lead lies, in the ship's radii: far enough that a shot at the ship misses.
local LEAD_RADII = 6
-- The target's design.
local TARGET_SEED = 4242

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'AimAssistTest')

-- Every fighter (the player's too) carries one weapon per part of the test.
ArmamentRecipes.armFightersWith(Enums.Weapon.Type.Autocannon)

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 0.3
AimAssistTest.autostartScenario = scenario
AimAssistTest.autostartSeed = 7

function AimAssistTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function AimAssistTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("AimAssistTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("AimAssistTest: FAILED: " .. what, ...)
    end
    return ok
end

function AimAssistTest:finish()
    ArmamentRecipes.armFightersWith(nil)
    Log.Info("AimAssistTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function AimAssistTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("AimAssistTest: saved %s", path)
end

---True the first time it is asked about `key` (a frame's pause before a phase ends: its screenshot).
function AimAssistTest:firstTime(key)
    self.seen = self.seen or {}
    if self.seen[key] then return false end
    self.seen[key] = true
    return true
end

function AimAssistTest:snap(name)
    if SHOTS then self.shot = SHOTS .. "/aim-" .. name .. ".png" end
end

local function body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---The test's own target: a fighter of one design (its seed and name), an independent kept out of
---the economy, beside the player's ship. The same ship every run, whatever traffic the system has.
function AimAssistTest:ownTarget()
    local p = body(self.playerShip):getPos()
    local d = ScaleConfig:toGameUnits(500, "starSystem")
    return SpawnerSystem:spawnAgent({ kind = "Fighter", name = "Aim Target", seed = TARGET_SEED, economy = false,
        position = Position(p.x + d, p.y, p.z) })
end

---The target's damage taken so far (hull and shield), its health kept far from dying.
function AimAssistTest:damage()
    local health = self.target:get(CoreComponents.Health)
    local defense = self.target:get(ConstructComponents.Defense)
    local taken = self.hullFull - health:getCurrentHealth()
    if defense then taken = taken + (self.shieldFull - defense:getCurrentShield()) end
    return taken
end

---The player's battery in a line, to read when a check fails: the trigger, the shots, each mount's
---solution, readiness and cooldown, and the capacitor's charge.
function AimAssistTest:describeBattery()
    local battery = PlayerArmament.battery
    if not battery then return "no battery" end
    local parts = {}
    for _, mount in ipairs(battery.turrets) do
        local c = mount.component
        -- How far the barrel points from where it was asked to (degrees).
        local tracking = battery.trackingByMount and battery.trackingByMount[mount.mountId]
        local off = -1
        if tracking and tracking.aimPoint and tracking.solution and tracking.solution.fireDirection then
            local s, a, f = tracking.sourcePosition, tracking.aimPoint, tracking.solution.fireDirection
            local dx, dy, dz = a.x - s.x, a.y - s.y, a.z - s.z
            local l = math.sqrt(dx * dx + dy * dy + dz * dz)
            off = math.deg(math.acos(Math.Clamp((dx * f.x + dy * f.y + dz * f.z) / l, -1, 1)))
        end
        -- How far its line passes the target's centre (metres).
        local miss = -1
        if tracking and tracking.solution and tracking.solution.fireDirection and self.target then
            local o, f, c2 = tracking.sourcePosition, tracking.solution.fireDirection, body(self.target):getPos()
            local cx, cy, cz = c2.x - o.x, c2.y - o.y, c2.z - o.z
            local along = cx * f.x + cy * f.y + cz * f.z
            miss = math.sqrt(math.max(0, cx * cx + cy * cy + cz * cz - along * along))
                / ScaleConfig:toGameUnits(1, "starSystem")
        end
        -- Where it was asked to point against the HUD's lead and against its own lead (metres): the
        -- assist's pull short of its lead, or its lead apart from the HUD's.
        local toHud, toOwn = -1, -1
        local hud = PlayerAim.feed and PlayerAim.feed.lead
        if tracking and tracking.aimPoint and self.target then
            local a, m = tracking.aimPoint, 1 / ScaleConfig:toGameUnits(1, "starSystem")
            if hud then
                local tp = body(self.target):getPos()
                toHud = math.sqrt((a.x - tp.x - hud.offset.x) ^ 2 + (a.y - tp.y - hud.offset.y) ^ 2
                    + (a.z - tp.z - hud.offset.z) ^ 2) * m
            end
            local own = tracking.targetPoint
            if own then toOwn = math.sqrt((a.x - own.x) ^ 2 + (a.y - own.y) ^ 2 + (a.z - own.z) ^ 2) * m end
        end
        parts[#parts + 1] = string.format(
            "%s: solution %s ready %s range %s sight %s fire %s cooldown %.2f off %.2f° yaw %.1f pitch %.1f"
            .. " miss %.0f m; aim to HUD lead %.0f m, to its own lead %.0f m",
            tostring(mount.mountId), tostring(c.fireSolution ~= nil), tostring(c.ready), tostring(c.inRange),
            tostring(c.hasLineOfSight), tostring(battery.readyByMount and battery.readyByMount[mount.mountId]),
            c.cooldown or -1, off, math.deg(c.yaw or 0), math.deg(c.pitch or 0), miss, toHud, toOwn)
    end
    if self.target then
        local m = 1 / ScaleConfig:toGameUnits(1, "starSystem")
        parts[#parts + 1] = string.format("target bounds %.0f m, hit radius %.0f m",
            body(self.target):getBoundingRadius() * m, self.target:get(PhysicsComponents.RigidBody):getRadius() * m)
    end
    local cap = battery:getCapacitorSummary()
    local control = battery.control
    return string.format("trigger %s held %s mode %s sequence %d gap %.2f, %d beams, %d shots, target %s, "
        .. "capacitor %.2f/%.2f laser %s plasma %s; %s",
        tostring(battery.manualTrigger), tostring(control.triggerHeld), tostring(control.mode), #control.sequence,
        control.interShotGap or -1, #battery.beams, #battery.projectiles,
        tostring(PlayerAim.feed and PlayerAim.feed.target and PlayerAim.feed.target.id), cap.charge, cap.maxCharge,
        cap.laser and string.format("%.2f", cap.laser.charge) or "none",
        cap.plasma and string.format("%.2f", cap.plasma.charge) or "none", table.concat(parts, "; "))
end

---Where the target lies in the camera's frame, and the ship's nose against the view, in a line.
function AimAssistTest:describeView()
    local eye, f, r, u = CameraManager:getEye(), CameraManager:getForward(), CameraManager:getRight(),
        CameraManager:getUp()
    local p = body(self.target):getPos()
    local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
    local nose = body(self.playerShip):getRot():getForward()
    local m = 1 / ScaleConfig:toGameUnits(1, "starSystem")
    local feed = PlayerAim.feed or {}
    local state = PlayerAim.state or {}
    local battery = PlayerArmament.battery
    local aim = battery and battery.manualAim
    local sb = state.target and state.target.body
    local bodyOff = sb and sb:getPos():distance(p) * m or -1
    return string.format("state target %s body off %.0f m track %s weight %.2f, battery aim %s same %s; "
        .. "assist %.2f cone %.2f°; target ahead %.0f m right %.0f m up %.0f m; nose·view %.3f; cursor %.3f, %.3f",
        tostring(state.target and state.target.id), bodyOff, tostring(state.track ~= nil),
        state.weightOf and state.weightOf("beam", p) or -1, tostring(aim ~= nil), tostring(aim == state),
        feed.strength or -1, math.deg(feed.cone or 0),
        (dx * f.x + dy * f.y + dz * f.z) * m, (dx * r.x + dy * r.y + dz * r.z) * m,
        (dx * u.x + dy * u.y + dz * u.z) * m, nose.x * f.x + nose.y * f.y + nose.z * f.z,
        self.player.cursorX or 0, self.player.cursorY or 0)
end

---Notes each shot's nearest pass by the target's centre so far: along the segment it flew since
---the last frame (a shell crosses a kilometre in a slow frame).
function AimAssistTest:trackMisses()
    local c = body(self.target):getPos()
    self.lastAt = self.lastAt or {}
    for _, shot in ipairs(PlayerArmament.battery.projectiles) do
        -- A copy: the shot's own `pos` moves with it.
        local p = shot.pos
        local at = p and Position(p.x, p.y, p.z)
        if at then
            local from = self.lastAt[shot] or at
            local sx, sy, sz = at.x - from.x, at.y - from.y, at.z - from.z
            local cx, cy, cz = c.x - from.x, c.y - from.y, c.z - from.z
            local l2 = sx * sx + sy * sy + sz * sz
            local t = l2 > 0 and Math.Clamp((cx * sx + cy * sy + cz * sz) / l2, 0, 1) or 0
            local d = math.sqrt((sx * t - cx) ^ 2 + (sy * t - cy) ^ 2 + (sz * t - cz) ^ 2)
            if not self.nearest[shot] or d < self.nearest[shot] then self.nearest[shot] = d end
            self.lastAt[shot] = Position(at.x, at.y, at.z)
        end
    end
end

---The shots' nearest passes (best and median) against the target's hit radius, in metres.
function AimAssistTest:missReport()
    local list = {}
    for _, d in pairs(self.nearest or {}) do list[#list + 1] = d end
    if #list == 0 then return "no shots seen" end
    table.sort(list)
    local m = 1 / ScaleConfig:toGameUnits(1, "starSystem")
    local radius = self.target:get(PhysicsComponents.RigidBody):getRadius() or 0
    return string.format("%d shots passed %.0f m best, %.0f m median; hit radius %.0f m", #list, list[1] * m,
        list[math.ceil(#list / 2)] * m, radius * m)
end

function AimAssistTest:resetDamage()
    local health = self.target:get(CoreComponents.Health)
    health:setMaxHealth(1e9)
    health:setCurrentHealth(1e9)
    self.hullFull = 1e9
    local defense = self.target:get(ConstructComponents.Defense)
    self.shieldFull = defense and defense:getCurrentShield() or 0
end

---Lays out the crossing: the target `distance` ahead of the player's ship (where the camera looks), moving
---sideways at the speed that puts the main weapon's lead `LEAD_RADII` of its radii off it.
function AimAssistTest:layOut(weaponSpeed, distance)
    local rb = body(self.playerShip)
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    -- Along the view (a new ship spawns turned its own way until the physics places it).
    local p = rb:getPos()
    local f, r = CameraManager:getForward(), CameraManager:getRight()
    local radius = body(self.target):getBoundingRadius()
    local speed = weaponSpeed > 0 and LEAD_RADII * radius * weaponSpeed / distance or 0
    self.path = {
        start = Position(p.x + f.x * distance, p.y + f.y * distance, p.z + f.z * distance),
        velocity = Vec3f(r.x * speed, r.y * speed, r.z * speed), t = 0,
    }
    -- The cone takes in the lead with room to spare.
    local leadAngle = weaponSpeed > 0 and speed / weaponSpeed or 0
    GameState.input.aimAssistCone = Math.Clamp(math.deg(leadAngle) * 2.5 + 1, Config.game.playerAim.coneMinDeg,
        Config.game.playerAim.coneMaxDeg)
    self.crossSpeed = speed
end

---Parks the target 2 km behind the camera, still: away from the cursor, near enough that it stays
---awake (`DormantShipSystem` puts far ships to sleep, no longer targets).
function AimAssistTest:parkTarget()
    local p, f = body(self.playerShip):getPos(), CameraManager:getForward()
    local d = ScaleConfig:toGameUnits(2000, "starSystem")
    self.path = { start = Position(p.x - f.x * d, p.y - f.y * d, p.z - f.z * d), velocity = Vec3f(0, 0, 0), t = 0 }
    self:moveTarget(0)
end

---Moves the target along its path by `dt`, at its velocity.
function AimAssistTest:moveTarget(dt)
    local path = self.path
    if not path then return end
    path.t = path.t + dt
    local v = path.velocity
    local rb = body(self.target)
    rb:setPos(Position(path.start.x + v.x * path.t, path.start.y + v.y * path.t, path.start.z + v.z * path.t))
    rb:setVelocity(v, Vec3f(0, 0, 0))
end

---Puts the flight's cursor on a world point (nil: the screen's middle offset by `dx`, `dy` shares).
function AimAssistTest:cursorOn(pos, dx, dy)
    local player = self.player
    if not pos then
        player.cursorX, player.cursorY = dx or 0, dy or 0
        return
    end
    local px, py = ScreenProjection.toScreen(ScreenProjection.active(self.projector), pos)
    if not px then return end
    local hw, hh = Window:width() / 2, Window:height() / 2
    player.cursorX, player.cursorY = Math.Clamp((px - hw) / hw, -1, 1), Math.Clamp((py - hh) / hh, -1, 1)
end

-- The phases, in order: each { name, start(self), layout(self), frame(self, dt, age), done(self, age) -> bool }.
-- A phase with a layout (one that changed the ship) waits `SETTLE_S` for the new ship and the camera
-- to come to rest first, then lays out, and its clock starts.
local PHASES = {}
local function phase(def) PHASES[#PHASES + 1] = def end

-- Projectiles ---------------------------------------------------------------------------------------

phase {
    name = "pick",
    start = function(self)
        local battery = PlayerArmament.battery
        self:check(battery and #battery.turrets > 0, "the player's ship is armed (%d turrets)",
            battery and #battery.turrets or 0)
        local weapon = WeaponSystem:resolveWeapon(battery.turrets[1].component)
        self.weapon = weapon
        self:check(PlayerAim.kindOf(weapon) == "projectile", "the autocannon fires projectiles (%.0f u/s, range %.0f)",
            weapon.effect.speed, weapon.range)
        -- Open space, above the system's plane, rocks and rings (the camera follows while it settles).
        local rb = body(self.playerShip)
        local p = rb:getPos()
        rb:setPos(Position(p.x, p.y + ScaleConfig:toGameUnits(200000, "starSystem"), p.z))
    end,
    layout = function(self)
        local weapon = self.weapon
        self.target = self:ownTarget()
        -- Awake: a ship far from the camera sleeps and is no target; by the camera from now on, it stays.
        DormantShipSystem:wake(self.target)
        -- Without its pilot: the test moves it (a ship's controls fly it off, its drive away).
        self.target:remove(ConstructComponents.ControlInput)
        local drive = self.target:get(ConstructComponents.TravelDrive)
        if drive then drive:setState("idle") drive:setCurrentMult(1.0) end
        self.target:get(ConstructComponents.Targetable):setTeam("aim:target")
        self:resetDamage()
        -- Close in: farther than a few km the autocannon's spread is wider than a fighter.
        self:layOut(weapon.effect.speed, weapon.range * 0.1)
        self:moveTarget(0)
        GameState.input.aimAssist = 0
    end,
    frame = function(self) self:cursorOn(body(self.target):getPos()) end,
    done = function(self, age)
        if age < 1.0 then return false end
        PlayerAim:targetNearestReticle(self.playerShip)
        local ray = PlayerAim.ray
        local p = body(self.target):getPos()
        local angle = -1
        if ray then
            local dx, dy, dz = p.x - ray.origin.x, p.y - ray.origin.y, p.z - ray.origin.z
            local l = math.sqrt(dx * dx + dy * dy + dz * dz)
            angle = math.deg(math.acos(Math.Clamp((dx * ray.dir.x + dy * ray.dir.y + dz * ray.dir.z) / l, -1, 1)))
        end
        local picked = PlayerAim:getPicked()
        self:check(picked ~= nil and picked.id == self.target.id,
            "Tab picks the ship nearest the reticle (picked %s, target %s, %.2f° off the ray, %.3g away)",
            tostring(picked and picked.id), tostring(self.target.id), angle,
            p:distance(body(self.playerShip):getPos()))
        return true
    end,
}

phase {
    name = "lead",
    frame = function(self) self:cursorOn(body(self.target):getPos()) end,
    done = function(self, age)
        if age < 1.5 then return false end
        local feed = PlayerAim.feed
        local lead = feed and feed.lead
        if not self:check(lead ~= nil, "the target has a lead") then return true end
        -- The intercept from the ship's place, on the target's straight path.
        local shipRb = body(self.playerShip)
        local rb = body(self.target)
        local exact = WeaponSystem:solveIntercept(shipRb:getPos(), shipRb:getVelocity(), rb:getPos(),
            self.path.velocity, self.weapon.effect.speed)
        -- The feed's lead is a frame old, so its offset from the target is compared, not its place.
        local tp = rb:getPos()
        local miss = math.huge
        if exact then
            local e = exact.position
            local o = lead.offset
            miss = math.sqrt((e.x - tp.x - o.x) ^ 2 + (e.y - tp.y - o.y) ^ 2 + (e.z - tp.z - o.z) ^ 2)
        end
        local offset = math.sqrt(lead.offset.x ^ 2 + lead.offset.y ^ 2 + lead.offset.z ^ 2)
        self:check(miss < 0.25 * offset, "the lead is where the intercept puts it (off by %.3g of %.3g)", miss, offset)
        local v = self.path.velocity
        local dx, dy, dz = lead.offset.x, lead.offset.y, lead.offset.z
        self:check(dx * v.x + dy * v.y + dz * v.z > 0, "the lead lies ahead of the ship along its motion")
        local state = PlayerAim.state
        self:check(state.depth < 1e8 and PlayerAim.carryShare == 1,
            "on the target's own hull a shot takes all of the ship's velocity, as its lead does (%.2f)",
            PlayerAim.carryShare or -1)
        self:snap("lead")
        return true
    end,
}

local function firing(name, assist, aimAtLead, expectHits)
    phase {
        name = name,
        start = function(self)
            GameState.input.aimAssist = assist
            -- The crossing again, from before the view's middle to past it: carried on from the
            -- phases before, the target would be far off the side of the view, the cursor held at
            -- its edge, short of the ship and the lead.
            self.path.t = -FIRE_S * 0.5
            self:moveTarget(0)
            self.fire = true
            self.damageBefore = self:damage()
            self.shotsSeen = 0
            self.nearest = {}
        end,
        frame = function(self)
            -- The lead, a frame old, carried to where the target is now.
            local lead = PlayerAim.feed and PlayerAim.feed.lead
            local p = body(self.target):getPos()
            if aimAtLead and lead then p = Position(p.x + lead.offset.x, p.y + lead.offset.y, p.z + lead.offset.z) end
            self:cursorOn(p)
            self.shotsSeen = math.max(self.shotsSeen, #PlayerArmament.battery.projectiles)
            self:trackMisses()
        end,
        done = function(self, age)
            if age < FIRE_S then return false end
            if self:firstTime(name) then self:snap(name) return false end
            self.fire = false
            local taken = self:damage() - self.damageBefore
            self:check(self.shotsSeen > 0, "%s: the trigger fires (%d shots in flight at most; %s)", name,
                self.shotsSeen, self:describeBattery())
            -- Aimed at the ship, a stray shell of the spread may still land: the lead must do far better.
            self.taken = self.taken or {}
            self.taken[name] = taken
            local missed = self.taken["off-at-ship"] or 0
            if expectHits then
                self:check(taken > 0 and taken >= 2 * missed,
                    "%s: the shots hit (%.1f damage, %.1f aimed at the ship; %s)", name, taken, missed,
                    self:missReport())
            else
                self:check(taken <= 2 * self.weapon.damage, "%s: the shots pass behind (%.1f damage; %s)", name, taken,
                    self:missReport())
            end
            return true
        end,
    }
end
firing("off-at-ship", 0, false, false)
firing("off-at-lead", 0, true, true)
firing("full-at-ship", 1, false, true)

phase {
    name = "free-fire",
    start = function(self)
        PlayerAim:clearTarget()
        GameState.input.aimAssist = 0
        self:parkTarget()
        self.fire, self.shotsSeen = true, 0
        self.lowestCharge, self.feedFiring = 1, false
    end,
    frame = function(self)
        self:cursorOn(nil, 0.35, -0.3)
        self.shotsSeen = math.max(self.shotsSeen, #PlayerArmament.battery.projectiles)
        local weapons, aim = HudFeeds.weapons, HudFeeds.aim
        if weapons then self.lowestCharge = math.min(self.lowestCharge, weapons.charge) end
        self.feedFiring = self.feedFiring or (aim ~= nil and aim.firing and aim.armed)
    end,
    done = function(self, age)
        if age < 1.5 then return false end
        self.fire = false
        self:check(PlayerAim.feed.target == nil, "with nothing near the cursor there is no target")
        self:check(self.shotsSeen > 0, "the trigger fires at nothing (%d shots)", self.shotsSeen)
        self:check(HudFeeds.weapons ~= nil and self.feedFiring and self.lowestCharge < 1,
            "the HUD feeds: the aim feed firing, the weapons feed's capacitor drained (to %.3f)", self.lowestCharge)
        self:snap("free-fire")
        return true
    end,
}

-- Beams ---------------------------------------------------------------------------------------------

local function rearm(self, weaponId)
    ArmamentRecipes.armFightersWith(weaponId)
    -- The new ship faces as the old one did, as the camera does.
    local rot = body(self.playerShip):getRot()
    self:replacePlayerShip(Enums.ShipType.Fighter, self.playerShipHull, self.autostartSeed)
    body(self.playerShip):setRot(rot)
    -- Every beam the new battery fires, as it fires (a laser's lasts less than a slow frame).
    local battery = PlayerArmament.battery
    local spawnBeam = battery.spawnBeam
    self.beamsFired = {}
    battery.spawnBeam = function(state, ...)
        spawnBeam(state, ...)
        self.beamsFired[#self.beamsFired + 1] = state.beams[#state.beams]
    end
end

phase {
    name = "beam",
    start = function(self)
        rearm(self, Enums.Weapon.Type.Laser)
        local battery = PlayerArmament.battery
        self.weapon = battery and WeaponSystem:resolveWeapon(battery.turrets[1].component)
        self:check(self.weapon and PlayerAim.kindOf(self.weapon) == "beam", "the laser is a beam")
    end,
    layout = function(self)
        self:layOut(0, self.weapon.range * 0.5)
        self.path.velocity = Vec3f(0, 0, 0)
        self:moveTarget(0)
        GameState.input.aimAssist = 1
        self.beamsFired = {}
        self:resetDamage()
        self.damageBefore = self:damage()
        self.fire = false
    end,
    frame = function(self, dt, age)
        -- A little off the ship, within the cone: the assist puts the beam on it.
        local p = body(self.target):getPos()
        local r = body(self.target):getBoundingRadius()
        local right = CameraManager:getRight()
        self:cursorOn(Position(p.x + right.x * r * 1.5, p.y + right.y * r * 1.5, p.z + right.z * r * 1.5))
        self.fire = age > 0.5
    end,
    done = function(self, age)
        if age < 0.5 + FIRE_S then return false end
        if self:firstTime("beam") then
            self:snap("beam")
            self.beamProbe = self:describeBattery() .. "; " .. self:describeView()
            return false
        end
        self.fire = false
        local onTarget = 0
        for _, beam in ipairs(self.beamsFired) do if not beam.free then onTarget = onTarget + 1 end end
        self:check(self:damage() - self.damageBefore > 0,
            "the assisted beam burns the target (%.1f damage, %d of %d beams on it; %s)",
            self:damage() - self.damageBefore, onTarget, #self.beamsFired, self.beamProbe or "")
        return true
    end,
}

phase {
    name = "free-beam",
    start = function(self)
        GameState.input.aimAssist = 0
        self:parkTarget()
        self:moveTarget(0)
        self.fire = true
        self.beamsFired = {}
    end,
    frame = function(self) self:cursorOn(nil, -0.3, 0.2) end,
    done = function(self, age)
        if age < 2 then return false end
        self.fire = false
        local free, reach = 0, true
        for _, beam in ipairs(self.beamsFired) do
            if beam.free then
                free = free + 1
                reach = reach and math.abs(beam.freeReach - self.weapon.range) < 1e-9
            end
        end
        self:check(#self.beamsFired > 0 and free == #self.beamsFired,
            "beams fired at nothing are free beams (%d of %d; %s)", free, #self.beamsFired, self:describeBattery())
        self:check(free > 0 and reach, "a free beam reaches as far as the laser does")
        return true
    end,
}

-- Missiles ------------------------------------------------------------------------------------------

phase {
    name = "lock",
    start = function(self)
        rearm(self, Enums.Weapon.Type.SwarmLauncher)
        local battery = PlayerArmament.battery
        self.weapon = battery and #battery.turrets > 0 and WeaponSystem:resolveWeapon(battery.turrets[1].component)
        self:check(self.weapon and PlayerAim.kindOf(self.weapon) == "missile", "the swarm launcher fires missiles")
    end,
    layout = function(self)
        self:layOut(0, self.weapon.range * 0.5)
        self.path.velocity = Vec3f(0, 0, 0)
        self:moveTarget(0)
        GameState.input.aimAssist = 0.5
        self.fire = false
    end,
    frame = function(self) self:cursorOn(body(self.target):getPos()) end,
    done = function(self, age)
        if age < 0.3 then return false end
        if not self.lockPicked then
            self.lockPicked = true
            PlayerAim:targetNearestReticle(self.playerShip)
        end
        local lock = PlayerAim.feed and PlayerAim.feed.lock
        if lock and lock.locked then
            self:check(age >= LOCK_S * 0.9, "the lock takes its time (%.2f s)", age)
            self:snap("locked")
            return true
        end
        if age > LOCK_S + 2 then
            local picked = PlayerAim:getPicked()
            self:check(false, "the lock completes (progress %.2f, picked %s, target %s; %s)",
                lock and lock.progress or -1, tostring(picked and picked.id), tostring(self.target.id),
                self:describeView())
            return true
        end
        return false
    end,
}

phase {
    name = "locked-fire",
    start = function(self) self.fire, self.homing = true, 0 end,
    frame = function(self)
        self:cursorOn(body(self.target):getPos())
        for _, shot in ipairs(PlayerArmament.battery.projectiles) do
            if shot.component.targetBody then self.homing = self.homing + 1 end
        end
    end,
    done = function(self, age)
        if age < 1.5 then return false end
        self.fire = false
        self:check(self.homing > 0, "a locked missile homes on the target")
        return true
    end,
}

phase {
    name = "dumb-fire",
    start = function(self)
        PlayerAim:clearTarget()
        GameState.input.aimAssist = 0
        for _, shot in ipairs(PlayerArmament.battery.projectiles) do shot.counted = true end
        self.fire, self.homing, self.fired = true, 0, 0
    end,
    frame = function(self)
        self:cursorOn(nil, 0.4, 0.3)
        for _, shot in ipairs(PlayerArmament.battery.projectiles) do
            if not shot.counted then
                shot.counted = true
                self.fired = self.fired + 1
                if shot.component.targetBody then self.homing = self.homing + 1 end
            end
        end
    end,
    done = function(self, age)
        if age < 1.5 then return false end
        self.fire = false
        self:check(self.fired > 0 and self.homing == 0, "without a lock missiles fly straight (%d fired, %d homing)",
            self.fired, self.homing)
        return true
    end,
}

-- Mining --------------------------------------------------------------------------------------------

phase {
    name = "mining",
    start = function(self)
        PlayerMining:toggle(self.playerShip)
        self:check(self.playerShip:get(Economy.Mining) ~= nil, "the mining laser turns on")
    end,
    frame = function(self) self:cursorOn(nil, 0.2, 0) end,
    done = function(self, age)
        if age < 0.5 then return false end
        local mining = self.playerShip:get(Economy.Mining)
        local dir = mining and mining.aimDirection
        local nose = body(self.playerShip):getRot():getForward()
        local angle = dir and math.deg(math.acos(Math.Clamp(dir.x * nose.x + dir.y * nose.y + dir.z * nose.z, -1, 1)))
        self:check(angle and angle > 1 and angle <= Config.game.playerAim.mining.gimbalDeg + 0.01,
            "the mining laser turns toward the cursor within its gimbal (%.1f°)", angle or -1)
        PlayerMining:toggle(self.playerShip)
        return true
    end,
}

-- Into empty space -----------------------------------------------------------------------------------

-- The ship's velocity in its own axes (ahead, right), metres a second.
local MOTIONS = { { "at rest", 0, 0 }, { "flying", 200, 0 }, { "sliding", 0, 150 } }
local MOTION_S = 1.5

---How far a shot's velocity `v` is from `s` along `f` with the ship's `ship` on top.
local function carryOff(v, f, s, ship)
    return math.sqrt((v.x - f.x * s - ship.x) ^ 2 + (v.y - f.y * s - ship.y) ^ 2 + (v.z - f.z * s - ship.z) ^ 2)
end

---Notes each shot the player's guns fire as it is fired: its gun's direction then, the velocity the ship was given
---that frame (`givenVelocity`) and the share of it the shots took.
function AimAssistTest:watchShots()
    local spawn = WeaponBattery.spawnProjectile
    WeaponBattery.spawnProjectile = function(battery, mount, solution, weapon, shotSerial)
        spawn(battery, mount, solution, weapon, shotSerial)
        local shot = battery.projectiles[#battery.projectiles]
        local f = solution.fireDirection
        if battery ~= PlayerArmament.battery or not f or not shot or shot.shotSerial ~= shotSerial then return end
        local rb = body(self.playerShip):getVelocity()
        local given, v, speed = self.givenVelocity, shot.component.velocity, weapon.effect.speed
        self.lastShot = {
            serial = shotSerial, mountId = mount.mountId, speed = speed, frame = self.frames,
            direction = Vec3f(f.x, f.y, f.z), velocity = Vec3f(v.x, v.y, v.z), off = carryOff(v, f, speed, given),
            share = PlayerAim.carryShare or 1,
            slowed = math.sqrt((rb.x - given.x) ^ 2 + (rb.y - given.y) ^ 2 + (rb.z - given.z) ^ 2),
        }
        local seen = self.motionSeen
        if seen then
            seen.shots, seen.off = seen.shots + 1, math.max(seen.off, self.lastShot.off)
            seen.share = math.min(seen.share, self.lastShot.share)
            seen.slowed = math.max(seen.slowed, self.lastShot.slowed)
        end
    end
end

---Follows how far the last shot is from what its gun's aim has become since (each frame of a motion).
function AimAssistTest:followShot()
    local shot, seen, battery = self.lastShot, self.motionSeen, PlayerArmament.battery
    local tracking = shot and seen and shot.serial > self.motionShot and battery.trackingByMount
        and battery.trackingByMount[shot.mountId]
    local f = tracking and tracking.solution and tracking.solution.fireDirection
    if not f then return end
    local off = carryOff(shot.velocity, f, shot.speed, self.shipVelocity)
    if off > seen.later then seen.later, seen.laterFrames = off, self.frames - shot.frame end
end

---The angle, in degrees, between the cursor's line `u` and a shot where it is `d` from the eye: it starts `r` off
---the eye and moves by `w` a second against it.
local function offLine(r, w, u, d)
    local a = w.x * w.x + w.y * w.y + w.z * w.z
    local b = r.x * w.x + r.y * w.y + r.z * w.z
    local c = r.x * r.x + r.y * r.y + r.z * r.z - d * d
    local t = (-b + math.sqrt(b * b - a * c)) / a
    local along = (r.x + w.x * t) * u.x + (r.y + w.y * t) * u.y + (r.z + w.z * t) * u.z
    return math.deg(math.acos(Math.Clamp(along / d, -1, 1)))
end

---Gives the ship the motion `self.motion` of `MOTIONS`, held from now on.
function AimAssistTest:setMotion(age)
    local _, ahead, right = unpack(MOTIONS[self.motion])
    local rot = self.heldRot or body(self.playerShip):getRot()
    local f, r = rot:getForward(), rot:getRight()
    ahead, right = ScaleConfig:toGameUnits(ahead, "starSystem"), ScaleConfig:toGameUnits(right, "starSystem")
    -- A shot fired before the motion began took the motion before's velocity.
    local shots = PlayerArmament.battery.projectiles
    self.motionShot = shots[#shots] and shots[#shots].shotSerial or 0
    self.shipVelocity = Vec3f(f.x * ahead + r.x * right, f.y * ahead + r.y * right, f.z * ahead + r.z * right)
    self.motionAt = age
    self.motionSeen = { shots = 0, off = 0, share = 1, slowed = 0, later = 0, laterFrames = 0 }
end

---Checks that the guns fire parallel to the cursor's line with the pip on it, logs how far the worst gun's shots
---pass off that line, and checks that a shot fired carries the ship's velocity.
function AimAssistTest:measureMiss(kind)
    local state, battery = PlayerAim.state, PlayerArmament.battery
    local motion, velocity = MOTIONS[self.motion][1], self.shipVelocity
    local eye, u = CameraManager:getEye(), state.dir
    local function degrees(x, y, z)
        local l = math.sqrt(x * x + y * y + z * z)
        return math.deg(math.acos(Math.Clamp((x * u.x + y * u.y + z * u.z) / l, -1, 1)))
    end
    local out, apart, guns = {}, 0, 0
    for _, km in ipairs({ 1.5, 4, 8 }) do
        local d = ScaleConfig:toGameUnits(km * 1000, "starSystem")
        local worst = 0
        guns = 0
        for _, mount in ipairs(battery.turrets) do
            local tracking = battery.trackingByMount and battery.trackingByMount[mount.mountId]
            if tracking and mount.component.ready then
                local m, f = tracking.sourcePosition, tracking.solution.fireDirection
                local carry = tracking.solution.carry or Vec3f(0, 0, 0)
                local s = tracking.weapon.effect.speed
                local r = Vec3f(m.x - eye.x, m.y - eye.y, m.z - eye.z)
                local w = Vec3f(f.x * s + carry.x - velocity.x, f.y * s + carry.y - velocity.y,
                    f.z * s + carry.z - velocity.z)
                worst = math.max(worst, offLine(r, w, u, d))
                apart = math.max(apart, degrees(f.x, f.y, f.z))
                guns = guns + 1
            end
        end
        out[#out + 1] = string.format("%g km %.2f°", km, worst)
    end
    self:check(guns > 0 and apart < 0.1, "%s %s: its guns fire parallel to the cursor's line (%d, %.3f° off)", kind,
        motion, guns, apart)
    local pip = battery.gunPoint
    local beside = pip and degrees(pip.x - eye.x, pip.y - eye.y, pip.z - eye.z)
    self:check(beside and beside < 0.1, "%s %s: the gun pip is on the cursor (%.3f° off)", kind, motion, beside or -1)
    local shot = self.lastShot
    local fired = shot ~= nil and shot.serial > self.motionShot
    self:check(fired and shot.off < 0.001 * shot.speed, "%s %s: a shot fired carries the ship's velocity "
        .. "(%.4f u/s off)", kind, motion, fired and shot.off or -1)
    local seen = self.motionSeen
    Log.Info("AimAssistTest: %s %s: %d shots, %.4f u/s off at most as fired (at least %.3f of the ship's velocity "
        .. "taken, the ship %.4f u/s from it by then); against the aim since, %.4f u/s off at most (%d frames later)",
        kind, motion, seen.shots, seen.off, seen.share, seen.slowed, seen.later, seen.laterFrames)
    Log.Info("AimAssistTest: %s %s, shots off the cursor's line: %s", kind, motion, table.concat(out, ", "))
end

---A phase of the ship `kind` in each of its motions, the cursor in empty space and the trigger held.
local function intoEmptySpace(kind, swap)
    local def = {
        name = "empty-space-" .. kind,
        frame = function(self)
            self:cursorOn(nil, 0.25, 0.1)
            self:followShot()
        end,
        done = function(self, age)
            if age - self.motionAt < MOTION_S then return false end
            self:measureMiss(kind)
            self.motion = self.motion + 1
            if MOTIONS[self.motion] then
                self:setMotion(age)
                return false
            end
            self.shipVelocity, self.fire = nil, false
            return true
        end,
    }
    local function begin(self)
        PlayerAim:clearTarget()
        GameState.input.aimAssist = 0
        self:parkTarget()
        self.motion, self.fire = 1, true
        self:setMotion(0)
    end
    if swap then
        def.start, def.layout = swap, begin
    else
        def.start = begin
    end
    phase(def)
end

-- The guns again: the phases before this one armed the ship with other weapons.
intoEmptySpace("fighter", function(self) rearm(self, Enums.Weapon.Type.Autocannon) end)
intoEmptySpace("battleship", function(self)
    local HullStyles = require('Shared.Definitions.HullStyleDefs')
    local generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Battleship")
    local create = self.createPlayerShip
    self.createPlayerShip = function(game, position, shipType, hullIdx, seed)
        create(game, position, shipType, hullIdx, seed, generation)
    end
    self:replacePlayerShip(Enums.ShipType.Fighter, 1, TARGET_SEED)
    self.createPlayerShip = nil
end)

---Starts a phase: its clock starts once it has set up (a new ship takes seconds to build).
function AimAssistTest:beginPhase(nextPhase)
    Log.Info("AimAssistTest: phase %s", nextPhase.name)
    if nextPhase.start then nextPhase.start(self) end
    self.phaseAt = Engine:getTime()
    self.heldRot = nil
    self.settling = nextPhase.layout ~= nil
end

function AimAssistTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    self.projector = self.projector or {}
    if not self.fireHooked then
        self.fireHooked = true
        -- The fire key, as the game reads it each frame (`PlayerController:fireHeld`).
        self.player.fireHeld = function() return self.fire == true end
        self:watchShots()
    end
    local now = Engine:getTime()
    -- The frame's own step, the one the aim's track of the target samples by.
    local dt = data:deltaTime()
    self.phaseIndex = self.phaseIndex or 0
    local current = PHASES[self.phaseIndex]
    if not current then
        self.phaseIndex = self.phaseIndex + 1
        current = PHASES[self.phaseIndex]
        if not current then return self:finish() end
        self:beginPhase(current)
    end
    if self.target and self.target:isValid() then self:moveTarget(dt) end
    -- The player's ship holds still (or moves as a phase says), turned as the phase found it: the test moves its
    -- cursor, which in flight would steer the ship too.
    local rb = body(self.playerShip)
    self.heldRot = self.heldRot or rb:getRot()
    rb:setRot(self.heldRot)
    self.givenVelocity = self.shipVelocity or Vec3f(0, 0, 0)
    rb:setVelocity(self.givenVelocity, Vec3f(0, 0, 0))
    if self.settling then
        self.player.cursorX, self.player.cursorY = 0, 0
        if now - self.phaseAt < SETTLE_S then return end
        self.settling = false
        current.layout(self)
        self.phaseAt = now
    end
    local age = now - self.phaseAt
    if current.frame then current.frame(self, dt, age) end
    if current.done(self, age) then
        self.phaseIndex = self.phaseIndex + 1
        local nextPhase = PHASES[self.phaseIndex]
        if not nextPhase then return self:finish() end
        self:beginPhase(nextPhase)
    end
end

return AimAssistTest

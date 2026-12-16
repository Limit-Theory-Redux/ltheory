-- Point defence against missiles in flight, in a running game (the Galaxy scenario): a frigate near the
-- player, at war with a raider faction, and a stream of the raiders' guided missiles fired at it from
-- far off.
-- - The frigate's point-defence mounts take a missile as their target (a `FieldMark`: it has no rigid
--   body), and solve a lead on it.
-- - Its other mounts never do (`Config.weapons.targetPriorityByRole`: 0 for every role but point
--   defence).
-- - Its point defence shoots a quarter of them down or more: their kills go to the frigate
--   (`DamageEvents`). The missiles fly slower than a swarm missile, so the test is of the engagement.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/PointDefenseTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/contacts.md

local Scenarios = require('Config.Scenarios')
local FieldMark = require("Shared.Helpers.FieldMark")
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local ProjectileSystem = require('Modules.Constructs.Systems.ProjectileSystem')
local WeaponBattery = require('Modules.Constructs.Systems.WeaponBattery')
local WeaponSystem = require('Modules.Constructs.Systems.WeaponSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local ProjectileRegistry = require('Shared.Registries.ProjectileRegistry')
local Game = require('States.App.LTheoryRedux')

---@class PointDefenseTest: LimitTheoryRedux
local PointDefenseTest = Subclass("PointDefenseTest", Game)

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'PointDefenseTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
PointDefenseTest.autostartScenario = scenario
PointDefenseTest.autostartSeed = 7

-- Frames before the frigate is spawned, and before the first launch after it.
local SETTLE_FRAMES, ARM_FRAMES = 120, 90
-- Missiles in the stream, the seconds between them, and the seconds watched from the first launch.
local MISSILES, LAUNCH_GAP_S, WATCH_S = 12, 0.35, 16
-- The missiles' speed off the rail and their top speed, against a swarm missile's: slower, so the test
-- is of the engagement (target, lead, fire, strike), not of how much of a real salvo gets through.
local LAUNCH_SPEED, TOP_SPEED = 0.4, 0.2
-- Where the frigate is (above the player, inside the range ships stay in the scene: `PresenceSystem`)
-- and how far beyond it the missiles are launched.
local FRIGATE_M, LAUNCH_M = 12000, 40000

local POINT_DEFENSE = Enums.Weapon.CombatRole.PointDefense

local function metres(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

function PointDefenseTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PointDefenseTest: FAILED: " .. what, ...)
    end
    return ok
end

---A battery standing in for the raiders' launcher: the shots it fired, removed when they stop.
local function standIn()
    return {
        name = "raider launcher",
        projectiles = {},
        removeProjectile = WeaponBattery.removeProjectile,
        removeProjectileRecord = WeaponBattery.removeProjectileRecord,
    }
end


---The frigate (a trading guild's) and the raiders' launcher (a marauder far off, out of the scene:
---only its team counts), their factions at war.
function PointDefenseTest:spawn()
    local own, leader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild, seed = 11, credits = 0 })
    local raiders, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
    FactionManager:setBaseline(own, raiders, -1)
    FactionManager:setRelation(own, raiders, -1)

    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    self.frigate = SpawnerSystem:spawnAgent({ kind = "Frigate", owner = leader, economy = false,
        position = Position(p.x, p.y + metres(FRIGATE_M), p.z) })
    self.launcher = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, economy = false,
        position = Position(p.x + metres(400000), p.y, p.z) })
    local health = self.frigate:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(1e7)
        health:setCurrentHealth(1e7)
    end
end

---The frigate's battery, its point-defence mounts and its others.
function PointDefenseTest:findBattery()
    for _, battery in ipairs(SpawnerSystem.hooks.weaponCombat.batteries) do
        if battery.ship.id == self.frigate.id then
            local pd, other = {}, {}
            for mountId, role in pairs(battery.weaponRoleByMount or {}) do
                if role == POINT_DEFENSE then pd[mountId] = true else other[mountId] = true end
            end
            return battery, pd, other
        end
    end
end

---One missile of the stream: launched `LAUNCH_M` beyond the frigate (off to a side by its number),
---homing on it.
function PointDefenseTest:launch(i)
    local body = self.frigate:get(PhysicsComponents.RigidBody):getRigidBody()
    local c = body:getPos()
    local def = self.missileDef
    local side = ((i % 3) - 1) * metres(3000)
    local from = Position(c.x + side, c.y + metres(LAUNCH_M), c.z + side * 0.5)
    local dx, dy, dz = c.x - from.x, c.y - from.y, c.z - from.z
    local k = def.speed * LAUNCH_SPEED / math.sqrt(dx * dx + dy * dy + dz * dz)
    local record = ProjectileSystem:newShot({
        source = self.launcher, sourceShip = self.launcher, position = from, velocity = Vec3f(dx * k, dy * k, dz * k),
        damage = 5, lifetime = def.lifetime * 3, guidance = self.guidance, visual = def.visual,
        targetEntity = self.frigate, targetBody = body,
    })
    table.insert(self.standIn.projectiles, record)
    ProjectileSystem:launch(self.standIn, record)
    if record.entity then self.missileIds[record.entity.id] = true end
end

---What the frigate's mounts aim at this frame.
function PointDefenseTest:watch()
    local battery = self.battery
    for mountId, body in pairs(battery.mountTargetByMount or {}) do
        if FieldMark.is(body) then
            if self.pd[mountId] then
                self.pdOnMissile = true
                local tracking = battery.trackingByMount and battery.trackingByMount[mountId]
                local solution = tracking and tracking.solution
                if solution and tracking.targetBody == body then
                    self.leads = self.leads + 1
                    local c = body:getPos()
                    local lx, ly, lz = solution.position.x - c.x, solution.position.y - c.y, solution.position.z - c.z
                    -- A lead ahead of where it is (it flies at kilometres a second).
                    if lx * lx + ly * ly + lz * lz > metres(1) ^ 2 then self.ahead = self.ahead + 1 end
                end
            elseif self.other[mountId] then
                self.otherOnMissile = (self.otherOnMissile or 0) + 1
            end
        end
    end
end

function PointDefenseTest:finish()
    local shotDown, byFrigate = 0, 0
    for id in pairs(self.missileIds) do
        local attacker = self.kills[id]
        if attacker then shotDown = shotDown + 1 end
        if attacker == self.frigate.id then byFrigate = byFrigate + 1 end
    end
    Log.Info("PointDefenseTest: %d missiles launched, %d shot down, %d by the frigate; %d leads (%d ahead)",
        MISSILES, shotDown, byFrigate, self.leads, self.ahead)
    self:check(self.pdOnMissile == true, "the frigate's point defence takes a missile as its target")
    self:check(self.leads > 0 and self.ahead > 0, "and solves a lead on it (%d leads, %d ahead of it)", self.leads,
        self.ahead)
    self:check(next(self.other) == nil or not self.otherOnMissile,
        "its other mounts never take a missile (%d times)", self.otherOnMissile or 0)
    self:check(byFrigate >= MISSILES / 4, "its point defence shoots a quarter of them down or more (%d of %d)",
        byFrigate, MISSILES)

    self.unsubscribe()
    for i = #self.standIn.projectiles, 1, -1 do self.standIn:removeProjectile(i) end
end

function PointDefenseTest:onInput(data)
    Game.onInput(self, data)
    if self.finished or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local frames = self.frames
    if frames == SETTLE_FRAMES then
        self:spawn()
        return
    end
    if frames < SETTLE_FRAMES + ARM_FRAMES then return end
    if frames == SETTLE_FRAMES + ARM_FRAMES then
        local battery, pd, other = self:findBattery()
        local pdCount = 0
        for _ in pairs(pd or {}) do pdCount = pdCount + 1 end
        if not self:check(battery ~= nil and pdCount > 0, "the frigate has a battery with point-defence mounts (%d)",
                pdCount) then
            self:done()
            return
        end
        self:check(battery.control:isActive(), "its weapons are under AI")
        self.battery, self.pd, self.other = battery, pd, other
        self.missileDef = ProjectileRegistry:get(Enums.Weapon.Projectile.SwarmMissile)
        self.guidance = {}
        for key, value in pairs(self.missileDef.guidance) do self.guidance[key] = value end
        self.guidance.maximumSpeed = self.missileDef.guidance.maximumSpeed * TOP_SPEED
        self.guidance.fuelLifetime = self.missileDef.guidance.fuelLifetime * 3
        local weapons = {}
        for mountId in pairs(pd) do
            local mount = battery.turretsById[mountId]
            local weapon = mount and WeaponSystem:resolveWeapon(mount.component)
            weapons[#weapons + 1] = weapon and weapon.name or "?"
        end
        table.sort(weapons)
        Log.Info("PointDefenseTest: the frigate's point defence: %s", table.concat(weapons, ", "))
        self.standIn, self.missileIds, self.kills = standIn(), {}, {}
        self.leads, self.ahead, self.launched, self.clock, self.nextLaunch = 0, 0, 0, 0, 0
        self.unsubscribe = DamageEvents:subscribe(function(victim, attacker)
            if self.missileIds[victim.id] and not self.kills[victim.id] then
                self.kills[victim.id] = attacker and attacker.id or -1
            end
        end)
    end

    local dt = data:deltaTime()
    self.clock = self.clock + dt
    while self.launched < MISSILES and self.clock >= self.nextLaunch do
        self.launched = self.launched + 1
        self:launch(self.launched)
        self.nextLaunch = self.nextLaunch + LAUNCH_GAP_S
    end
    -- The stand-in's shots after each batch step, as WeaponCombatSystem does for a ship's.
    ProjectileSystem:update(self.standIn, dt)
    self:watch()
    if self.clock < WATCH_S then return end
    self:finish()
    self:done()
end

function PointDefenseTest:done()
    self.finished = true
    Log.Info("PointDefenseTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PointDefenseTest

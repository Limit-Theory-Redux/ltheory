-- Missiles as contacts, in a running game (the Galaxy scenario): three guided shots launched far from
-- every ship by one launcher, and bolts fired into their paths.
-- - Each missile in flight is a contact (`ContactIndex`, source "field", the munition size class) on
--   its launcher's team.
-- - A bolt from another ship strikes the missile in its way: the missile bursts and leaves the field,
--   its contact is gone, and its kill goes to the bolt's ship (`DamageEvents`).
-- - A bolt from the launcher itself passes its own missile.
-- - A missile nobody struck flies on, and once every shot is removed no missile entity is left.
-- - Two more missiles home on the player's ship from far off: the HUD's missiles feed counts them and
--   times the nearer one, the `missile` event happens and `locked_on` holds. It leaves out a missile
--   homing on another ship, one at the player that can't turn and flies away, and one out of fuel.
--   Once they are removed, the feed is empty again.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/MissileContactTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/contacts.md

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local ContactIndex = require('Modules.Constructs.Systems.ContactIndex')
local ProjectileSystem = require('Modules.Constructs.Systems.ProjectileSystem')
local WeaponBattery = require('Modules.Constructs.Systems.WeaponBattery')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local HudFeeds = require('Modules.UI.HudFeeds')
local HudRules = require('UI.HmGui.Components.Hud.HudRules')
local ProjectileRegistry = require('Shared.Registries.ProjectileRegistry')
local Game = require('States.App.LTheoryRedux')

---@class MissileContactTest: LimitTheoryRedux
local MissileContactTest = Subclass("MissileContactTest", Game)

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'MissileContactTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
MissileContactTest.autostartScenario = scenario
MissileContactTest.autostartSeed = 7

-- Frames before the launch, seconds of flight before the HUD's warning is checked (the missiles still far
-- off), and seconds the shots fly before the other checks (time, not frames: on a busy machine a few slow
-- frames fly the shots to their end).
local SETTLE_FRAMES, WARN_S, FLY_S = 120, 0.33, 1.5
-- The longest step the shots take: in one slow frame they would fly for seconds, past what the HUD's feed,
-- a frame behind them, still tells.
local MAX_STEP_S = 1 / 30

local function metres(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

function MissileContactTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MissileContactTest: FAILED: " .. what, ...)
    end
    return ok
end

---A battery standing in for a ship's: the shots it fired, removed when they stop.
local function battery(name)
    return {
        name = name,
        projectiles = {},
        removeProjectile = WeaponBattery.removeProjectile,
        removeProjectileRecord = WeaponBattery.removeProjectileRecord,
    }
end

---An entity standing in for a ship that fires: a target on its team.
local function ship(team)
    local entity = Registry:createEntity()
    Registry:add(entity, ConstructComponents.Targetable(team, "small"))
    return entity
end

---A shot of the projectile `def` (its look and guidance) from `shooter`'s stand-in battery `from`,
---homing on `target` if it is guided and has one.
local function fire(from, shooter, def, position, velocity, target)
    local record = ProjectileSystem:newShot({
        source = shooter, sourceShip = shooter, position = position, velocity = velocity, damage = 5,
        lifetime = 10, guidance = def.guidance, visual = def.visual, targetEntity = target,
    })
    table.insert(from.projectiles, record)
    ProjectileSystem:launch(from, record)
    return record
end

---The projectile `def` with its guidance changed by `changes`.
local function withGuidance(def, changes)
    local guidance = {}
    for key, value in pairs(def.guidance) do guidance[key] = value end
    for key, value in pairs(changes) do guidance[key] = value end
    return { guidance = guidance, visual = def.visual }
end

---Seconds until `record`'s shot reaches the body `rb` at the speed it closes in.
local function timeToHit(record, rb)
    local pos, vel, p, v = rb:getPos(), rb:getVelocity(), record.pos, record.component.velocity
    local dx, dy, dz = pos.x - p.x, pos.y - p.y, pos.z - p.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    return distance / (((v.x - vel.x) * dx + (v.y - vel.y) * dy + (v.z - vel.z) * dz) / distance)
end

local function holds(list, record)
    for _, r in ipairs(list) do if r == record then return true end end
    return false
end

function MissileContactTest:launch()
    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    -- Far above the player, clear of every ship.
    local x, y, z = p.x, p.y + metres(60000), p.z
    local speed = metres(6000)
    -- A swarm missile (with no target it flies straight on), and a bolt of some unguided projectile.
    local missile = ProjectileRegistry:get(Enums.Weapon.Projectile.SwarmMissile)
    local bolt
    for _, id in ipairs(ProjectileRegistry:getIds()) do
        local def = ProjectileRegistry:get(id)
        if not def.guidance and def.visual and def.visual.bodyColor then bolt = bolt or def end
    end
    -- The player's ship a contact, so the missiles at it steer: a ship is one once it has a weapons team
    -- (`FactionManager:enlist`, for a chartered faction's); here it is an independent's.
    if not self.playerShip:get(ConstructComponents.Targetable) then
        self.playerShip:add(ConstructComponents.Targetable(FactionManager.INDEPENDENT_TEAM, "small"))
    end
    self.launcher, self.shooter = ship("MissileTestA"), ship("MissileTestB")
    self.batteryA, self.batteryB = battery("launcher"), battery("shooter")
    local gap, ahead = metres(1000), metres(2000)
    self.missiles = {}
    for i = 1, 3 do
        self.missiles[i] = fire(self.batteryA, self.launcher, missile, Position(x, y, z + (i - 1) * gap),
            Vec3f(speed, 0, 0))
    end
    -- Far ahead of the player, two coming for its ship, the second farther out.
    self.homing = fire(self.batteryA, self.launcher, missile, Position(p.x + metres(40000), p.y, p.z),
        Vec3f(-speed, 0, 0), self.playerShip)
    self.homingFar = fire(self.batteryA, self.launcher, missile, Position(p.x + metres(60000), p.y, p.z),
        Vec3f(-speed, 0, 0), self.playerShip)
    -- Three the warning leaves out: one homing on another ship, one at the player that can't turn and
    -- flies away from it, and one at the player that is out of fuel.
    self.elsewhere = fire(self.batteryA, self.launcher, missile, Position(p.x, p.y - metres(60000), p.z),
        Vec3f(speed, 0, 0), self.shooter)
    self.away = fire(self.batteryA, self.launcher, withGuidance(missile, { maximumTurnRate = 0 }),
        Position(p.x - metres(20000), p.y, p.z), Vec3f(-speed, 0, 0), self.playerShip)
    self.spent = fire(self.batteryA, self.launcher, withGuidance(missile, { fuelLifetime = 1e-6 }),
        Position(p.x, p.y, p.z + metres(40000)), Vec3f(0, 0, -speed), self.playerShip)
    -- Head on into the first missile's path: the other ship's bolt; into the second's: its own ship's.
    self.boltB = fire(self.batteryB, self.shooter, bolt, Position(x + ahead, y, z), Vec3f(-speed, 0, 0))
    self.boltA = fire(self.batteryA, self.launcher, bolt, Position(x + ahead, y, z + gap), Vec3f(-speed, 0, 0))

    self.kills = {}
    self.unsubscribe = DamageEvents:subscribe(function(victim, attacker)
        self.kills[victim.id] = attacker and attacker.id
    end)

    ContactIndex:invalidate()
    for i, record in ipairs(self.missiles) do
        local entity = record.entity
        local row = entity and ContactIndex:get(entity.id)
        if self:check(row ~= nil, "missile %d is a contact", i) then
            self:check(row.source == "field" and row.sizeClass == Config.weapons.munition.sizeClass
                and row.team == "MissileTestA" and row.radius > 0,
                "missile %d's row: source %s, size %s, team %s, radius %s", i, row.source, row.sizeClass, row.team,
                row.radius)
        end
    end
    self:check(self.boltB.entity == nil, "a bolt is no contact")
end

---The HUD while two missiles close in on the player's ship: the feed counts them and times the nearer
---one, leaving out the one at another ship, the one flying away and the one out of fuel; its event and
---`locked_on`.
---@param dt number The last frame's time: the feed may be a frame behind the shots
function MissileContactTest:checkWarning(dt)
    local feed = HudFeeds.missiles
    local rb = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local near, far = timeToHit(self.homing, rb), timeToHit(self.homingFar, rb)
    self:check(feed ~= nil and feed.count == 2,
        "the missiles feed counts the two closing in on the player, not the other three (%s)", feed and feed.count)
    self:check(feed ~= nil and math.abs(feed.impact - near) < 0.05 * near + dt and near < far,
        "it times the nearer one (%s s; the nearer %.2f s, the farther %.2f s)", feed and feed.impact, near, far)
    self:check(not ProjectileSystem:steers(self.spent) and ProjectileSystem:steers(self.away),
        "the missile out of fuel no longer steers; the one flying away still does")
    self:check(HudFeeds:since("missile") < 0.1, "the missile event happens while it homes")
    self:check(HudRules.state(HudFeeds).values.locked_on == true, "locked_on holds")
end

function MissileContactTest:afterFlight()
    local first, second, third = self.missiles[1], self.missiles[2], self.missiles[3]
    local firstId = self.firstId
    self:check(not holds(self.batteryA.projectiles, first) and first.entity == nil,
        "the missile struck by the other ship's bolt has left the field")
    self:check(firstId and not Registry:hasEntity(Entity(firstId)), "its entity is gone")
    ContactIndex:invalidate()
    self:check(firstId and ContactIndex:get(firstId) == nil, "its contact is gone")
    self:check(not holds(self.batteryB.projectiles, self.boltB), "the bolt that struck it has stopped")
    self:check(firstId and self.kills[firstId] == self.shooter.id, "its kill went to the bolt's ship (%s)",
        tostring(firstId and self.kills[firstId]))
    self:check(holds(self.batteryA.projectiles, second) and second.slot ~= nil,
        "the missile in its own ship's bolt's way flies on")
    self:check(holds(self.batteryA.projectiles, self.boltA) and self.boltA.slot ~= nil,
        "its own ship's bolt passed it")
    self:check(holds(self.batteryA.projectiles, third) and third.entity ~= nil
        and ContactIndex:get(third.entity.id) ~= nil, "the missile nobody struck flies on, a contact")

    for _, b in ipairs({ self.batteryA, self.batteryB }) do
        for i = #b.projectiles, 1, -1 do b:removeProjectile(i) end
    end
    local left = 0
    for _ in Registry:iterEntities(PhysicsComponents.FieldBody) do left = left + 1 end
    self:check(left == 0, "no missile entity is left once the shots are removed (%d)", left)
    self.unsubscribe()
    Registry:destroyEntity(self.launcher)
    Registry:destroyEntity(self.shooter)
end

function MissileContactTest:onInput(data)
    Game.onInput(self, data)
    if self.finished or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames == SETTLE_FRAMES then
        self:launch()
        self.firstId = self.missiles[1].entity and self.missiles[1].entity.id
    end
    if self.frames <= SETTLE_FRAMES then return end
    -- The stand-in batteries' shots after each batch step, as WeaponCombatSystem does for a ship's.
    local dt = math.min(data:deltaTime(), MAX_STEP_S)
    ProjectileSystem:update(self.batteryA, dt)
    ProjectileSystem:update(self.batteryB, dt)
    self.flown = (self.flown or 0) + dt
    if self.flown >= WARN_S and not self.warned then
        self.warned = true
        self:checkWarning(dt)
    end
    if self.flown < FLY_S then return end
    if not self.landed then
        self.landed = true
        self:afterFlight()
        return
    end
    -- The HUD's feeds refreshed after the shots were removed.
    self:check(HudFeeds.missiles == nil and not HudRules.state(HudFeeds).values.locked_on,
        "no missile left: the feed is empty and locked_on doesn't hold")
    self.finished = true
    Log.Info("MissileContactTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return MissileContactTest

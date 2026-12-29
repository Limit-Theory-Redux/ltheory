-- The damage chain (`DamageChain`): a hit takes a ship's shield, then its armor, then its hull. In the
-- Weapon Testbed, its capital's guns held, on a still target with 100 of each that takes 60 at a time:
-- - by a projectile, by a beam on its target, by a beam fired at nothing that crosses it, by a star's
--   heat and by a rock, each layer goes in order and nothing of a hit is lost;
-- - an ion bolt strips the shield, and hits the armor as softly as it hits hulls;
-- - a shot from a point defence mount does a large ship its share of the damage, past each layer, and how much a
--   ship can still take in a fight counts them all;
-- - without armor, a hit does exactly what a hit on a shield and a hull does;
-- - a shield that is down stays down while the hull is hit, also from inside it, and recharges after;
-- - armor doesn't recover while the shield does; repair gives it back, up to what it can have;
-- - a save keeps what is left of it, and one from before armor wore down, or plates gave any, loads.
-- Then the capital's guns, free again, shoot down the testbed's gunship a few times, and then its armored
-- twin: the armor makes it last longer.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/DamageChainTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/weapons.md

local Scenarios = require('Config.Scenarios')
local SaveGame = require('Core.Save.SaveGame')
local SaveMigrations = require('Core.Save.SaveMigrations')
local SaveSchema = require('Core.Save.SaveSchema')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Constructs = require('Modules.Constructs.Components')
local BeamEntity = require('Modules.Constructs.Entities.BeamEntity')
local BeamSystem = require('Modules.Constructs.Systems.BeamSystem')
local ProjectileSystem = require('Modules.Constructs.Systems.ProjectileSystem')
local StarHeatSystem = require('Modules.CelestialObjects.Systems.StarHeatSystem')
local WeaponBattery = require('Modules.Constructs.Systems.WeaponBattery')
local BattleSystem = require('Modules.Factions.Systems.BattleSystem')
local BeamRegistry = require('Shared.Registries.BeamRegistry')
local ProjectileRegistry = require('Shared.Registries.ProjectileRegistry')
local DamageChain = require('Shared.Helpers.DamageChain')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local DebrisImpact = require('Shared.Helpers.DebrisImpact')
local Game = require('States.App.LTheoryRedux')

---@class DamageChainTest: LimitTheoryRedux
local DamageChainTest = Subclass("DamageChainTest", Game)

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'DamageChainTest')

local scenario = Scenarios.find("WeaponTestbed")
DamageChainTest.autostartScenario = scenario
DamageChainTest.autostartSeed = 1

local SETTLE_FRAMES = 60
-- Each layer of the target, one hit's damage, and what is left of the layers after each of four hits.
local LAYER, HIT = 100, 60
local AFTER = {
    { shield = 40, armor = 100, hull = 100 },
    { shield = 0, armor = 80, hull = 100 },
    { shield = 0, armor = 20, hull = 100 },
    { shield = 0, armor = 0, hull = 60 },
}
-- Where the target is held: above the testbed's capital, over the drones' orbits.
local ABOVE_M = 40000
-- A shot's way to the target (metres) and the seconds it takes, and how long one may take to strike.
local SHOT_M, SHOT_S, STRIKES_WITHIN_S = 4000, 0.4, 5
-- Random hits compared with the rule without armor.
local RANDOM_HITS = 2000
-- How long the shield may take to recharge, and a drone to be shot down (simulated seconds).
local RECHARGES_WITHIN_S, KILLED_WITHIN_S = 30, 60
-- The seconds under fire with the shield down, longer than its recharge waits after a hit, and between hits.
local UNDER_FIRE_S, HIT_EVERY_S = 6, 1
-- The testbed's gunship and its armored twin, how often each is shot down (how long one lasts depends on
-- where it is met), and how much longer the armor makes it last at least.
local PLAIN, ARMORED, KILLS, LASTS_LONGER = 3, 5, 3, 1.5

local function metres(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

function DamageChainTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("DamageChainTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("DamageChainTest: FAILED: " .. what, ...)
    end
    return ok
end

---Lets the game run until `done` says so, at most `seconds` (simulated).
---@param seconds number
---@param done (fun(): any)|nil Waits all of `seconds` when nil
---@return boolean
local function wait(seconds, done)
    local waited = 0
    while waited < seconds do
        if done and done() then return true end
        waited = waited + coroutine.yield()
    end
    return done == nil or not not done()
end

---A still ship `offset` metres from above the capital, with the layers and no shield recharge.
function DamageChainTest:place(offset)
    local a = self.scenarioData.anchor
    return self.constructManager:createTarget({
        seed = 11, shipType = Enums.ShipType.Basic, hull = 3, isKinematic = true, collidable = true,
        position = Position(a.x + metres(offset), a.y + metres(ABOVE_M), a.z), rotation = Quat.Identity(),
        scale = 0.25 * self.scenarioData.capitalScale, sizeClass = Enums.Target.SizeClass.Medium,
        maxHealth = LAYER, maxShield = LAYER, armor = LAYER, shieldRegen = 0,
    })
end

---Sets what is left of the target's layers.
function DamageChainTest:set(shield, armor, hull)
    self.defense:setCurrentShield(shield)
    self.defense:setCurrentArmor(armor)
    self.health:setCurrentHealth(hull)
end

function DamageChainTest:left()
    return self.defense:getCurrentShield(), self.defense:getArmor(), self.health:getCurrentHealth()
end

---Checks what is left of the layers against `want`.
function DamageChainTest:expect(want, what)
    local shield, armor, hull = self:left()
    self:check(math.abs(shield - want.shield) < 1e-3 and math.abs(armor - want.armor) < 1e-3
        and math.abs(hull - want.hull) < 1e-3, "%s: shield %.2f, armor %.2f, hull %.2f (%.2f, %.2f, %.2f expected)",
        what, shield, armor, hull, want.shield, want.armor, want.hull)
end

---Four hits on the whole target, each by `hit`.
function DamageChainTest:hits(what, hit)
    self:set(LAYER, LAYER, LAYER)
    for i, want in ipairs(AFTER) do
        hit()
        self:expect(want, format("%s, hit %d", what, i))
    end
end

---One shot at the target's middle from outside its shield; returns once it struck.
---@param multipliers { shield: number|nil, hull: number|nil, role: string|nil }|nil What it does to shields and to
---hulls, and the role of the mount it comes from
function DamageChainTest:shoot(multipliers)
    local c = self.target.rigidBody:getPos()
    local reach = self.target.radius + metres(SHOT_M)
    local def = ProjectileRegistry:get(Enums.Weapon.Projectile.IonBolt)
    local shooter = self.scenarioData.capital.ship
    local record = ProjectileSystem:newShot({
        source = shooter, sourceShip = shooter, position = Position(c.x + reach, c.y, c.z),
        velocity = Vec3f(-reach / SHOT_S, 0, 0), damage = HIT, lifetime = 4 * SHOT_S, visual = def.visual,
        shieldMultiplier = multipliers and multipliers.shield, hullMultiplier = multipliers and multipliers.hull,
        mountRole = multipliers and multipliers.role,
    })
    table.insert(self.launcher.projectiles, record)
    ProjectileSystem:launch(self.launcher, record)
    self.reported = nil
    self:check(wait(STRIKES_WITHIN_S, function() return self.reported end), "the shot strikes")
end

function DamageChainTest:testProjectile()
    self:hits("a projectile", function()
        self:shoot()
        self:check(self.reported and math.abs(self.reported - HIT) < 1e-3, "its hit is reported whole (%.2f)",
            self.reported or 0)
    end)
    local ion = ProjectileRegistry:get(Enums.Weapon.Projectile.IonBolt)
    self:set(LAYER, LAYER, LAYER)
    self:shoot({ shield = ion.shieldMultiplier, hull = ion.hullMultiplier })
    self:expect({ shield = 0, armor = LAYER - (HIT - LAYER / ion.shieldMultiplier) * ion.hullMultiplier, hull = LAYER },
        "an ion bolt")
end

function DamageChainTest:testPointDefence()
    local role, targetable = Enums.Weapon.MountRole.PointDefense, self.target.root:get(Constructs.Targetable)
    local size, share = targetable:getSizeClass(), HIT * Config.weapons.damageToLarge[role]
    -- A shield and armor that take two thirds of it together.
    local layer = share / 3
    targetable:setSizeClass(Enums.Target.SizeClass.Large)
    self:set(layer, layer, LAYER)
    self:shoot({ role = role })
    self:expect({ shield = 0, armor = 0, hull = LAYER - layer }, "a point defence shot at a large ship")
    self:check(self.reported and math.abs(self.reported - share) < 1e-3, "its share is reported (%.2f of %.0f)",
        self.reported or 0, HIT)
    targetable:setSizeClass(size)
    self:set(30, 40, 50)
    local staying, hull, shield = BattleSystem.stayingOf(self.target.root)
    self:check(staying == 120 and hull == 90 and shield == 30, "a fight counts the armor (%.0f: %.0f behind a shield "
        .. "of %.0f)", staying or 0, hull or 0, shield or 0)
end

---A laser beam from the second ship that deals `HIT` each of its damage ticks, and what it is stepped by.
---@param fields table What its record has more
---@param target Entity|nil
---@return table state, number tick
function DamageChainTest:beam(fields, target)
    local effect = BeamRegistry:get(Enums.Weapon.Beam.Laser)
    local entity = BeamEntity(1, {}, {
        source = self.shooter.root, target = target, effect = effect, damagePerSecond = HIT / effect.tickInterval,
        duration = 100, targetPoint = self.target.rigidBody:getPos(),
    })
    local record = { entity = entity, component = entity:get(Constructs.Beam), sourceBody = self.shooter.rigidBody }
    for key, value in pairs(fields) do record[key] = value end
    return { beams = { record }, world = self.world, removeBeam = WeaponBattery.removeBeam }, effect.tickInterval
end

function DamageChainTest:testBeams()
    local state, tick = self:beam({}, self.target.root)
    self:hits("a beam on its target", function() BeamSystem:update(state, tick) end)
    local met = state.beams[1].hitReason
    self:check(met == "target", "it met the target's hull (%s)", tostring(met))
    state:removeBeam(1)

    local from, to = self.shooter.rigidBody:getPos(), self.target.rigidBody:getPos()
    local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    state, tick = self:beam({
        free = true, freeReach = 2 * length, sourceShip = self.shooter.root,
        freeDirLocal = self.shooter.rigidBody:getRot():inverse():mulV(Vec3f(dx / length, dy / length, dz / length)),
    })
    self:hits("a beam fired at nothing", function() BeamSystem:update(state, tick) end)
    state:removeBeam(1)
end

function DamageChainTest:testOtherHits()
    self:hits("a star's heat", function() StarHeatSystem:burn(self.target.root, HIT) end)
    local c = self.target.rigidBody:getPos()
    local at = Position(c.x + 2 * self.target.radius, c.y, c.z)
    local spark = { of = "rock", color = { 1, 0.8, 0.6 }, intensity = 1, radius = metres(30), duration = 0.2 }
    self:hits("a rock", function() DebrisImpact.strike(self.target.root, HIT, at, spark) end)
end

---What a hit leaves of a shield and a hull with nothing between them.
local function withoutArmor(shield, hull, damage, pastShield, shieldMultiplier, hullMultiplier)
    local absorbed = pastShield and 0 or math.min(shield, damage * shieldMultiplier)
    local rest = (damage - absorbed / shieldMultiplier) * hullMultiplier
    return math.max(0, shield - absorbed), rest > 0 and math.max(0, hull - rest) or hull
end

function DamageChainTest:testWithoutArmor()
    local player = self.playerShip:get(Constructs.Defense)
    self:check(not player or player:getMaxArmor() == 0, "the player's ship has no armor")
    self.defense:setMaxArmor(0)
    local rng = RNG.Create(578)
    local off = 0
    for _ = 1, RANDOM_HITS do
        local shield = rng:getUniform() < 0.3 and 0 or LAYER * rng:getUniform()
        local hull = LAYER * (0.01 + 0.99 * rng:getUniform())
        local damage, past = 2 * LAYER * rng:getUniform() ^ 2, rng:getUniform() < 0.2
        local onShields, onHulls = 0.25 + 3 * rng:getUniform(), 0.25 + 2 * rng:getUniform()
        self:set(shield, 0, hull)
        DamageChain.deal(self.target.root, damage, past, onShields, onHulls)
        local s, _, h = self:left()
        local wantS, wantH = withoutArmor(shield, hull, damage, past, onShields, onHulls)
        if s ~= wantS or h ~= wantH then off = off + 1 end
    end
    self.defense:setMaxArmor(LAYER)
    self:check(off == 0, "without armor, a hit does what it does to a shield and a hull (%d of %d differ)", off,
        RANDOM_HITS)
end

function DamageChainTest:testUnderFire()
    local defense, target = self.defense, self.target.root
    for _, pastShield in ipairs({ false, true }) do
        self:set(0, LAYER, LAYER)
        defense:setShieldRegen(LAYER)
        local most = 0
        for _ = 1, UNDER_FIRE_S / HIT_EVERY_S do
            DamageChain.deal(target, 1, pastShield)
            wait(HIT_EVERY_S, function()
                most = math.max(most, defense:getCurrentShield())
                return false
            end)
        end
        self:check(most == 0, "a shield that is down stays down under fire%s (%.2f at most)",
            pastShield and " from inside it" or "", most)
        self:check(wait(RECHARGES_WITHIN_S, function() return defense:getCurrentShield() >= LAYER end),
            "and recharges after")
        defense:setShieldRegen(0)
    end
end

function DamageChainTest:testRepair()
    local defense = self.defense
    self:set(0, 30, LAYER)
    defense:setShieldRegen(LAYER)
    self:check(wait(RECHARGES_WITHIN_S, function() return defense:getCurrentShield() >= LAYER end),
        "the shield recharges")
    self:check(defense:getArmor() == 30, "and the armor doesn't (%.2f left of 30)", defense:getArmor())
    defense:setShieldRegen(0)
    self:check(defense:repairArmor(50) == 50 and defense:getArmor() == 80, "repair gives armor back")
    self:check(defense:repairArmor(50) == 20 and defense:getArmor() == LAYER, "up to what it can have")
    self:check(defense:repairArmor(-5) == 0 and defense:getArmor() == LAYER, "and never takes any")
end

---A ship built with 80 armor, loaded from the record `rec` of `version`.
local function loaded(version, rec)
    local schema = SaveSchema.byId.DefenseComponent
    local dropped = 0
    local ctx = { dropField = function() dropped = dropped + 1 end }
    local defense = Constructs.Defense(LAYER, LAYER, 80, 5)
    SaveSchema.apply(schema, defense, SaveMigrations.migrate(schema.id, version, schema.version, rec, ctx), ctx)
    return defense:getArmor(), defense:getMaxArmor(), dropped
end

function DamageChainTest:testSaves()
    SaveGame.loadSchemas()
    local schema = SaveSchema.byId.DefenseComponent
    local worn = Constructs.Defense(LAYER, LAYER, LAYER, 5)
    worn:setCurrentArmor(30)
    local armor, max, dropped = loaded(schema.version, SaveSchema.record(schema, worn, {}))
    self:check(armor == 30 and max == LAYER and dropped == 0, "a save keeps the armor left (%g of %g)", armor, max)
    armor, max, dropped = loaded(1, { _maxHealth = LAYER, _currentHealth = LAYER, _maxShield = LAYER,
        _currentShield = 10, _armor = 150, _shieldRegen = 5 })
    self:check(armor == 150 and max == 150 and dropped == 0, "a save with one armor number loads whole (%g of %g)",
        armor, max)
    armor, max, dropped = loaded(1, { _maxHealth = LAYER, _currentHealth = LAYER, _maxShield = LAYER,
        _currentShield = 10, _armor = 0, _shieldRegen = 5 })
    self:check(armor == 80 and max == 80 and dropped == 0, "and one without armor keeps the hull's own (%g of %g)",
        armor, max)
    armor, max, dropped = loaded(4, { _maxHealth = LAYER, _currentHealth = LAYER, _maxShield = LAYER,
        _currentShield = 10, _maxArmor = 0, _currentArmor = 0, _shieldRegen = 5 })
    self:check(armor == 80 and max == 80 and dropped == 0, "as does one from before plates gave armor (%g of %g)",
        armor, max)
    armor, max = loaded(schema.version, { _maxHealth = LAYER, _currentHealth = LAYER, _maxShield = LAYER,
        _currentShield = 10, _maxArmor = 0, _currentArmor = 0, _shieldRegen = 5 })
    self:check(armor == 0 and max == 0, "one whose plate was taken out has none (%g of %g)", armor, max)
    -- A trader saved before it had a shield, laid over one built with 375.
    local trader = Constructs.Defense(LAYER, 375, 0, 15)
    local ctx = { dropField = function() end }
    SaveSchema.apply(schema, trader, SaveMigrations.migrate(schema.id, 2, schema.version, { _maxHealth = LAYER,
        _currentHealth = LAYER, _maxShield = 0, _currentShield = 0, _maxArmor = 0, _currentArmor = 0,
        _shieldRegen = 0 },
        ctx), ctx)
    self:check(trader:getMaxShield() == 375 and trader:getCurrentShield() == 375 and trader:getShieldRegen() == 15,
        "a ship saved without a shield gets its kind's (%g of %g)", trader:getCurrentShield(), trader:getMaxShield())
end

---Seconds from its first hit until the capital destroys the testbed's drone `slot`, alone in play: the
---mean of `KILLS` of them, nil when it doesn't get them.
---@return number|nil
function DamageChainTest:lasts(slot)
    local data = self.scenarioData
    data.slots = { slot }
    scenario.regenerate(self)
    local sum = 0
    for _ = 1, KILLS do
        data.lasted[slot] = nil
        if not wait(KILLED_WITHIN_S, function() return data.lasted[slot] end) then return nil end
        sum = sum + data.lasted[slot]
    end
    return sum / KILLS
end

function DamageChainTest:testDuel()
    self.scenarioData.battery:setAIActive(true)
    local plain, armored = self:lasts(PLAIN), self:lasts(ARMORED)
    self.scenarioData.battery:setAIActive(false)
    if not self:check(plain ~= nil and armored ~= nil, "the capital destroys the gunship and its armored twin") then
        return
    end
    self:check(armored > LASTS_LONGER * plain, "the armored one lasts longer (%.1f s, %.1f s without armor)", armored,
        plain)
end

function DamageChainTest:run()
    local data = self.scenarioData
    data.battery:setAIActive(false)
    data.slots = {}
    scenario.regenerate(self)
    self.target, self.shooter = self:place(0), self:place(-10000)
    self.defense, self.health = self.target.root:get(Constructs.Defense), self.target.health
    self.launcher = {
        name = "test launcher", projectiles = {}, removeProjectile = WeaponBattery.removeProjectile,
        removeProjectileRecord = WeaponBattery.removeProjectileRecord,
    }
    local unsubscribe = DamageEvents:subscribe(function(victim, _, amount)
        if victim.id == self.target.root.id then self.reported = amount end
    end)
    for _ = 1, SETTLE_FRAMES do coroutine.yield() end

    self:check(self.defense:getArmor() == LAYER and self.defense:getMaxArmor() == LAYER, "a target is made with armor")
    self:testProjectile()
    self:testPointDefence()
    self:testBeams()
    self:testOtherHits()
    self:testWithoutArmor()
    self:testUnderFire()
    self:testRepair()
    self:testSaves()

    unsubscribe()
    self.constructManager:destroy(self.target)
    self.constructManager:destroy(self.shooter)
    self:testDuel()
end

function DamageChainTest:onInput(data)
    Game.onInput(self, data)
    if self.finished or not self.playerShip or self.loadJob then return end
    self.script = self.script or coroutine.create(function() self:run() end)
    local dt = data:deltaTime()
    if self.launcher then ProjectileSystem:update(self.launcher, dt) end
    local ok, err = coroutine.resume(self.script, dt)
    if not ok then self:check(false, "%s", debug.traceback(self.script, err)) end
    if ok and coroutine.status(self.script) ~= "dead" then return end
    self.finished = true
    Log.Info("DamageChainTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return DamageChainTest

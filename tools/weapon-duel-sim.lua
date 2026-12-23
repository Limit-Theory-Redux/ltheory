--[[----------------------------------------------------------------------------
  weapon-duel-sim: headless 1v1 weapon dueling testbed for Meridian.

  Bootstraps via tools/lib/headless-combat.lua, loads the real game definitions
  (WeaponDefs.lua, HullDefs.lua, FittingDefs.lua), and simulates tactical 1v1
  orbital duels and fleet-ratio benchmarks across S / M / L / C hull classes
  using live TurretHitModel hit/evasion math, AbilitySystem active abilities,
  heavy NPC brace mitigation from Modules.NPC.Actions.Attack, projectile travel
  time, capacitor budgets, shield regeneration, and DefenseComponent mitigation.

  Usage:
      luajit tools/weapon-duel-sim.lua                     full S/M/L/C report
      luajit tools/weapon-duel-sim.lua --hull M            single hull class
      luajit tools/weapon-duel-sim.lua --trials 40         more Monte Carlo trials
      luajit tools/weapon-duel-sim.lua --duel Plasma Railgun M   verbose 1v1
      luajit tools/weapon-duel-sim.lua --abilities --brace --travel-time
      luajit tools/weapon-duel-sim.lua --range-mult 1.2 --track-mult 1.15
      luajit tools/weapon-duel-sim.lua --fc-range 1.15 --fc-track 1.25 --chaff 0.35
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]weapon%-duel%-sim%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessCombat = require("lib.headless-combat")
local combat = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

-- Live combat & data modules
local Registry = combat.Registry
local CoreComponents = combat.CoreComponents
local PhysicsComponents = combat.PhysicsComponents
local ConstructComponents = combat.ConstructComponents
local WeaponClassData = require("Shared.Data.WeaponClassData")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local NpcAttack = require("Modules.NPC.Actions.Attack")

local Items = combat.Items --[[@as Items]]
local Fittings = combat.Fittings --[[@as Fittings]]
local Hulls = combat.Hulls --[[@as Hulls]]
local WeaponRegistry = combat.WeaponRegistry --[[@as WeaponRegistry]]

-- Typical combat cruise/orbit speeds in GU/s (1 GU = 10 km; so 0.85 = 8.5 km/s scaled)
-- Yields realistic angular velocities 0.05..0.28 rad/s at combat ranges.
local HULL_COMBAT_SPEED = { S = 0.85, M = 0.60, L = 0.40, C = 0.24 }
-- Base hull armor fallback by class when hull.stats.armor is unset.
local HULL_BASE_ARMOR = { S = 1.5, M = 4.0, L = 18.0, C = 25.0 }
-- Representative combat hulls per class.
local CLASS_HULL_NAME = { S = "Harpy", M = "Manticore", L = "Hydra", C = "Leviathan" }
-- Hull class letter -> live Enums.Target.SizeClass.
local CLASS_TO_SIZE = {
    S = Enums.Target.SizeClass.Small,
    M = Enums.Target.SizeClass.Medium,
    L = Enums.Target.SizeClass.Large,
    C = Enums.Target.SizeClass.Capital,
}
-- Mount size ordering (s < m < l < c).
local MOUNT_ORDER = { s = 1, m = 2, l = 3, c = 4 }

-- Live tactical ability fittings exercised when --abilities is enabled.
local DUEL_ABILITIES = {
    shieldBoost = {
        displayName = "Shield Booster",
        ability = { key = "shieldBoost", cooldown = 26, duration = 0, magnitude = 0.32 },
    },
    chaff = {
        displayName = "Mirage Shroud",
        ability = { key = "chaff", cooldown = 22, duration = 6, magnitude = 0.45 },
    },
    damageBarrier = {
        displayName = "Aegis Bastion",
        ability = { key = "damageBarrier", cooldown = 28, duration = 5, magnitude = 0.50 },
    },
    fireControl = {
        displayName = "Fire Control Link",
        ability = { key = "fireControl", cooldown = 20, duration = 6, magnitude = 0.25 },
    },
    weaponOverclock = {
        displayName = "Fury Conduit",
        ability = { key = "weaponOverclock", cooldown = 18, duration = 3.0, magnitude = 0.40 },
    },
}

---@class (exact) DuelWeaponEntry
---@field key string
---@field short string
---@field size string
---@field enumId integer
---@field def WeaponDefinition
---@field profile WeaponClassProfile
---@field isBeam boolean
---@field cycleTime number
---@field beamDuration? number
---@field shotDamage number
---@field rawDps number
---@field capPerSec number
---@field optimalGU number
---@field falloffGU number
---@field maxRangeGU number
---@field prefRangeGU number
---@field projectileSpeedGU number

---@class (exact) DuelOptions
---@field rangeMult? number
---@field trackMult? number
---@field fireControlRange? number
---@field fireControlTrack? number
---@field chaffStrength? number
---@field abilities? boolean
---@field brace? boolean
---@field travelTime? boolean

---@class (exact) PendingDuelShot
---@field impactTime number
---@field rawDmg number
---@field profile WeaponClassProfile
---@field att DuelShipState
---@field tgt DuelShipState

---@class (exact) DuelShipState
---@field entity Entity
---@field rb HeadlessRigidBody
---@field loadout LoadoutComponent
---@field flight ShipFlightControlComponent
---@field health HealthComponent
---@field hull HullDefinition
---@field class string
---@field wep DuelWeaponEntry
---@field mounts integer
---@field hp number
---@field def DefenseComponent
---@field cap number
---@field capMax number
---@field capRate number
---@field speed number
---@field cooldown number
---@field shots integer
---@field hits integer
---@field totalDmg number
---@field attackAction NpcAttack|nil
---@field npcRecord NpcRecord|nil
---@field rampFrom number|nil when a growing beam first hit

---@class (exact) FleetShipState
---@field entity Entity
---@field rb HeadlessRigidBody
---@field loadout LoadoutComponent
---@field flight ShipFlightControlComponent
---@field health HealthComponent
---@field hull HullDefinition
---@field class string
---@field hp number
---@field def DefenseComponent
---@field cap number
---@field capMax number
---@field capRate number
---@field speed number
---@field dmgMult number
---@field rangeMult number
---@field trackMult number
---@field prefRangeGU number
---@field antiSwarmCount integer
---@field weapons { wep: DuelWeaponEntry, cd: number }[]
---@field pdCds number[]

---@param hull HullDefinition
---@return number
local function hullBaseArmor(hull)
    return (hull.stats and hull.stats.armor) or HULL_BASE_ARMOR[hull.class] or 2
end

-- Weapons to evaluate in the dueling testbed (core standard archetypes)
local WEAPON_CATALOG_RAW = {
    { key = "FlakCannon",     short = "Flak",   size = "s", enumId = Enums.Weapon.Type.FlakCannon },
    { key = "LaserBolt",      short = "Bolt",   size = "s", enumId = Enums.Weapon.Type.LaserBolt },
    { key = "Laser",          short = "Beam",   size = "m", enumId = Enums.Weapon.Type.Laser },
    { key = "Plasma",         short = "Plasma", size = "m", enumId = Enums.Weapon.Type.Plasma },
    { key = "MissileRocket",  short = "Rocket", size = "m", enumId = Enums.Weapon.Type.MissileRocket },
    { key = "Railgun",        short = "Rail",   size = "l", enumId = Enums.Weapon.Type.Railgun },
    { key = "MissileTorpedo", short = "Torp",   size = "l", enumId = Enums.Weapon.Type.MissileTorpedo },
    { key = "CapitalBeam",    short = "Sunspr", size = "c", enumId = Enums.Weapon.Type.CapitalBeam },
}
-- --guns: the guns made from those (weapons.toml [variants]) as well
for i = 1, #arg do
    if arg[i] == "--guns" then
        for _, v in ipairs(WeaponClassData.variants()) do
            local def = assert(WeaponRegistry:get(v.id))
            WEAPON_CATALOG_RAW[#WEAPON_CATALOG_RAW + 1] = {
                key = def.name:gsub("[^%w]", ""), short = def.name:gsub("[^%a]", ""):sub(1, 6),
                size = assert(def.mountSizeClass), enumId = v.id }
        end
    end
end
---@type DuelWeaponEntry[]
local WEAPON_CATALOG = {}

-- Resolve live WeaponDefinition + WeaponClassProfile for each entry
for _, raw in ipairs(WEAPON_CATALOG_RAW) do
    local def = assert(WeaponRegistry:get(raw.enumId), "missing weapon def: " .. raw.key)
    local profile = assert(WeaponClassData.forWeaponId(raw.enumId), "missing weapon profile: " .. raw.key)
    local isBeam = (def.damage or 0) <= 0 and (def.damagePerSecond or 0) > 0
    ---@type number
    local cycleTime
    ---@type number|nil
    local beamDuration = nil
    ---@type number
    local shotDamage
    if isBeam then
        cycleTime = math.max(0.05, def.cooldown or 0.08)
        beamDuration = def.beamDuration
            or (def.effect and def.effect.duration)
            or cycleTime
        shotDamage = (def.damagePerSecond or 0) * beamDuration
    else
        shotDamage = def.damage or 0
        cycleTime = math.max(0.05, def.cooldown or 1.0)
    end
    local optimalGU = profile.optimal
    local falloffGU = profile.falloff
    local maxRangeGU = def.range or (optimalGU + falloffGU * 1.5)
    local projectileSpeedGU = (not isBeam and def.effect and def.effect.speed) or 0
    WEAPON_CATALOG[#WEAPON_CATALOG + 1] = {
        key = raw.key,
        short = raw.short,
        size = raw.size,
        enumId = raw.enumId,
        def = def,
        profile = profile,
        isBeam = isBeam,
        cycleTime = cycleTime,
        beamDuration = beamDuration,
        shotDamage = shotDamage,
        rawDps = shotDamage / cycleTime,
        capPerSec = (def.capacitorCost or 0) / cycleTime,
        optimalGU = optimalGU,
        falloffGU = falloffGU,
        maxRangeGU = maxRangeGU,
        -- Preferred orbit distance: 80% of optimal (matching AutoPilotSystem.lua)
        prefRangeGU = math.max(0.8, optimalGU * 0.80),
        projectileSpeedGU = projectileSpeedGU,
    }
end

---@type table<string, DuelWeaponEntry>
local WEAPON_BY_SHORT = {}
for _, w in ipairs(WEAPON_CATALOG) do
    WEAPON_BY_SHORT[w.short:lower()] = w
    WEAPON_BY_SHORT[w.key:lower()] = w
end

---@param classLetter string
---@return HullDefinition
local function getHullByClass(classLetter)
    local targetName = CLASS_HULL_NAME[classLetter]
    for _, h in ipairs(Hulls:getAll()) do
        if h.name == targetName then return h end
    end
    error("Hull not found for class: " .. tostring(classLetter))
end

---@param hull HullDefinition
---@return integer
local function maxMountSizeForHull(hull)
    local best = 1
    for _, s in ipairs(hull.sockets or {}) do
        local o = MOUNT_ORDER[s.mountSizeClass] or 1
        if o > best then best = o end
    end
    return best
end

--- Position two ship RigidBodies at separation `dist` with tangential speed `vOrbit`
--- so live `TurretHitModel.hitChance` and `TurretHitModel.roll` compute the exact
--- range and angular tracking solution.
---@param attRb HeadlessRigidBody
---@param tgtRb HeadlessRigidBody
---@param dist number
---@param vOrbit number
local function setRelativeKinematics(attRb, tgtRb, dist, vOrbit)
    attRb._pos.x, attRb._pos.y, attRb._pos.z = 0, 0, 0
    attRb._vel.x, attRb._vel.y, attRb._vel.z = 0, 0, 0
    tgtRb._pos.x, tgtRb._pos.y, tgtRb._pos.z = dist, 0, 0
    tgtRb._vel.x, tgtRb._vel.y, tgtRb._vel.z = 0, vOrbit, 0
end

--- Build a live ECS duel ship entity with Loadout, ShipFlightControl, Targetable,
--- RigidBody, Defense, and Health components.
---@param hull HullDefinition
---@param wep DuelWeaponEntry
---@param mounts integer
---@param opts? DuelOptions
---@return DuelShipState
local function makeDuelShip(hull, wep, mounts, opts)
    opts = opts or {}
    ---@type { mountId: string, sizeClass: string, weaponId: integer }[]
    local mountList = {}
    for i = 1, mounts do
        mountList[i] = {
            mountId = "mount_" .. i,
            sizeClass = wep.size,
            weaponId = wep.enumId,
        }
    end
    local entity = combat.makeMockShip({
        name = hull.name,
        hullClass = hull.class,
        sizeClass = CLASS_TO_SIZE[hull.class] or Enums.Target.SizeClass.Medium,
        health = hull.stats.maxHealth,
        shield = hull.stats.maxShield,
        shieldRegen = hull.stats.shieldRegen,
        armor = hullBaseArmor(hull),
        mounts = mountList,
    })
    local rbComp = assert(entity:get(PhysicsComponents.RigidBody))
    local rb = rbComp:getRigidBody() --[[@as HeadlessRigidBody]]
    local loadout = entity:get(ConstructComponents.Loadout) --[[@as LoadoutComponent]]
    local flight = entity:get(ConstructComponents.ShipFlightControl) --[[@as ShipFlightControlComponent]]
    local def = entity:get(ConstructComponents.Defense) --[[@as DefenseComponent]]
    local health = entity:get(CoreComponents.Health) --[[@as HealthComponent]]

    if opts.rangeMult and opts.rangeMult ~= 1.0 then
        loadout.stats.weaponRange = opts.rangeMult
    end
    if opts.trackMult and opts.trackMult ~= 1.0 then
        loadout.stats.weaponTracking = opts.trackMult
    end
    if opts.fireControlRange and opts.fireControlRange ~= 1.0 then
        flight.fireControlRange = opts.fireControlRange
    end
    if opts.fireControlTrack and opts.fireControlTrack ~= 1.0 then
        flight.fireControlTrack = opts.fireControlTrack
    end
    if opts.chaffStrength and opts.chaffStrength > 0 then
        flight.chaffStrength = opts.chaffStrength
    end

    return {
        entity = entity,
        rb = rb,
        loadout = loadout,
        flight = flight,
        health = health,
        hull = hull,
        class = hull.class,
        wep = wep,
        mounts = mounts,
        hp = hull.stats.maxHealth,
        def = def,
        cap = hull.capacitor.maxCharge,
        capMax = hull.capacitor.maxCharge,
        capRate = hull.capacitor.chargeRate,
        speed = HULL_COMBAT_SPEED[hull.class] or 0.5,
        cooldown = 0,
        shots = 0,
        hits = 0,
        totalDmg = 0,
        attackAction = nil,
        npcRecord = nil,
    }
end

--- Destroy a duel ship's ECS entity and clear any AbilitySystem timers.
---@param ship DuelShipState
local function destroyDuelShip(ship)
    if ship.attackAction and ship.npcRecord then
        ship.attackAction:onStop(ship.npcRecord)
    end
    AbilitySystem:clearShip(ship.entity)
    if ship.entity and ship.entity:isValid() then
        Registry:destroyEntity(ship.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
end

--- Evaluate live `TurretHitModel.hitChance` for a configured attacker and defender
--- at separation `dist` and tangential speed `vOrbit`.
---@param att DuelShipState
---@param tgt DuelShipState
---@param dist number
---@param vOrbit number
---@return number chance, number bonusScale, string lockTag, string rangeBand
local function evaluateHitChance(att, tgt, dist, vOrbit)
    setRelativeKinematics(att.rb, tgt.rb, dist, vOrbit)
    return TurretHitModel.hitChance(att.entity, tgt.entity, att.wep.maxRangeGU, att.wep.profile.tracking, att.wep.profile)
end

--- Drive live `AbilitySystem` active combat abilities for a duel ship.
---@param ship DuelShipState
---@param dist number
---@param game HeadlessMockGame
local function stepDuelAbilities(ship, dist, game)
    local shdMax = ship.def:getMaxShield()
    local shdCur = ship.def:getCurrentShield()
    local shdFrac = shdMax > 0 and (shdCur / shdMax) or 0
    local hpFrac = ship.hull.stats.maxHealth > 0 and (ship.hp / ship.hull.stats.maxHealth) or 1

    if shdMax > 0 and shdFrac < 0.75 and AbilitySystem:isReady(ship.entity, "chaff") then
        AbilitySystem:trigger(ship.entity, "chaff", game --[[@as Meridian]], DUEL_ABILITIES.chaff)
    end
    if shdMax > 0 and shdFrac < 0.45 and AbilitySystem:isReady(ship.entity, "shieldBoost") then
        AbilitySystem:trigger(ship.entity, "shieldBoost", game --[[@as Meridian]], DUEL_ABILITIES.shieldBoost)
    end
    if ((shdMax > 0 and shdFrac < 0.20) or hpFrac < 0.65)
        and AbilitySystem:isReady(ship.entity, "damageBarrier")
    then
        AbilitySystem:trigger(ship.entity, "damageBarrier", game --[[@as Meridian]], DUEL_ABILITIES.damageBarrier)
    end
    if dist > ship.wep.optimalGU * 0.9 and AbilitySystem:isReady(ship.entity, "fireControl") then
        AbilitySystem:trigger(ship.entity, "fireControl", game --[[@as Meridian]], DUEL_ABILITIES.fireControl)
    end
    if dist <= ship.wep.maxRangeGU and AbilitySystem:isReady(ship.entity, "weaponOverclock") then
        AbilitySystem:trigger(ship.entity, "weaponOverclock", game --[[@as Meridian]], DUEL_ABILITIES.weaponOverclock)
    end
end

--- Attach a live `Modules.NPC.Actions.Attack` instance to drive heavy NPC brace
--- mitigation (`flight.damageBarrierMult`) on L/C ships.
---@param ship DuelShipState
---@param targetEntity Entity
---@param ctx NpcSystem
local function attachHeavyBrace(ship, targetEntity, ctx)
    if ship.class ~= "L" and ship.class ~= "C" then return end
    ---@type NpcAttack
    local action = NpcAttack(targetEntity)
    local rawRecord = {
        entity = ship.entity,
        pilot = {
            setGoal = function() end,
            currentAction = function() return action end,
            popAction = function(_, rec)
                action:onStop(rec)
            end,
        },
    }
    local record = rawRecord --[[@as NpcRecord]]
    action:onStart(record, ctx)
    ship.attackAction = action
    ship.npcRecord = record
end

--- Simulate one 1v1 duel between (hullA, wepA) and (hullB, wepB).
--- Both ships start at `startDistGU` and maneuver toward their weapon's
--- preferred orbit range while orbiting tangentially at their combat speed.
---@param hullA HullDefinition
---@param wepA DuelWeaponEntry
---@param hullB HullDefinition
---@param wepB DuelWeaponEntry
---@param verbose? boolean
---@param startDistGU? number
---@param opts? DuelOptions
---@return string, number
local function simulateDuel(hullA, wepA, hullB, wepB, verbose, startDistGU, opts)
    opts = opts or {}
    local dt = 0.05
    local maxTime = 180.0
    local mountsA, mountsB = 2, 2 -- 1 symmetric pair of the tested weapon

    local a = makeDuelShip(hullA, wepA, mountsA, opts)
    local b = makeDuelShip(hullB, wepB, mountsB, opts)

    local mockGame = (opts.abilities or opts.brace) and combat.makeMockGame({ seed = 42 }) or nil
    ---@type NpcSystem|nil
    local braceCtx = nil
    if opts.brace then
        local rawCtx = {
            game = mockGame,
            rng = {
                getUniform = function() return math.random() end,
                getUniformRange = function(_, lo, hi) return lo + math.random() * (hi - lo) end,
            },
            ---@param ent Entity
            ---@return Position|nil
            positionOf = function(_, ent)
                local rbCmp = ent:get(PhysicsComponents.RigidBody)
                local body = rbCmp and rbCmp:getRigidBody()
                return body and body:getPos() or nil
            end,
            isAlive = function(_, ent) return ent ~= nil and ent:isValid() end,
            canSee = function() return true end,
            distance = function() return 0 end,
        }
        braceCtx = rawCtx --[[@as NpcSystem]]
        attachHeavyBrace(a, b.entity, braceCtx)
        attachHeavyBrace(b, a.entity, braceCtx)
    end

    local rangeScaleA = a.loadout:getStat("weaponRange", 1.0) * (a.flight.fireControlRange or 1.0)
    local rangeScaleB = b.loadout:getStat("weaponRange", 1.0) * (b.flight.fireControlRange or 1.0)
    local prefA = wepA.prefRangeGU * rangeScaleA
    local prefB = wepB.prefRangeGU * rangeScaleB

    local dist = startDistGU or Math.Clamp((prefA + prefB) * 0.5, 2.5, 9.5)
    local t = 0
    local sumDist, steps = 0, 0
    ---@type PendingDuelShot[]
    local pendingShots = {}

    ---@param att DuelShipState
    ---@param tgt DuelShipState
    ---@param rawDmg number
    ---@param profile WeaponClassProfile
    local function deliverDamage(att, tgt, rawDmg, profile)
        if tgt.hp <= 0 then return end
        local barrierMult = tgt.flight.damageBarrierMult or 1.0
        local hullDmg, absorbed = tgt.def:applyDamage(rawDmg * barrierMult, profile, tgt.class)
        tgt.hp = tgt.hp - hullDmg
        tgt.health:setCurrentHealth(math.max(0, tgt.hp))
        att.totalDmg = att.totalDmg + hullDmg + absorbed
    end

    ---@param att DuelShipState
    ---@param tgt DuelShipState
    local function stepFire(att, tgt)
        att.cooldown = att.cooldown - dt
        if att.cooldown > 0 then return end
        local effRangeScale = att.loadout:getStat("weaponRange", 1.0) * (att.flight.fireControlRange or 1.0)
        if dist > att.wep.maxRangeGU * effRangeScale then return end
        local cost = (att.wep.def.capacitorCost or 0) * att.mounts
        if att.cap < cost then return end

        att.cap = att.cap - cost
        att.cooldown = att.wep.cycleTime

        -- Relative tangential speed: both orbit, with partial angular cancellation
        local vOrbit = math.sqrt(tgt.speed * tgt.speed + (att.speed * 0.45) ^ 2)
        setRelativeKinematics(att.rb, tgt.rb, dist, vOrbit)
        local overclockMult = att.flight.weaponOverclockDmg or 1.0
        local travelDelay = (opts.travelTime and att.wep.projectileSpeedGU > 0)
            and (dist / att.wep.projectileSpeedGU) or 0

        for _ = 1, att.mounts do
            att.shots = att.shots + 1
            local hit, mult = TurretHitModel.roll(
                att.entity, tgt.entity, att.wep.maxRangeGU, att.wep.profile.tracking, att.wep.profile
            )
            if hit then
                att.hits = att.hits + 1
                local raw = att.wep.shotDamage * mult * overclockMult
                local ramp, rampTime = att.wep.def.ramp, att.wep.def.rampTime
                if ramp and rampTime then -- a beam that grows on one target (BeamSystem)
                    att.rampFrom = att.rampFrom or t
                    raw = raw * (1 + (ramp - 1) * math.min(1, (t - att.rampFrom) / rampTime))
                end
                if travelDelay > 0 then
                    pendingShots[#pendingShots + 1] = {
                        impactTime = t + travelDelay,
                        rawDmg = raw,
                        profile = att.wep.profile,
                        att = att,
                        tgt = tgt,
                    }
                else
                    deliverDamage(att, tgt, raw, att.wep.profile)
                end
            end
        end
    end

    while t < maxTime and a.hp > 0 and b.hp > 0 do
        t = t + dt
        steps = steps + 1
        sumDist = sumDist + dist
        if mockGame then mockGame.simTime = t end

        -- Range control: each ship pushes/pulls distance toward its preferred range.
        local errA = prefA - dist
        local errB = prefB - dist
        local radA = Math.Clamp(errA * 0.5, -1, 1) * a.speed * 0.65
        local radB = Math.Clamp(errB * 0.5, -1, 1) * b.speed * 0.65
        dist = math.max(0.6, dist + (radA + radB) * dt)

        -- Regen shields & capacitor
        a.def:update(dt)
        b.def:update(dt)
        a.cap = math.min(a.capMax, a.cap + a.capRate * dt)
        b.cap = math.min(b.capMax, b.cap + b.capRate * dt)

        -- Optional live AbilitySystem & heavy NPC brace ticks
        if opts.abilities and mockGame then
            AbilitySystem:update(a.entity, dt)
            AbilitySystem:update(b.entity, dt)
            stepDuelAbilities(a, dist, mockGame)
            stepDuelAbilities(b, dist, mockGame)
        end
        if opts.brace and braceCtx then
            setRelativeKinematics(a.rb, b.rb, dist, 0)
            if a.attackAction and a.npcRecord then
                a.attackAction:onUpdate(a.npcRecord, braceCtx, dt)
            end
            if b.attackAction and b.npcRecord then
                b.attackAction:onUpdate(b.npcRecord, braceCtx, dt)
            end
            if not opts.abilities then
                AbilitySystem:update(a.entity, dt)
                AbilitySystem:update(b.entity, dt)
            end
        end

        -- Deliver any in-flight projectiles reaching their impact time
        if #pendingShots > 0 then
            local writeIdx = 1
            for idx = 1, #pendingShots do
                local shot = pendingShots[idx]
                if t >= shot.impactTime then
                    deliverDamage(shot.att, shot.tgt, shot.rawDmg, shot.profile)
                else
                    pendingShots[writeIdx] = shot
                    writeIdx = writeIdx + 1
                end
            end
            for idx = writeIdx, #pendingShots do
                pendingShots[idx] = nil
            end
        end

        -- Fire weapons
        stepFire(a, b)
        stepFire(b, a)
    end

    local winner = "draw"
    if a.hp > 0 and b.hp <= 0 then winner = "A"
    elseif b.hp > 0 and a.hp <= 0 then winner = "B"
    else
        -- Timeout tiebreak by remaining % effective HP
        local pctA = (a.hp + a.def:getCurrentShield()) / (a.hull.stats.maxHealth + a.hull.stats.maxShield)
        local pctB = (b.hp + b.def:getCurrentShield()) / (b.hull.stats.maxHealth + b.hull.stats.maxShield)
        if pctA > pctB + 0.02 then winner = "A"
        elseif pctB > pctA + 0.02 then winner = "B" end
    end

    if verbose then
        local avgKm = (sumDist / math.max(1, steps)) * 10
        print(string.format("  Winner: %s  |  TTK: %.1fs  |  Avg Range: %.1f km", winner, t, avgKm))
        print(string.format("  A (%s %s): HP %.0f/%.0f, Shd %.0f/%.0f, Hit %.0f%% (%d/%d), EffDPS %.1f",
            a.hull.name, a.wep.short, math.max(0, a.hp), a.hull.stats.maxHealth,
            a.def:getCurrentShield(), a.hull.stats.maxShield,
            100 * a.hits / math.max(1, a.shots), a.hits, a.shots, a.totalDmg / math.max(0.1, t)))
        print(string.format("  B (%s %s): HP %.0f/%.0f, Shd %.0f/%.0f, Hit %.0f%% (%d/%d), EffDPS %.1f",
            b.hull.name, b.wep.short, math.max(0, b.hp), b.hull.stats.maxHealth,
            b.def:getCurrentShield(), b.hull.stats.maxShield,
            100 * b.hits / math.max(1, b.shots), b.hits, b.shots, b.totalDmg / math.max(0.1, t)))
    end

    destroyDuelShip(a)
    destroyDuelShip(b)
    return winner, t
end

local ENGAGE_RANGES = { 2.5, 5.5, 9.0 } -- Close (25 km), Mid (55 km), Long (90 km)

---@param hullA HullDefinition
---@param wepA DuelWeaponEntry
---@param hullB HullDefinition
---@param wepB DuelWeaponEntry
---@param trials integer
---@param opts? DuelOptions
---@return number, number
local function runMatchup(hullA, wepA, hullB, wepB, trials, opts)
    local winsA, winsB, draws, sumT = 0, 0, 0, 0
    for i = 1, trials do
        math.randomseed(10000 + i * 7919)
        local startDist = ENGAGE_RANGES[((i - 1) % #ENGAGE_RANGES) + 1]
        local w, t = simulateDuel(hullA, wepA, hullB, wepB, false, startDist, opts)
        if w == "A" then winsA = winsA + 1
        elseif w == "B" then winsB = winsB + 1
        else draws = draws + 1 end
        sumT = sumT + t
    end
    return (winsA + draws * 0.5) / trials, sumT / trials
end

---@class (exact) DuelCliConfig
---@field trials integer
---@field onlyHull string|nil
---@field duelA string|nil
---@field duelB string|nil
---@field duelClass string|nil
---@field opts DuelOptions

---@param argv string[]
---@return DuelCliConfig
local function parseArgs(argv)
    ---@type DuelCliConfig
    local cfg = {
        trials = 24,
        onlyHull = nil,
        duelA = nil,
        duelB = nil,
        duelClass = nil,
        opts = {},
    }
    local i = 1
    while i <= #argv do
        local flag = argv[i]
        if flag == "--trials" and argv[i + 1] then
            cfg.trials = math.max(1, tonumber(argv[i + 1]) or 24)
            i = i + 2
        elseif flag == "--hull" and argv[i + 1] then
            cfg.onlyHull = argv[i + 1]:upper()
            i = i + 2
        elseif flag == "--duel" and argv[i + 1] and argv[i + 2] then
            cfg.duelA = argv[i + 1]
            cfg.duelB = argv[i + 2]
            local nextArg = argv[i + 3]
            if nextArg and not nextArg:match("^%-%-") then
                cfg.duelClass = nextArg:upper()
                i = i + 4
            else
                cfg.duelClass = "M"
                i = i + 3
            end
        elseif flag == "--range-mult" and argv[i + 1] then
            cfg.opts.rangeMult = tonumber(argv[i + 1]) or 1.0
            i = i + 2
        elseif flag == "--track-mult" and argv[i + 1] then
            cfg.opts.trackMult = tonumber(argv[i + 1]) or 1.0
            i = i + 2
        elseif flag == "--fc-range" and argv[i + 1] then
            cfg.opts.fireControlRange = tonumber(argv[i + 1]) or 1.0
            i = i + 2
        elseif flag == "--fc-track" and argv[i + 1] then
            cfg.opts.fireControlTrack = tonumber(argv[i + 1]) or 1.0
            i = i + 2
        elseif flag == "--chaff" and argv[i + 1] then
            cfg.opts.chaffStrength = tonumber(argv[i + 1]) or 0.0
            i = i + 2
        elseif flag == "--abilities" then
            cfg.opts.abilities = true
            i = i + 1
        elseif flag == "--brace" then
            cfg.opts.brace = true
            i = i + 1
        elseif flag == "--travel-time" then
            cfg.opts.travelTime = true
            i = i + 1
        else
            i = i + 1
        end
    end
    return cfg
end

-- When loaded via `require("weapon-duel-sim")` from a test suite, export API
-- without running the CLI report.
if debug.getinfo(3) ~= nil then
    return {
        WEAPON_CATALOG = WEAPON_CATALOG,
        WEAPON_BY_SHORT = WEAPON_BY_SHORT,
        getHullByClass = getHullByClass,
        makeDuelShip = makeDuelShip,
        destroyDuelShip = destroyDuelShip,
        evaluateHitChance = evaluateHitChance,
        simulateDuel = simulateDuel,
        runMatchup = runMatchup,
        parseArgs = parseArgs,
    }
end

-- ---------------------------------------------------------------------------
-- CLI execution
-- ---------------------------------------------------------------------------
---@type string[]
local args = { ... }
local cli = parseArgs(args)
local trials = cli.trials
local onlyHull = cli.onlyHull
local duelA, duelB, duelClass = cli.duelA, cli.duelB, cli.duelClass
local duelOpts = cli.opts

-- Single verbose duel mode
if duelA and duelB then
    local wA = assert(WEAPON_BY_SHORT[duelA:lower()], "Unknown weapon: " .. duelA)
    local wB = assert(WEAPON_BY_SHORT[duelB:lower()], "Unknown weapon: " .. duelB)
    local hull = getHullByClass(duelClass or "M")
    print(string.format("=== Verbose Duel: %s (%s) — %s vs %s ===", hull.name, duelClass, wA.short, wB.short))
    math.randomseed(42)
    simulateDuel(hull, wA, hull, wB, true, nil, duelOpts)
    os.exit(0)
end

-- 1. Print Weapon Spec Table
print("========================================================================================")
print("MERIDIAN HEADLESS WEAPON DUELING TESTBED")
print("========================================================================================")
print(string.format("%-8s %-4s %7s %7s %7s %8s %6s %6s %6s %7s",
    "Weapon", "Size", "RawDPS", "Cycle", "Cap/s", "Opt(km)", "Track", "ShdM", "ArmM", "Special"))
print(string.rep("-", 88))
for _, w in ipairs(WEAPON_CATALOG) do
    local spec = w.profile.guided and "Guided" or (w.profile.antiSwarm and "Anti-S" or "-")
    print(string.format("%-8s %-4s %7.1f %6.2fs %7.1f %8.0f %6.2f %5.2fx %5.2fx %7s",
        w.short, w.size:upper(), w.rawDps, w.cycleTime, w.capPerSec,
        w.profile.optimalM / 1000, w.profile.tracking,
        w.profile.shieldMult, w.profile.armorMult, spec))
end
print("")

-- 2. Round-Robin Matrices per Hull Class
local classes = onlyHull and { onlyHull } or { "S", "M", "L", "C" }
for _, cls in ipairs(classes) do
    local hull = getHullByClass(cls)
    local maxMount = maxMountSizeForHull(hull)
    ---@type DuelWeaponEntry[]
    local eligible = {}
    for _, w in ipairs(WEAPON_CATALOG) do
        if (MOUNT_ORDER[w.size] or 1) <= maxMount then
            eligible[#eligible + 1] = w
        end
    end

    print(string.format("=== CLASS %s: %s (HP %.0f, Shd %.0f, Reg %.0f/s, Arm %.1f, Cap %.0f+%.0f/s, Spd %.2f) ===",
        cls, hull.name, hull.stats.maxHealth, hull.stats.maxShield, hull.stats.shieldRegen,
        hullBaseArmor(hull), hull.capacitor.maxCharge, hull.capacitor.chargeRate, HULL_COMBAT_SPEED[cls]))

    -- Header
    local hdr = string.format("%-8s", "Row\\Col")
    for _, w in ipairs(eligible) do hdr = hdr .. string.format(" %7s", w.short) end
    hdr = hdr .. " |  AvgWin%   Status"
    print(hdr)
    print(string.rep("-", #hdr))

    for _, wA in ipairs(eligible) do
        local line = string.format("%-8s", wA.short)
        local sumWr, count = 0, 0
        for _, wB in ipairs(eligible) do
            if wA == wB then
                line = line .. string.format(" %7s", "---")
            else
                local wr = runMatchup(hull, wA, hull, wB, trials, duelOpts)
                sumWr = sumWr + wr
                count = count + 1
                line = line .. string.format(" %6.0f%%", wr * 100)
            end
        end
        local avg = count > 0 and (sumWr / count * 100) or 50
        local status = avg >= 72 and "OVERPOWERED" or (avg <= 28 and "WEAK" or "balanced")
        print(string.format("%s |  %6.1f%%   %s", line, avg, status))
    end
    print("")
end

-- 3. Cross-Class RPS Check (does size-class / weapon-class rock-paper-scissors hold?)
if not onlyHull then
    print("=== CROSS-CLASS RPS CHECKS (A vs B, % Win Rate for A & Avg TTK) ===")
    local checks = {
        { "S", "Flak",   "S", "Bolt",   "Flak anti-swarm screen vs Bolt interceptor" },
        { "S", "Plasma", "L", "Rail",   "Agile S Plasma orbiter vs L Railgun sniper" },
        { "L", "Flak",   "S", "Plasma", "L Flak anti-fighter vs S Plasma orbiter" },
        { "M", "Rocket", "S", "Bolt",   "M Guided Rocket vs evasive S Bolt" },
        { "L", "Rail",   "L", "Beam",   "L Armor-piercing Rail vs L Shield-shred Beam" },
        { "C", "Sunspr", "C", "Rail",   "C Sunspear Capital Laser vs C Railgun" },
        { "C", "Sunspr", "S", "Plasma", "C Sunspear tracking penalty vs S orbiter" },
    }
    for _, c in ipairs(checks) do
        local hA, wA = getHullByClass(c[1]), WEAPON_BY_SHORT[c[2]:lower()]
        local hB, wB = getHullByClass(c[3]), WEAPON_BY_SHORT[c[4]:lower()]
        local wr, ttk = runMatchup(hA, wA, hB, wB, trials, duelOpts)
        print(string.format("  %-14s vs %-14s -> %5.0f%% (TTK %4.1fs)  [%s]",
            c[1] .. " " .. c[2], c[3] .. " " .. c[4], wr * 100, ttk, c[5]))
    end

    print("\n=== SAME-MOUNT-TIER RPS SUMMARY ===")
    local tiers = {
        { label = "S-Mount (on S Harpy)",       hull = "S", list = { "Flak", "Bolt" } },
        { label = "M-Mount (on M Manticore)",   hull = "M", list = { "Beam", "Plasma", "Rocket" } },
        { label = "L-Mount (on L Hydra)",       hull = "L", list = { "Rail", "Torp" } },
        { label = "L/C-Mount (on C Leviathan)", hull = "C", list = { "Rail", "Torp", "Sunspr" } },
    }
    for _, tier in ipairs(tiers) do
        local hull = getHullByClass(tier.hull)
        print(string.format("  %s:", tier.label))
        for _, nameA in ipairs(tier.list) do
            local wA = WEAPON_BY_SHORT[nameA:lower()]
            ---@type string[]
            local parts = {}
            local sum, cnt = 0, 0
            for _, nameB in ipairs(tier.list) do
                if nameA ~= nameB then
                    local wB = WEAPON_BY_SHORT[nameB:lower()]
                    local wr = runMatchup(hull, wA, hull, wB, trials, duelOpts)
                    sum = sum + wr
                    cnt = cnt + 1
                    parts[#parts + 1] = string.format("vs %s %.0f%%", nameB, wr * 100)
                end
            end
            print(string.format("    %-8s avg %5.1f%%  (%s)", nameA, (sum / math.max(1, cnt)) * 100, table.concat(parts, ", ")))
        end
    end

    -- 4. Multi-mount / Keystone / N-vs-1 Fleet Simulator
    --- Assert that every weapon in `mountsSpec` legally fits an available socket
    --- on `hull` according to `WeaponMountSizing:fits` (each mirrored socket
    --- pair provides 2 physical mounts).
    ---@param hull HullDefinition
    ---@param mountsSpec { wep: string, count?: integer }[]
    local function assertLoadoutFitsHull(hull, mountsSpec)
        ---@type string[]
        local available = {}
        for _, s in ipairs(hull.sockets or {}) do
            available[#available + 1] = s.mountSizeClass
            available[#available + 1] = s.mountSizeClass
        end
        table.sort(available, function(a, b)
            return (WeaponMountSizing:order(a) or 0) < (WeaponMountSizing:order(b) or 0)
        end)
        ---@type { wep: DuelWeaponEntry, size: string }[]
        local requested = {}
        for _, m in ipairs(mountsSpec) do
            ---@type DuelWeaponEntry
            local w = assert(WEAPON_BY_SHORT[m.wep:lower()], "Unknown weapon in fleet spec: " .. tostring(m.wep))
            ---@type string
            local wSize = w.def.mountSizeClass or w.size or "s"
            for _ = 1, (m.count or 2) do
                requested[#requested + 1] = { wep = w, size = wSize }
            end
        end
        -- Assign largest weapons first so greedy matching is exact for a total order.
        table.sort(requested, function(a, b)
            return (WeaponMountSizing:order(a.size) or 0) > (WeaponMountSizing:order(b.size) or 0)
        end)
        ---@type boolean[]
        local used = {}
        for _, req in ipairs(requested) do
            local placed = false
            for idx, mountSize in ipairs(available) do
                if not used[idx] and WeaponMountSizing:fits(mountSize, req.size) then
                    used[idx] = true
                    placed = true
                    break
                end
            end
            assert(placed, string.format(
                "Illegal loadout on %s (%s): weapon %s (size %s) does not fit any available socket",
                hull.name, hull.class, req.wep.short, tostring(req.size)))
        end
    end

    -- Point-defense interception model (mirrored from ProjectileSystem.PD_CONFIG)
    local PD_COOLDOWN = 1.6
    local PD_INTERCEPT_CHANCE = 0.45

    ---@param hull HullDefinition
    ---@param mountsSpec { wep: string, count?: integer }[]
    ---@param mods? table<string, number>
    ---@return FleetShipState
    local function makeFleetShip(hull, mountsSpec, mods)
        assertLoadoutFitsHull(hull, mountsSpec)
        mods = mods or {}
        local maxHp = hull.stats.maxHealth * (mods.maxHealth or 1)
        local maxShd = hull.stats.maxShield * (mods.maxShield or 1)
        local regen = hull.stats.shieldRegen * (mods.shieldRegen or 1)
        local armor = hullBaseArmor(hull) + (mods.armor or 0)
        ---@type { wep: DuelWeaponEntry, cd: number }[]
        local weapons = {}
        ---@type WeaponDefinition[]
        local fittedDefs = {}
        ---@type number[]
        local pdCds = {}
        ---@type { mountId: string, sizeClass: string, weaponId: integer }[]
        local mountList = {}
        local antiSwarmCount = 0
        local rangeMult = (mods.weaponRange or 1) * (duelOpts.rangeMult or 1)
        local trackMult = (mods.weaponTracking or 1) * (duelOpts.trackMult or 1)
        local mountIdx = 0
        for _, m in ipairs(mountsSpec) do
            ---@type DuelWeaponEntry
            local w = WEAPON_BY_SHORT[m.wep:lower()]
            for _ = 1, (m.count or 2) do
                mountIdx = mountIdx + 1
                weapons[#weapons + 1] = { wep = w, cd = 0 }
                fittedDefs[#fittedDefs + 1] = w.def
                mountList[#mountList + 1] = {
                    mountId = "fm_" .. mountIdx,
                    sizeClass = w.size,
                    weaponId = w.enumId,
                }
                if w.profile and w.profile.antiSwarm then
                    pdCds[#pdCds + 1] = 0
                    antiSwarmCount = antiSwarmCount + 1
                end
            end
        end
        local entity = combat.makeMockShip({
            name = hull.name,
            hullClass = hull.class,
            sizeClass = CLASS_TO_SIZE[hull.class] or Enums.Target.SizeClass.Medium,
            health = maxHp,
            shield = maxShd,
            shieldRegen = regen,
            armor = armor,
            mounts = mountList,
        })
        local rbComp = assert(entity:get(PhysicsComponents.RigidBody))
        local rb = rbComp:getRigidBody() --[[@as HeadlessRigidBody]]
        local loadout = entity:get(ConstructComponents.Loadout) --[[@as LoadoutComponent]]
        local flight = entity:get(ConstructComponents.ShipFlightControl) --[[@as ShipFlightControlComponent]]
        local def = entity:get(ConstructComponents.Defense) --[[@as DefenseComponent]]
        local health = entity:get(CoreComponents.Health) --[[@as HealthComponent]]

        if rangeMult ~= 1.0 then loadout.stats.weaponRange = rangeMult end
        if trackMult ~= 1.0 then loadout.stats.weaponTracking = trackMult end
        if duelOpts.fireControlRange and duelOpts.fireControlRange ~= 1.0 then
            flight.fireControlRange = duelOpts.fireControlRange
        end
        if duelOpts.fireControlTrack and duelOpts.fireControlTrack ~= 1.0 then
            flight.fireControlTrack = duelOpts.fireControlTrack
        end
        if duelOpts.chaffStrength and duelOpts.chaffStrength > 0 then
            flight.chaffStrength = duelOpts.chaffStrength
        end

        local prefRangeGU = LoadoutRangePolicy.preferredOrbitRange(fittedDefs, rangeMult) or 4.0
        return {
            entity = entity,
            rb = rb,
            loadout = loadout,
            flight = flight,
            health = health,
            hull = hull,
            class = hull.class,
            hp = maxHp,
            def = def,
            cap = hull.capacitor.maxCharge,
            capMax = hull.capacitor.maxCharge,
            capRate = hull.capacitor.chargeRate,
            speed = (HULL_COMBAT_SPEED[hull.class] or 0.5) * (mods.thrust or 1),
            dmgMult = mods.weaponDamage or 1,
            rangeMult = rangeMult,
            trackMult = trackMult,
            prefRangeGU = prefRangeGU,
            antiSwarmCount = antiSwarmCount,
            weapons = weapons,
            pdCds = pdCds,
        }
    end

    ---@param hullA HullDefinition
    ---@param specA { wep: string, count?: integer }[]
    ---@param countA integer
    ---@param modsA table<string, number>|nil
    ---@param hullB HullDefinition
    ---@param specB { wep: string, count?: integer }[]
    ---@param countB integer
    ---@param modsB table<string, number>|nil
    ---@param startDistGU? number
    ---@return string, number, integer
    local function simFleetBattle(hullA, specA, countA, modsA, hullB, specB, countB, modsB, startDistGU)
        local dt, maxTime = 0.05, 600.0
        ---@type FleetShipState[], FleetShipState[]
        local teamA, teamB = {}, {}
        for i = 1, countA do teamA[i] = makeFleetShip(hullA, specA, modsA) end
        for i = 1, countB do teamB[i] = makeFleetShip(hullB, specB, modsB) end

        local dist = startDistGU or 5.5
        local t = 0
        ---@param team FleetShipState[]
        ---@return FleetShipState|nil
        local function aliveFirst(team)
            for _, s in ipairs(team) do if s.hp > 0 then return s end end
            return nil
        end
        ---@param s FleetShipState
        local function tickShipTimers(s)
            for m = 1, #s.pdCds do
                if s.pdCds[m] > 0 then
                    s.pdCds[m] = math.max(0, s.pdCds[m] - dt)
                end
            end
        end
        ---@param tgt FleetShipState
        ---@return boolean intercepted
        local function tryPointDefenseIntercept(tgt)
            local cds = tgt.pdCds
            if not cds or #cds == 0 then return false end
            for m = 1, #cds do
                if cds[m] <= 0 then
                    cds[m] = PD_COOLDOWN
                    return math.random() < PD_INTERCEPT_CHANCE
                end
            end
            return false
        end
        ---@param att FleetShipState
        ---@param tgt FleetShipState
        local function fireShip(att, tgt)
            local effRangeScale = att.loadout:getStat("weaponRange", 1.0) * (att.flight.fireControlRange or 1.0)
            local kinematicsSet = false
            for _, slot in ipairs(att.weapons) do
                slot.cd = slot.cd - dt
                if slot.cd <= 0 and dist <= slot.wep.maxRangeGU * effRangeScale then
                    local cost = slot.wep.def.capacitorCost or 0
                    if att.cap >= cost then
                        att.cap = att.cap - cost
                        slot.cd = slot.wep.cycleTime
                        -- Flak point-defense interception against incoming guided ordnance
                        -- (intercepted shots deal zero hull or shield damage)
                        if not (slot.wep.profile.guided and tryPointDefenseIntercept(tgt)) then
                            if not kinematicsSet then
                                local vOrbit = math.sqrt(tgt.speed * tgt.speed + (att.speed * 0.45) ^ 2)
                                setRelativeKinematics(att.rb, tgt.rb, dist, vOrbit)
                                kinematicsSet = true
                            end
                            local hit, mult = TurretHitModel.roll(
                                att.entity, tgt.entity, slot.wep.maxRangeGU,
                                slot.wep.profile.tracking, slot.wep.profile
                            )
                            if hit then
                                local raw = slot.wep.shotDamage * att.dmgMult * mult
                                local barrierMult = tgt.flight.damageBarrierMult or 1.0
                                local hullDmg = tgt.def:applyDamage(raw * barrierMult, slot.wep.profile, tgt.class)
                                tgt.hp = tgt.hp - hullDmg
                                tgt.health:setCurrentHealth(math.max(0, tgt.hp))
                            end
                        end
                    end
                end
            end
        end

        while t < maxTime do
            local leadA, leadB = aliveFirst(teamA), aliveFirst(teamB)
            if not leadA or not leadB then break end
            t = t + dt
            local errA = leadA.prefRangeGU - dist
            local errB = leadB.prefRangeGU - dist
            local radA = Math.Clamp(errA * 0.5, -1, 1) * leadA.speed * 0.65
            local radB = Math.Clamp(errB * 0.5, -1, 1) * leadB.speed * 0.65
            dist = math.max(0.6, dist + (radA + radB) * dt)

            for _, s in ipairs(teamA) do
                if s.hp > 0 then
                    tickShipTimers(s)
                    s.def:update(dt)
                    s.cap = math.min(s.capMax, s.cap + s.capRate * dt)
                    local tgt = aliveFirst(teamB)
                    if tgt then fireShip(s, tgt) end
                end
            end
            for _, s in ipairs(teamB) do
                if s.hp > 0 then
                    tickShipTimers(s)
                    s.def:update(dt)
                    s.cap = math.min(s.capMax, s.cap + s.capRate * dt)
                    local tgt = aliveFirst(teamA)
                    if tgt then fireShip(s, tgt) end
                end
            end
        end
        local aUp, bUp = 0, 0
        for _, s in ipairs(teamA) do
            if s.hp > 0 then aUp = aUp + 1 end
            Registry:destroyEntity(s.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        for _, s in ipairs(teamB) do
            if s.hp > 0 then bUp = bUp + 1 end
            Registry:destroyEntity(s.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        if aUp > 0 and bUp == 0 then return "A", t, aUp
        elseif bUp > 0 and aUp == 0 then return "B", t, bUp
        else return "draw", t, aUp end
    end

    ---@param hullA HullDefinition
    ---@param specA { wep: string, count?: integer }[]
    ---@param countA integer
    ---@param modsA table<string, number>|nil
    ---@param hullB HullDefinition
    ---@param specB { wep: string, count?: integer }[]
    ---@param countB integer
    ---@param modsB table<string, number>|nil
    ---@param nTrials integer
    ---@return number, number
    local function fleetWinRate(hullA, specA, countA, modsA, hullB, specB, countB, modsB, nTrials)
        local winsA, sumT = 0, 0
        for i = 1, nTrials do
            math.randomseed(50000 + i * 7919)
            local d = ENGAGE_RANGES[((i - 1) % #ENGAGE_RANGES) + 1]
            local w, t = simFleetBattle(hullA, specA, countA, modsA, hullB, specB, countB, modsB, d)
            if w == "A" then winsA = winsA + 1 elseif w == "draw" then winsA = winsA + 0.5 end
            sumT = sumT + t
        end
        return winsA / nTrials, sumT / nTrials
    end

    print("\n=== CAPITAL KEYSTONE (K) RPS MATRIX (Leviathan: 2×Sunspear + 2×Rail + 4×Flak PD) ===")
    local levHull = getHullByClass("C")
    local levFit = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } }
    local keystones = {
        { name = "AegisCitadel",  mods = { armor = 10, maxShield = 1.40, shieldRegen = 1.30, thrust = 0.76 } },
        { name = "SiegeBastion",  mods = { weaponRange = 1.35, weaponDamage = 1.55, weaponTracking = 0.78, thrust = 0.85 } },
        { name = "BroadsideOvr",  mods = { armor = -10, weaponTracking = 1.25, weaponDamage = 0.95, weaponRange = 0.70, maxShield = 0.50, thrust = 1.12 } },
    }
    for _, kA in ipairs(keystones) do
        ---@type string[]
        local parts = {}
        local sum, cnt = 0, 0
        for _, kB in ipairs(keystones) do
            if kA ~= kB then
                local wr, ttk = fleetWinRate(levHull, levFit, 1, kA.mods, levHull, levFit, 1, kB.mods, trials)
                sum = sum + wr; cnt = cnt + 1
                parts[#parts + 1] = string.format("vs %-12s %3.0f%% (%.0fs)", kB.name, wr * 100, ttk)
            end
        end
        print(string.format("  %-13s avg %5.1f%%  (%s)", kA.name, sum / cnt * 100, table.concat(parts, ", ")))
    end

    print("\n=== MIXED RPS LOADOUT DUELS (L Hydra: 2×Fore + 2×Mid) ===")
    local hydraHull = getHullByClass("L")
    local mixedFits = {
        { name = "Beam+Rail",   spec = { { wep = "Beam", count = 2 },   { wep = "Rail", count = 2 } } },
        { name = "Plasma+Rail", spec = { { wep = "Plasma", count = 2 }, { wep = "Rail", count = 2 } } },
        { name = "Beam+Torp",   spec = { { wep = "Beam", count = 2 },   { wep = "Torp", count = 2 } } },
        { name = "Torp+Flak",   spec = { { wep = "Torp", count = 2 },   { wep = "Plasma", count = 2 }, { wep = "Flak", count = 2 } } },
    }
    for _, fA in ipairs(mixedFits) do
        ---@type string[]
        local parts = {}
        local sum, cnt = 0, 0
        for _, fB in ipairs(mixedFits) do
            if fA ~= fB then
                local wr = fleetWinRate(hydraHull, fA.spec, 1, nil, hydraHull, fB.spec, 1, nil, trials)
                sum = sum + wr; cnt = cnt + 1
                parts[#parts + 1] = string.format("vs %-11s %3.0f%%", fB.name, wr * 100)
            end
        end
        print(string.format("  %-12s avg %5.1f%%  (%s)", fA.name, sum / cnt * 100, table.concat(parts, ", ")))
    end

    print("\n=== FLEET-RATIO BENCHMARKS (How many smaller ships to kill 1 larger hull?) ===")
    local harpyHull = getHullByClass("S")
    local manticoreHull = getHullByClass("M")
    local ratios = {
        {
            label = "S Harpies (2×Bolt + 2×Flak) vs 1× L Hydra (2×Rail + 2×Beam + 2×Flak PD)",
            hA = harpyHull, specA = { { wep = "Bolt", count = 2 }, { wep = "Flak", count = 2 } },
            hB = hydraHull, specB = { { wep = "Rail", count = 2 }, { wep = "Beam", count = 2 }, { wep = "Flak", count = 2 } },
            ns = { 6, 8, 10, 12, 14 },
        },
        {
            label = "M Manticores (2×Plasma + 2×Beam) vs 1× L Hydra (2×Rail + 2×Beam + 2×Flak PD)",
            hA = manticoreHull, specA = { { wep = "Plasma", count = 2 }, { wep = "Beam", count = 2 } },
            hB = hydraHull,     specB = { { wep = "Rail", count = 2 },   { wep = "Beam", count = 2 }, { wep = "Flak", count = 2 } },
            ns = { 1, 2, 3, 4, 5 },
        },
        {
            label = "S Harpies (2×Bolt + 2×Flak) vs 1× C Leviathan (2×Sunspr + 2×Rail + 4×Flak PD)",
            hA = harpyHull, specA = { { wep = "Bolt", count = 2 },   { wep = "Flak", count = 2 } },
            hB = levHull,   specB = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } },
            ns = { 16, 20, 22, 24, 28 },
        },
        {
            label = "M Manticores (2×Plasma + 2×Beam) vs 1× C Leviathan (2×Sunspr + 2×Rail + 4×Flak PD)",
            hA = manticoreHull, specA = { { wep = "Plasma", count = 2 }, { wep = "Beam", count = 2 } },
            hB = levHull,       specB = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } },
            ns = { 4, 6, 8, 10, 12 },
        },
        {
            label = "L Hydras (2×Rail + 2×Beam + 2×Flak PD) vs 1× C Leviathan (2×Sunspr + 2×Rail + 4×Flak PD)",
            hA = hydraHull, specA = { { wep = "Rail", count = 2 },   { wep = "Beam", count = 2 }, { wep = "Flak", count = 2 } },
            hB = levHull,   specB = { { wep = "Sunspr", count = 2 }, { wep = "Rail", count = 2 }, { wep = "Flak", count = 4 } },
            ns = { 1, 2, 3, 4, 5 },
        },
    }
    -- Compute fitted ship cost (hull equilibrium price + T1 weapon fitting prices)
    ---@type table<integer, number>
    local weaponUnitPrice = {}
    for _, fit in ipairs(Fittings:getAll()) do
        if fit.weaponId and not fit.prize and not fit.blackMarket and not fit.line and not fit.pattern then
            local it = Items:getDefinition(fit.itemId)
            local p = it and it.startEquilibriumPrice or 0
            if p > 0 and (not weaponUnitPrice[fit.weaponId] or p < weaponUnitPrice[fit.weaponId]) then
                weaponUnitPrice[fit.weaponId] = p
            end
        end
    end
    ---@param hull HullDefinition
    ---@param spec { wep: string, count?: integer }[]
    ---@return number
    local function fittedShipCost(hull, spec)
        local hullItem = hull.item or Items:getDefinition(hull.itemId)
        local total = (hullItem and hullItem.startEquilibriumPrice) or 0
        for _, m in ipairs(spec) do
            local w = WEAPON_BY_SHORT[m.wep:lower()]
            local unitP = (w and w.enumId and weaponUnitPrice[w.enumId]) or 0
            total = total + unitP * (m.count or 2)
        end
        return total
    end

    ---@type string[]
    local parityViolations = {}
    for _, r in ipairs(ratios) do
        local costA = fittedShipCost(r.hA, r.specA)
        local costB = fittedShipCost(r.hB, r.specB)
        ---@type string[]
        local cells = {}
        for _, n in ipairs(r.ns) do
            local wr, ttk = fleetWinRate(r.hA, r.specA, n, nil, r.hB, r.specB, 1, nil, trials)
            local costRatio = costB > 0 and ((costA * n) / costB) or 0
            cells[#cells + 1] = string.format("%dx (%.2fx): %3.0f%% (%.0fs)", n, costRatio, wr * 100, ttk)
            if costRatio <= 1.0 and wr > 0.5 then
                parityViolations[#parityViolations + 1] = string.format(
                    "%dx %s (%d cr, %.2fx) defeated 1x %s (%d cr) with %.0f%% win rate",
                    n, r.hA.name, costA * n, costRatio, r.hB.name, costB, wr * 100)
            end
        end
        print(string.format("  %s [unit: %d cr vs flagship: %d cr]", r.label, costA, costB))
        print("    " .. table.concat(cells, "  |  "))
    end
    if #parityViolations > 0 then
        io.stderr:write("\nFLEET-COST PARITY VIOLATION(S):\n")
        for _, v in ipairs(parityViolations) do
            io.stderr:write("  FAIL: " .. v .. "\n")
        end
        os.exit(1)
    else
        print("\nFleet-cost parity check: PASS (every winning multi-ship fleet costs > 1.0x flagship)")
    end
end

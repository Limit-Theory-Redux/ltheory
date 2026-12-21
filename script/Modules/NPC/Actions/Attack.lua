local Action = require("Modules.NPC.Actions.Action")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")

--- Fight a ship with role-based orbital & standoff doctrines:
---   * Brawler / Interceptor (small hull or pulse/flak): fast tight orbit (16-24 km)
---   * Skirmisher (medium / laser): fluid mid-range orbit (38-52 km)
---   * Standoff / Sniper (large / capital / railgun / missile): long-range kite (68-95 km)
--- Large and capital opponents also telegraph a periodic heavy salvo (2.5s warning)
--- so players can counter with lateral boost, Mirage Shroud, or Ward Surge.
---@class NpcAttack: NpcAction
---@field target Entity
---@field leash { entity: Entity, distance: number }|nil break off beyond `distance` of `entity`
local Attack = Subclass("NpcAttack", Action, function(self, target, leash)
    self.target = target
    self.leash = leash -- { entity: Entity, distance: number } or nil
end)

local GIVE_UP_RANGE = 24.0 -- game units (240 km)
local GIVE_UP_TIME = 18.0  -- seconds out of reach before breaking off

local BRACE_SHIELD_THRESHOLD = 0.35
local BRACE_DURATION = 4.0
local BRACE_DAMAGE_MULT = 0.65
local BRACE_COOLDOWN_MIN = 18.0
local BRACE_COOLDOWN_MAX = 24.0

-- Lightweight tactical combat abilities used by heavy (L) and capital (C) NPCs.
-- Cooldowns and durations mirror res/data/modules.toml so live NPC engagements
-- feel dynamic without stalling fights.
local NPC_ABILITIES = {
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
    weaponOverclock = {
        displayName = "Fury Conduit",
        ability = { key = "weaponOverclock", cooldown = 18, duration = 3.0, magnitude = 0.65 },
    },
}

--- Evaluate tactical defensive & offensive combat ability triggers for heavy/capital NPCs.
---@param npc NpcRecord
---@param ctx NpcSystem
---@param target Entity
---@param dist number
---@param orbitRadius number
---@param braceActive number
local function updateHeavyNpcAbilities(npc, ctx, target, dist, orbitRadius, braceActive)
    local entity = npc and npc.entity
    if not entity or not entity:isValid() then return end
    local game = ctx and ctx.game or Meridian

    local defense = entity:get(ConstructComponents.Defense)
    local health = entity:get(CoreComponents.Health)
    local shdMax = defense and defense:getMaxShield() or 0
    local shdCur = defense and defense:getCurrentShield() or 0
    local shdFrac = shdMax > 0 and (shdCur / shdMax) or 0
    local hpMax = health and health:getMaxHealth() or 0
    local hpCur = health and health:getCurrentHealth() or 0
    local hpFrac = hpMax > 0 and (hpCur / hpMax) or 1

    -- Pop chaff when guided torpedoes approach or shields are under steady fire
    if AbilitySystem:isReady(entity, "chaff") then
        local incomingGuided = ProjectileSystem:hasIncomingGuided(entity, 4.0)
        if incomingGuided or (shdMax > 0 and shdFrac < 0.75) then
            AbilitySystem:trigger(entity, "chaff", game, NPC_ABILITIES.chaff)
        end
    end

    -- Trigger shield booster when shields drop below 45%
    if shdMax > 0 and shdFrac < 0.45 and AbilitySystem:isReady(entity, "shieldBoost") then
        AbilitySystem:trigger(entity, "shieldBoost", game, NPC_ABILITIES.shieldBoost)
    end

    -- Raise damage barrier when shields are nearly depleted or hull is taking damage
    if braceActive <= 0
        and ((shdMax > 0 and shdFrac < 0.15) or hpFrac < 0.65)
        and AbilitySystem:isReady(entity, "damageBarrier")
    then
        AbilitySystem:trigger(entity, "damageBarrier", game, NPC_ABILITIES.damageBarrier)
    end

    -- Engage weapon overclock burst when fighting non-player hostiles in range
    -- (against the player, the telegraphed heavy salvo below drives weaponOverclock)
    if (not game or game.playerShip ~= target)
        and dist <= orbitRadius * 1.5
        and AbilitySystem:isReady(entity, "weaponOverclock")
    then
        AbilitySystem:trigger(entity, "weaponOverclock", game, NPC_ABILITIES.weaponOverclock)
    end
end

-- NpcSystem:isFighting looks for this on the stack
Attack.isAttack = true

function Attack:getName() return "Attacking" end

local CLOSING_BURST_DURATION = 4.5
local CLOSING_BURST_COOLDOWN = 8.5

--- Pick an NPC's preferred combat engagement bands (in GU) and doctrine flags
--- based on hull size class and fitted weapons via shared LoadoutRangePolicy.
---@param npc NpcRecord
---@return number openingRadius, number innerRadius, boolean isStandoff, boolean isBrawler, boolean isHeavy
local function pickDoctrine(npc)
    local entity = npc and npc.entity
    local targetable = entity and entity:isValid() and entity:get(ConstructComponents.Targetable)
    local sz = targetable and targetable:getSizeClass() or "medium"
    local isSmall = (sz == "small" or sz == Enums.Target.SizeClass.Small)
    local isHeavy = (sz == "large" or sz == Enums.Target.SizeClass.Large
        or sz == "capital" or sz == Enums.Target.SizeClass.Capital)

    -- Evaluate all fitted mounts via shared LoadoutRangePolicy so live NPC
    -- ships match the headless combat simulator for the same loadout.
    local weapons = LoadoutRangePolicy.collectBatteryWeapons(npc and npc.battery)
    local loadout = entity and entity:isValid() and entity:get(ConstructComponents.Loadout)
    local rangeScale = loadout and loadout:getStat("weaponRange", 1.0) or 1.0
    local openingRange, innerRange, weightedOpt, isBrawler, isStandoff =
        LoadoutRangePolicy.engagementBands(weapons, rangeScale)

    if openingRange and innerRange then
        local heavyStandoff = (not isBrawler) and (isStandoff or (isHeavy and weightedOpt >= 5.5))
        return openingRange, innerRange, heavyStandoff, isBrawler, isHeavy
    end

    if isSmall then
        -- Fast close-in brawler / interceptor
        return 1.85, 1.85, false, true, false
    elseif isHeavy then
        -- Heavy broadside cruiser / capital
        return 4.8, 4.8, false, false, true
    else
        -- Mid-range laser skirmisher
        return 4.2, 4.2, false, false, false
    end
end

---@param npc NpcRecord
---@param ctx NpcSystem
function Attack:onStart(npc, ctx)
    self.openingRadius, self.innerRadius, self.isStandoff, self.isBrawler, self.isHeavy = pickDoctrine(npc)
    self.orbitRadius = self.innerRadius
    self.engagedOpening = (self.innerRadius >= self.openingRadius - 1e-3)
    self.closingBurstActive = 0
    self.closingBurstCd = 0
    self.orbitDir = (ctx.rng:getUniform() < 0.5) and 1 or -1
    self.elevPhase = ctx.rng:getUniform() * math.pi * 2
    self.rethink = 0
    self.outOfReach = 0
    self.volleyCd = self.isHeavy and ctx.rng:getUniformRange(10, 16) or 999
    self.volleyCharge = 0
    self.volleyActive = 0
    self.braceCd = 0
    self.braceActive = 0
    if ctx.game and ctx.game.playerShip and self.target == ctx.game.playerShip and ctx.game.onBountyEngaged then
        ctx.game:onBountyEngaged(npc)
    end
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param dt number
function Attack:onUpdate(npc, ctx, dt)
    local targetPos = ctx:positionOf(self.target)
    if not targetPos or not ctx:isAlive(self.target) or not ctx:canSee(npc, self.target) then
        self:finish(npc)
        return
    end

    local myPos = ctx:positionOf(npc.entity)
    if not myPos then
        self:finish(npc)
        return
    end
    local dx = myPos.x - targetPos.x
    local dy = myPos.y - targetPos.y
    local dz = myPos.z - targetPos.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)

    if self.leash then
        local anchor = ctx:positionOf(self.leash.entity)
        if not anchor or ctx:distance(npc, anchor) > self.leash.distance then
            self:finish(npc)
            return
        end
    end

    -- Periodic subtle orbit direction / elevation shift so fights stay organic
    self.rethink = self.rethink - dt
    if self.rethink <= 0 then
        self.rethink = ctx.rng:getUniformRange(8, 14)
        if ctx.rng:getUniform() < 0.30 then self.orbitDir = -self.orbitDir end
    end
    self.elevPhase = self.elevPhase + dt * 0.35

    -- Heavy and capital NPC tactical combat abilities (shieldBoost, chaff, damageBarrier, weaponOverclock)
    if self.isHeavy then
        updateHeavyNpcAbilities(npc, ctx, self.target, dist, self.orbitRadius, self.braceActive)

        -- Heavy ship defensive brace cycle when shields drop below 35%
        local flight = npc.entity:get(ConstructComponents.ShipFlightControl)
        if self.braceActive > 0 then
            self.braceActive = self.braceActive - dt
            if self.braceActive <= 0 then
                self.braceActive = 0
                if flight and not AbilitySystem:isActive(npc.entity, "damageBarrier") then
                    flight.damageBarrierMult = nil
                end
            end
        else
            if self.braceCd > 0 then
                self.braceCd = math.max(0, self.braceCd - dt)
            end
            if self.braceCd <= 0 and flight and not AbilitySystem:isActive(npc.entity, "damageBarrier") then
                local defense = npc.entity:get(ConstructComponents.Defense)
                local maxShield = defense and defense:getMaxShield() or 0
                local curShield = defense and defense:getCurrentShield() or 0
                if maxShield > 0 and curShield < maxShield * BRACE_SHIELD_THRESHOLD then
                    self.braceActive = BRACE_DURATION
                    self.braceCd = ctx.rng:getUniformRange(BRACE_COOLDOWN_MIN, BRACE_COOLDOWN_MAX)
                    flight.damageBarrierMult = BRACE_DAMAGE_MULT
                    if Meridian and Meridian.playerShip == self.target and Meridian.notify then
                        local label = npc.label or "Heavy hostile"
                        Meridian:notify(string.format("%s raising defensive brace!", label),
                            { 0.45, 0.78, 1.0 })
                    end
                end
            end
        end
    end

    -- Heavy ship telegraphed salvo cycle against the player (driven via AbilitySystem.weaponOverclock)
    local game = ctx and ctx.game or Meridian
    if self.isHeavy and game and game.playerShip == self.target and dist <= self.orbitRadius * 1.5 then
        if self.volleyCharge > 0 then
            local prev = self.volleyCharge
            self.volleyCharge = self.volleyCharge - dt
            if prev > 0.85 and self.volleyCharge <= 0.85 then
                local Sfx = require("Shared.Audio.Sfx")
                if Sfx and Sfx.play then Sfx.play("salvo_warning", 0.85, 0.25) end
            end
            if self.volleyCharge <= 0 then
                if AbilitySystem:trigger(npc.entity, "weaponOverclock", game, NPC_ABILITIES.weaponOverclock) then
                    self.volleyActive = NPC_ABILITIES.weaponOverclock.ability.duration
                end
            end
        elseif self.volleyActive > 0 then
            self.volleyActive = self.volleyActive - dt
            if self.volleyActive <= 0 then
                self.volleyActive = 0
                AbilitySystem:expire(npc.entity, "weaponOverclock")
            end
        elseif not AbilitySystem:isActive(npc.entity, "weaponOverclock") then
            self.volleyCd = self.volleyCd - dt
            if self.volleyCd <= 0 and AbilitySystem:isReady(npc.entity, "weaponOverclock") then
                self.volleyCharge = 2.5
                self.volleyCd = ctx.rng:getUniformRange(16, 22)
                if game.notify then
                    local label = npc.label or "Heavy hostile"
                    game:notify(string.format("%s charging heavy salvo — brace or evade!", label),
                        { 1.0, 0.58, 0.25 })
                end
                local Sfx = require("Shared.Audio.Sfx")
                if Sfx and Sfx.play then Sfx.play("salvo_warning", 0.72, 0.25) end
            end
        end
    end

    -- Two-band engagement transition: mixed loadouts open fire at openingRadius
    -- and then close into innerRadius so shorter-range main weapons fire too.
    if not self.engagedOpening and dist <= self.openingRadius * 1.05 then
        self.engagedOpening = true
    end
    local desiredR = self.engagedOpening and self.innerRadius or self.openingRadius
    self.orbitRadius = desiredR

    -- Periodic range-closing burst for brawlers & mixed loadouts stuck outside inner range
    if self.closingBurstActive > 0 then
        self.closingBurstActive = math.max(0, self.closingBurstActive - dt)
    elseif self.closingBurstCd > 0 then
        self.closingBurstCd = math.max(0, self.closingBurstCd - dt)
    end
    if self.isBrawler and dist > desiredR * 1.18 and self.closingBurstActive <= 0 and self.closingBurstCd <= 0 then
        self.closingBurstActive = CLOSING_BURST_DURATION
        self.closingBurstCd = CLOSING_BURST_DURATION + CLOSING_BURST_COOLDOWN
    end

    -- Smooth tangential orbit steering around targetPos at desiredR
    local horiz = math.sqrt(dx * dx + dz * dz)
    ---@type number, number
    local rx, rz
    if horiz > 1e-4 then
        rx, rz = dx / horiz, dz / horiz
    else
        rx, rz = 1, 0
    end
    -- Tangent vector around target in XZ plane
    local tx, tz = -rz * self.orbitDir, rx * self.orbitDir
    local radialBias = 0
    local tangentWeight = 1.0
    if self.closingBurstActive > 0 and dist > desiredR * 1.05 then
        -- Commit forward thrust to close inside sniper standoff range
        radialBias = -1.35
        tangentWeight = 0.55
    elseif self.isStandoff and dist < desiredR * 0.72 then
        -- Standoff ships pull back when rushed inside 72% of preferred range
        radialBias = 1.05
    elseif dist > desiredR * 1.15 then
        radialBias = -0.65
    end
    local leadStep = math.max(1.2, desiredR * 0.55)
    local gx = targetPos.x + rx * (desiredR + radialBias * leadStep) + tx * leadStep * tangentWeight
    local gy = targetPos.y + math.sin(self.elevPhase) * math.min(1.6, desiredR * 0.24)
    local gz = targetPos.z + rz * (desiredR + radialBias * leadStep) + tz * leadStep * tangentWeight

    npc.pilot:setGoal({ x = gx, y = gy, z = gz }, 0.45)

    if dist > GIVE_UP_RANGE then
        self.outOfReach = self.outOfReach + dt
        if self.outOfReach > GIVE_UP_TIME then self:finish(npc) end
    else
        self.outOfReach = 0
    end
end

---@param npc NpcRecord
function Attack:onStop(npc)
    self.braceActive = 0
    self.volleyActive = 0
    self.volleyCharge = 0
    local entity = npc and npc.entity
    if entity and (not entity.isValid or entity:isValid()) then
        local flight = entity:get(ConstructComponents.ShipFlightControl)
        if flight then
            flight.damageBarrierMult = nil
            flight.weaponOverclockDmg = nil
        end
    end
end

return Attack

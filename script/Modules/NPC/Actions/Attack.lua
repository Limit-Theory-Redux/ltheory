local Action = require("Modules.NPC.Actions.Action")
local ConstructComponents = require("Modules.Constructs.Components")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")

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

-- NpcSystem:isFighting looks for this on the stack
Attack.isAttack = true

function Attack:getName() return "Attacking" end

--- Pick an NPC's preferred combat orbit radius (in GU) and whether it kites
--- away when rushed, based on hull size class and fitted weapons.
---@param npc NpcRecord
---@return number orbitRadius, boolean isStandoff, boolean isHeavy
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
    local prefRange, weightedOpt = LoadoutRangePolicy.preferredOrbitRange(weapons, rangeScale)

    if prefRange then
        local isStandoff = weightedOpt >= 7.0 or (isHeavy and weightedOpt >= 5.0)
        return prefRange, isStandoff, isHeavy
    end

    if isSmall then
        -- Fast close-in brawler / interceptor
        return 1.85, false, false
    elseif isHeavy then
        -- Heavy broadside cruiser / capital
        return 4.8, false, true
    else
        -- Mid-range laser skirmisher
        return 4.2, false, false
    end
end

---@param npc NpcRecord
---@param ctx NpcSystem
function Attack:onStart(npc, ctx)
    self.orbitRadius, self.isStandoff, self.isHeavy = pickDoctrine(npc)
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

    -- Heavy ship defensive brace cycle when shields drop below 35%
    if self.isHeavy then
        local flight = npc.entity:get(ConstructComponents.ShipFlightControl)
        if self.braceActive > 0 then
            self.braceActive = self.braceActive - dt
            if self.braceActive <= 0 then
                self.braceActive = 0
                if flight then flight.damageBarrierMult = nil end
            end
        else
            if self.braceCd > 0 then
                self.braceCd = math.max(0, self.braceCd - dt)
            end
            if self.braceCd <= 0 and flight then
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

    -- Heavy ship telegraphed salvo cycle against the player
    if self.isHeavy and Meridian and Meridian.playerShip == self.target and dist <= self.orbitRadius * 1.5 then
        local flight = npc.entity:get(ConstructComponents.ShipFlightControl)
        if self.volleyActive > 0 then
            self.volleyActive = self.volleyActive - dt
            if self.volleyActive <= 0 and flight then
                flight.weaponOverclockDmg = nil
            end
        elseif self.volleyCharge > 0 then
            local prev = self.volleyCharge
            self.volleyCharge = self.volleyCharge - dt
            if prev > 0.85 and self.volleyCharge <= 0.85 then
                local Sfx = require("Shared.Audio.Sfx")
                if Sfx and Sfx.play then Sfx.play("salvo_warning", 0.85, 0.25) end
            end
            if self.volleyCharge <= 0 then
                self.volleyActive = 3.0
                if flight then flight.weaponOverclockDmg = 1.65 end
            end
        else
            self.volleyCd = self.volleyCd - dt
            if self.volleyCd <= 0 then
                self.volleyCharge = 2.5
                self.volleyCd = ctx.rng:getUniformRange(16, 22)
                if Meridian.notify then
                    local label = npc.label or "Heavy hostile"
                    Meridian:notify(string.format("%s charging heavy salvo — brace or evade!", label),
                        { 1.0, 0.58, 0.25 })
                end
                local Sfx = require("Shared.Audio.Sfx")
                if Sfx and Sfx.play then Sfx.play("salvo_warning", 0.72, 0.25) end
            end
        end
    end

    -- Smooth tangential orbit steering around targetPos at self.orbitRadius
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
    local desiredR = self.orbitRadius
    -- Standoff ships pull back aggressively when rushed inside 72% of preferred range
    local radialBias = 0
    if self.isStandoff and dist < desiredR * 0.72 then
        radialBias = 1.35
    elseif dist > desiredR * 1.15 then
        radialBias = -0.65
    end
    local leadStep = math.max(1.2, desiredR * 0.55)
    local gx = targetPos.x + rx * (desiredR + radialBias * leadStep) + tx * leadStep
    local gy = targetPos.y + math.sin(self.elevPhase) * math.min(1.6, desiredR * 0.24)
    local gz = targetPos.z + rz * (desiredR + radialBias * leadStep) + tz * leadStep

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

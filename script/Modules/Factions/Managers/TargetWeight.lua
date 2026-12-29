---What makes a target seem nearer or farther to a captain than it is (`CombatAgentSystem:chooseEnemy`): how much of it
---is left, whom it shoots at, and what the ship's guns do to it.
---Design: doc/script/battle-ai.md

local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructComponents = require("Modules.Constructs.Components")
local CombatPower = require("Shared.Combat.CombatPower")

local function BattleSystem() return require("Modules.Factions.Systems.BattleSystem") end

local TargetWeight = {}

-- One of a doctrine's preferred sizes (a bomber's large ships).
TargetWeight.PREFERRED = 0.25
-- One with next to nothing left of its hull and shield; a whole one is as near as it is.
local FINISHED = 0.55
-- One that shot at the ship or at its ward lately.
local THREAT = 0.5
-- One that the ship's guns can do nothing to seems 1 / `HARMLESS` as far as one they do all their damage to.
local HARMLESS = 0.35
-- The nearest any of them can seem, for its distance.
TargetWeight.LEAST = FINISHED * THREAT

-- Seconds after which a ship's guns are added up again: some may be shot away, or others fitted.
local GUNS_AGAIN_S = 30

---What a ship's guns do a second, added up now and then and kept with its fighting job.
---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
local function sumGuns(ship, agent, now)
    if agent.gunsAt and now >= agent.gunsAt and now - agent.gunsAt < GUNS_AGAIN_S then return end
    agent.gunRate, agent.gunLight, agent.lightGun = BattleSystem().weaponRate(ship)
    agent.gunsAt = now
end

---The share of its damage a ship lands on a target, against what it lands on a small one: light guns do nothing to
---one they can't bring down in reasonable time, and a large narrow hull is missed by part of the shots. 1 for a ship
---without guns, which have no say then.
---@param agent CombatAgentComponent
---@param row ContactRow
---@param hull number The target's hull and armor now
---@param shield number
---@return number 0 to 1
local function hurtShare(agent, row, hull, shield)
    local rate = agent.gunRate or 0
    if rate <= 0 then return 1 end
    local cfg, size = Config.game.battles, row.sizeClass
    local landed, gun = rate - agent.gunLight, agent.lightGun
    if gun and CombatPower.canKill(gun, size, hull, shield) then
        landed = landed + agent.gunLight * (CombatPower.LARGE[size] and gun.toLarge or 1)
    end
    local hit = CombatPower.hitOn(size, ScaleConfig:toRealMeters(row.radius, "starSystem"), cfg.hitBySize,
        cfg.hitNarrow)
    return math.min(1, landed / rate * hit / cfg.hitBySize.small)
end

---How much nearer or farther than it is a target seems to a ship for the state it is in, for whom it shoots at, and
---for what the ship's guns do to it. All of it a pilot sees: hull and shield of a contact, and who hits them.
---@param ship Entity
---@param agent CombatAgentComponent|nil
---@param row ContactRow The target
---@param now number
---@return number At least `LEAST`
function TargetWeight.of(ship, agent, row, now)
    local health, defense = row.health, row.entity:get(ConstructComponents.Defense)
    local hull, most = health and health:getCurrentHealth() or 0, health and health:getMaxHealth() or 0
    local shield = 0
    if defense then
        shield = defense:getCurrentShield()
        hull, most = hull + defense:getArmor(), most + defense:getMaxArmor() + defense:getMaxShield()
    end
    local left = most > 0 and math.max(0, math.min(1, (hull + shield) / most)) or 1
    local weight = FINISHED + (1 - FINISHED) * left
    local battles, ward = BattleSystem(), agent and agent.ward
    if battles:hasHit(row.id, ship.id) or ward and battles:hasHit(row.id, ward) then weight = weight * THREAT end
    if agent then
        sumGuns(ship, agent, now)
        weight = weight / (HARMLESS + (1 - HARMLESS) * hurtShare(agent, row, hull, shield))
    end
    return weight
end

return TargetWeight

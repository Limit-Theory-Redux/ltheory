---How strong ships are in a fight, from what they can do now: the damage their weapons deal and how much
---they can still take. Plain numbers without the game, so they can be tested alone.
---
---A side's strength is the root of its damage a second times all it can take, as a whole (Lanchester's
---square law: ships that hit whom they like win by the product of the two). So twice the ships are twice
---as strong, and a few large ships compare fairly with many small ones: what counts in a fight between
---two sides is the square of the ratio of their strengths.
---
---Design: doc/script/battles.md
---@class CombatPower
local CombatPower = {}

---What a ship brings to a fight.
---@class Combatant
---@field rate number Damage a second its weapons deal when every shot hits
---@field rateLarge number|nil The same against a large target (`SizeDamage`); `rate` when nil
---@field staying number Damage it can still take: hull, shield, and what the shield recharges in a fight
---@field size string Its size as a target (`Enums.Target.SizeClass`)

-- The size classes (`Enums.Target.SizeClass`) that take `rateLarge`.
local LARGE = { large = true, capital = true }
CombatPower.LARGE = LARGE
-- A shield's recharge counts for this many seconds: about as long as a ship is under fire at a time.
local RECHARGE_S = 20
-- Makes a sound fighter about 10.
local SCALE = 0.075

---The damage a second a weapon deals when every shot hits: a beam's own rate over the time it burns, a
---gun's damage a shot over its cooldown.
---@param weapon table A weapon definition
---@param beamRate number|nil A beam's damage a second
---@return number
function CombatPower.weaponRate(weapon, beamRate)
    local cooldown = math.max(weapon.cooldown or 0, 1e-3)
    if beamRate and beamRate > 0 then
        local burns = weapon.effect and weapon.effect.duration or cooldown
        return beamRate * math.min(1, burns / math.max(burns, cooldown))
    end
    return (weapon.damage or 0) / cooldown
end

---How much a ship can still take.
---@param hull number
---@param shield number|nil
---@param recharge number|nil Shield a second
---@return number
function CombatPower.staying(hull, shield, recharge)
    return math.max(0, hull) + math.max(0, shield or 0) + math.max(0, recharge or 0) * RECHARGE_S
end

---The share of its shots a side lands, by the sizes of those it shoots at, each weighted by how much of
---the fire it soaks up.
---@param targets Combatant[]
---@param hitBySize table<string, number> The share of the shots at a target of each size that hit
---@return number share
---@return number large The part of that share that lands on large targets
function CombatPower.hitShare(targets, hitBySize)
    local total, hits, large = 0, 0, 0
    for _, t in ipairs(targets) do
        local hit = t.staying * (hitBySize[t.size] or 1)
        total, hits = total + t.staying, hits + hit
        if LARGE[t.size] then large = large + hit end
    end
    if total <= 0 then return 1, 0 end
    return hits / total, large / total
end

---A side's strength against its enemies: a number that grows evenly with its ships and falls as they are
---hurt.
---@param side Combatant[]
---@param enemies Combatant[]
---@param hitBySize table<string, number>
---@return number
function CombatPower.strength(side, enemies, hitBySize)
    local rate, rateLarge, staying = 0, 0, 0
    for _, c in ipairs(side) do
        rate, rateLarge, staying = rate + c.rate, rateLarge + (c.rateLarge or c.rate), staying + c.staying
    end
    local share, large = CombatPower.hitShare(enemies, hitBySize)
    return math.sqrt((rate * (share - large) + rateLarge * large) * staying) * SCALE
end

-- By how much of a fight's balance (0.5: even) a side leads, and leads clearly.
local AHEAD, FAR_AHEAD = 0.06, 0.2
-- The balance's change over the time watched counts this much on top of the balance.
local TREND_WEIGHT = 1.5

---The first of two sides' part of the balance, 0 to 1: by the squares of their strengths, as the fight
---would go.
---@param a number
---@param b number
---@return number
function CombatPower.balance(a, b)
    local a2, b2 = a * a, b * b
    return a2 + b2 > 0 and a2 / (a2 + b2) or 0.5
end

---How a fight stands for the first side: 1 it is winning, -1 the other is, 2 and -2 clearly, 0 even.
---@param balance number `CombatPower.balance` now
---@param change number What it changed by over the time watched
---@return integer
function CombatPower.standing(balance, change)
    local lead = balance - 0.5 + change * TREND_WEIGHT
    local size = math.abs(lead)
    if size < AHEAD then return 0 end
    return (lead > 0 and 1 or -1) * (size >= FAR_AHEAD and 2 or 1)
end

return CombatPower

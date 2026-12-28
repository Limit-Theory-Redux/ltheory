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
---@field light number|nil The part of `rate` from its light guns, which count only against what they take on
---@field lightGun LightGun|nil One of its light guns
---@field staying number Damage it can still take: hull, armor, shield, and what the shield recharges in a fight
---@field hull number|nil Its hull and armor now (nil: `staying`)
---@field shield number|nil Its shield now
---@field size string Its size as a target (`Enums.Target.SizeClass`)
---@field hit number|nil The share of the shots at it that hit (`hitOn`), when not its size's

---A gun that takes on only what it can bring down in reasonable time (`LightGuns`).
---@class LightGun
---@field rate number Its damage a second when every shot hits
---@field shieldRate number The same against a shield
---@field hullRate number And against armor and a hull
---@field toLarge number The share of it a large target takes (`SizeDamage`)
---@field mostS number The most seconds it may need alone

-- The size classes (`Enums.Target.SizeClass`) that light guns do less to.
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
---@param armor number|nil
---@return number
function CombatPower.staying(hull, shield, recharge, armor)
    return math.max(0, hull) + math.max(0, armor or 0) + math.max(0, shield or 0)
        + math.max(0, recharge or 0) * RECHARGE_S
end

---Whether a light gun can bring a target down alone within its time.
---@param gun LightGun
---@param size string|nil The target's size class
---@param hull number What is left of its hull and its armor, which it hits as hard
---@param shield number|nil And of its shield
---@return boolean
function CombatPower.canKill(gun, size, hull, shield)
    local share = LARGE[size] and gun.toLarge or 1
    return (shield or 0) / gun.shieldRate + hull / gun.hullRate <= gun.mostS * share
end

---The share of the shots at a target that hit: its size class's, and less for a large one with a narrow hull, which
---part of the shots from far off pass by.
---@param size string|nil The target's size class
---@param radiusM number|nil Its hull's radius in metres
---@param hitBySize table<string, number> The share at each size class
---@param narrow { share: number, radiusM: number, fullM: number } The part of it at a large hull of `radiusM` or
---less, rising to all of it at `fullM`
---@return number
function CombatPower.hitOn(size, radiusM, hitBySize, narrow)
    local hit = hitBySize[size] or 1
    if not (LARGE[size] and radiusM) then return hit end
    local wide = math.max(0, math.min(1, (radiusM - narrow.radiusM) / (narrow.fullM - narrow.radiusM)))
    return hit * (narrow.share + (1 - narrow.share) * wide)
end

---The share of its shots a side lands, by the sizes of those it shoots at, each weighted by how much of
---the fire it soaks up. With a light gun, that of its damage: only on the targets it takes on.
---@param targets Combatant[]
---@param hitBySize table<string, number> The share of the shots at a target of each size that hit
---@param gun LightGun|nil
---@return number share
function CombatPower.hitShare(targets, hitBySize, gun)
    local total, hits = 0, 0
    for _, t in ipairs(targets) do
        local hit = t.staying * (t.hit or hitBySize[t.size] or 1)
        total = total + t.staying
        if not gun then
            hits = hits + hit
        elseif CombatPower.canKill(gun, t.size, t.hull or t.staying, t.shield) then
            hits = hits + hit * (LARGE[t.size] and gun.toLarge or 1)
        end
    end
    if total <= 0 then return 1 end
    return hits / total
end

---`hitShare`, reckoned once for each kind of gun as long as `shares` is kept.
---@param targets Combatant[]
---@param hitBySize table<string, number>
---@param gun LightGun|nil
---@param shares HitShares|nil
---@return number share
local function shareOf(targets, hitBySize, gun, shares)
    if not shares then return (CombatPower.hitShare(targets, hitBySize, gun)) end
    if not gun then
        shares.all = shares.all or CombatPower.hitShare(targets, hitBySize)
        return shares.all
    end
    for i = 1, #shares do
        local known = shares[i]
        local other = known.gun
        if other == gun or other.shieldRate == gun.shieldRate and other.hullRate == gun.hullRate
            and other.toLarge == gun.toLarge and other.mostS == gun.mostS then
            return known.share
        end
    end
    local share = CombatPower.hitShare(targets, hitBySize, gun)
    shares[#shares + 1] = { gun = gun, share = share }
    return share
end

---What was reckoned against the same enemies in the same state (`CombatPower.strength`): begins empty.
---@class HitShares
---@field all number|nil Of the guns that take on anything
---@field [integer] { gun: LightGun, share: number } Of each kind of light gun

---A side's strength against its enemies: a number that grows evenly with its ships and falls as they are
---hurt.
---@param side Combatant[]
---@param enemies Combatant[]
---@param hitBySize table<string, number>
---@param shares HitShares|nil For many asked against the same enemies: what is reckoned is kept in it
---@return number
function CombatPower.strength(side, enemies, hitBySize, shares)
    local landed, staying, share = 0, 0, shareOf(enemies, hitBySize, nil, shares)
    -- The light guns of one rate land the same share: reckoned once while the ships that follow have the same.
    local lightRate, lightShare = nil, 0
    for _, c in ipairs(side) do
        local light, gun = c.light or 0, c.lightGun
        if gun and gun.rate ~= lightRate then
            lightRate, lightShare = gun.rate, shareOf(enemies, hitBySize, gun, shares)
        end
        landed = landed + (c.rate - light) * share + (gun and light * lightShare or 0)
        staying = staying + c.staying
    end
    return math.sqrt(landed * staying) * SCALE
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

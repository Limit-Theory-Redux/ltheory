local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")

---What a hit goes through: a ship's or station's shield, then its armor, then its hull, each taking what
---it can and passing on the rest. Everything that deals damage deals it here, so no kind of hit skips a
---layer. Armor is part of the hull's side: what a weapon does to hulls (`hullMultiplier`), it does to armor.
---Who hit whom (`DamageEvents`) and how the hit looks are up to what dealt it.
---Design: doc/script/weapons.md
---@class DamageChain
---@field spares (fun(entity: Entity): boolean)|nil Whom no damage reaches (the developer tools' switch, `DevCheats`)
local DamageChain = { spares = nil }

---Deals `damage` to `entity`. Nothing goes past the shield of one without a hull, or already destroyed.
---@param entity Entity
---@param damage number
---@param pastShield boolean|nil Whether it doesn't meet the shield (a shot fired from inside it)
---@param shieldMultiplier number|nil How hard it hits shields, against `damage` (1 when nil)
---@param hullMultiplier number|nil And armor and hulls (1 when nil)
---@return number absorbed What the shield took
---@return number armor What the armor took
---@return number hull What was left for the hull: all of it, also when the hull had less
function DamageChain.deal(entity, damage, pastShield, shieldMultiplier, hullMultiplier)
    if DamageChain.spares and DamageChain.spares(entity) then return 0, 0, 0 end
    local defense = entity:get(Constructs.Defense)
    local absorbed, rest = 0, math.max(0, damage)
    if defense and not pastShield then
        local strength = shieldMultiplier or 1
        absorbed = math.min(defense:getCurrentShield(), rest * strength)
        if absorbed > 0 then
            defense:setCurrentShield(defense:getCurrentShield() - absorbed)
            rest = rest - absorbed / strength
        end
    end
    -- A shield that is down stays down under fire: what it recharged between two hits, the next would break again.
    if defense and damage > 0 and (absorbed > 0 or defense:getCurrentShield() <= 0) then
        require("Modules.Constructs.Systems.ShieldSystem"):struck(entity.id)
    end
    rest = rest * (hullMultiplier or 1)
    local health = entity:get(CoreComponents.Health)
    if rest <= 0 or not health or health:isDestroyed() then return absorbed, 0, 0 end
    local armor = defense and math.min(defense:getArmor(), rest) or 0
    if armor > 0 then
        defense:setCurrentArmor(defense:getArmor() - armor)
        rest = rest - armor
    end
    if rest > 0 then health:setCurrentHealth(health:getCurrentHealth() - rest) end
    return absorbed, armor, rest
end

return DamageChain

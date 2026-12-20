local Component = require("Core.ECS.Component")

---@class DefenseComponent: Component
---@field _maxHealth number
---@field _currentHealth number
---@field _maxShield number
---@field _currentShield number
---@field _armor number
---@field _shieldRegen number
---@field _shieldResist number
---@overload fun(self: DefenseComponent, maxHealth: number|nil, maxShield: number|nil, armor: number|nil, shieldRegen: number|nil): DefenseComponent subclass internal
---@overload fun(maxHealth: number|nil, maxShield: number|nil, armor: number|nil, shieldRegen: number|nil): DefenseComponent subclass external
local DefenseComponent = Subclass("DefenseComponent", Component, function(
    self,
    maxHealth,
    maxShield,
    armor,
    shieldRegen
)
    self:setComponentName("DefenseComponent")

    self._maxHealth = maxHealth or 100
    self._currentHealth = self._maxHealth

    self._maxShield = maxShield or 0
    self._currentShield = self._maxShield

    self._armor = armor or 0
    self._shieldRegen = shieldRegen or 0
    self._shieldResist = 0
    self._shieldRegenDelay = 0
end)

--- Seconds passive shield regeneration pauses after taking combat damage.
--- Active Shield Boost and Repair Transfer Drones still restore shields immediately.
DefenseComponent.COMBAT_REGEN_DELAY = 3.5

-- GETTERS
function DefenseComponent:getMaxHealth() return self._maxHealth end
function DefenseComponent:getCurrentHealth() return self._currentHealth end
function DefenseComponent:getMaxShield() return self._maxShield end
function DefenseComponent:getCurrentShield() return self._currentShield end
function DefenseComponent:getArmor() return self._armor end
function DefenseComponent:getShieldRegen() return self._shieldRegen end
function DefenseComponent:getShieldResist() return self._shieldResist end
function DefenseComponent:getShieldRegenDelay() return self._shieldRegenDelay or 0 end

-- SETTERS
function DefenseComponent:setCurrentHealth(value)
    self._currentHealth = math.max(0, math.min(value, self._maxHealth))
end

function DefenseComponent:setCurrentShield(value)
    self._currentShield = math.max(0, math.min(value, self._maxShield))
end

--- A refit changed what the ship can hold (ShipFittingSystem:apply). The
--- current shield follows the maximum down, and is left where it is if the
--- maximum goes up: fitting a bigger shield gives you the room, not the
--- charge.
---@param value number
function DefenseComponent:setMaxShield(value)
    self._maxShield = math.max(0, value or 0)
    self._currentShield = math.min(self._currentShield, self._maxShield)
end

---@param value number
function DefenseComponent:setMaxHealth(value)
    self._maxHealth = math.max(1, value or 1)
    self._currentHealth = math.min(self._currentHealth, self._maxHealth)
end

function DefenseComponent:setArmor(value)
    self._armor = value
end

function DefenseComponent:setShieldRegen(value)
    self._shieldRegen = value
end

---@param value number
function DefenseComponent:setShieldResist(value)
    self._shieldResist = math.max(0, math.min(0.65, value or 0))
end

--- Immediately clears the post-combat passive shield recharge delay (e.g. when
--- an Aegis Flux Cartridge supercharges a shield booster cycle).
function DefenseComponent:clearShieldRegenDelay()
    self._shieldRegenDelay = 0
end

-- DAMAGE MITIGATION
--- Absorb incoming damage with shields first, then mitigate remaining hull
--- damage using armor. Optional `profile` (`{ shieldMult, armorMult }` from
--- WeaponClassData) scales shield vs armor effectiveness per weapon class.
---@param damage number
---@param profile { shieldMult?: number, armorMult?: number }|nil
---@return number hullDamage, number absorbed
function DefenseComponent:applyDamage(damage, profile)
    if not damage or damage <= 0 then
        return 0, 0
    end
    local sMult = profile and profile.shieldMult or 1.0
    local aMult = profile and profile.armorMult or 1.0
    local resist = 1.0 - math.max(0, math.min(0.65, self._shieldResist or 0))
    local absorbed = 0
    local remaining = damage
    if self._currentShield > 0 then
        local shieldDmg = damage * sMult * resist
        absorbed = math.min(self._currentShield, shieldDmg)
        self:setCurrentShield(self._currentShield - absorbed)
        -- Fraction of incoming hit left over after breaking shields
        local usedFrac = shieldDmg > 0 and (absorbed / shieldDmg) or 1.0
        remaining = damage * math.max(0, 1.0 - usedFrac)
    end
    -- Any incoming combat hit pauses passive shield recharge briefly
    self._shieldRegenDelay = DefenseComponent.COMBAT_REGEN_DELAY
    if remaining <= 0 then
        return 0, absorbed
    end
    local armor = math.max(0, self._armor or 0)
    local hullDamage = remaining * aMult * (10 / (10 + armor))
    return hullDamage, absorbed
end

-- REGEN
---Advance shield recharge. Minimal per-tick state transition owned by the
---component; host states call this from their defense/regen update stage.
---@param dt number
function DefenseComponent:update(dt)
    if self._maxShield <= 0 or self._shieldRegen <= 0 then
        return
    end
    if (self._shieldRegenDelay or 0) > 0 then
        self._shieldRegenDelay = math.max(0, self._shieldRegenDelay - dt)
        return
    end
    if self._currentShield < self._maxShield then
        self:setCurrentShield(self._currentShield + self._shieldRegen * dt)
    end
end


return DefenseComponent

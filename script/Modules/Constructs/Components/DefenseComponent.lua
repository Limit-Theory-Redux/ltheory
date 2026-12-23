local Component = require("Core.ECS.Component")

---@class (exact) DefenseComponent: Component
---@field _maxHealth number
---@field _currentHealth number
---@field _maxShield number
---@field _currentShield number
---@field _armor number
---@field _exposedArmor number armor on top while the shield is down
---@field _shieldRegen number
---@field _shieldResist number
---@field _shieldRegenDelay number
---@field COMBAT_REGEN_DELAY number
---@field sizeArmorPenetration fun(weaponSizeClass: string|nil, targetSizeClass: string|nil, armor: number): number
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
    self._exposedArmor = 0
    self._shieldRegen = shieldRegen or 0
    self._shieldResist = 0
    self._shieldRegenDelay = 0
end)

---@class (exact) DefenseComponent
---@overload fun(self: DefenseComponent, maxHealth: number|nil, maxShield: number|nil, armor: number|nil, shieldRegen: number|nil): DefenseComponent subclass internal
---@overload fun(maxHealth: number|nil, maxShield: number|nil, armor: number|nil, shieldRegen: number|nil): DefenseComponent subclass external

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
---@param value number
function DefenseComponent:setCurrentHealth(value)
    self._currentHealth = math.max(0, math.min(value, self._maxHealth))
end

---@param value number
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

---@param value number
function DefenseComponent:setArmor(value)
    self._armor = value
end

---@param value number armor on top while the shield is down
function DefenseComponent:setExposedArmor(value)
    self._exposedArmor = math.max(0, value or 0)
end

---@param value number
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

--- Normalized size tier (1=S, 2=M, 3=L, 4=C) for weapon-size vs hull-class
--- armor penetration scaling.
---@type table<string, integer>
local SIZE_TIER = {
    s = 1, small = 1,
    m = 2, medium = 2,
    l = 3, large = 3,
    c = 4, capital = 4,
}

--- Armor penetration multiplier when a smaller weapon class fires on a larger
--- armored hull (indexed by `targetTier - weaponTier`).
---@type table<integer, number>
local SIZE_ARMOR_PENETRATION = {
    [1] = 0.78, -- e.g. L vs C or M vs L
    [2] = 0.55, -- e.g. M vs C or S vs L
    [3] = 0.32, -- e.g. S vs C
}

---@param sizeClass string|nil
---@return integer|nil
local function sizeTier(sizeClass)
    if type(sizeClass) ~= "string" then return nil end
    return SIZE_TIER[sizeClass:lower()]
end

--- Compute hull armor penetration multiplier for weapon size vs target hull size.
--- Only penalizes smaller weapons hitting larger armored hulls (`armor > 0`);
--- same-class or larger weapons always penetrate at 1.0x.
---@param weaponSizeClass string|nil
---@param targetSizeClass string|nil
---@param armor number
---@return number
function DefenseComponent.sizeArmorPenetration(weaponSizeClass, targetSizeClass, armor)
    if (armor or 0) <= 0 then return 1.0 end
    local wTier = sizeTier(weaponSizeClass)
    local tTier = sizeTier(targetSizeClass)
    if not wTier or not tTier or tTier <= wTier then return 1.0 end
    local gap = math.min(3, tTier - wTier)
    return SIZE_ARMOR_PENETRATION[gap] or 1.0
end

-- DAMAGE MITIGATION
--- Absorb incoming damage with shields first, then mitigate remaining hull
--- damage using armor. Optional `profile` (`{ shieldMult, armorMult, sizeClass }`
--- from WeaponClassData) scales shield vs armor effectiveness per weapon class,
--- and optional `targetSizeClass` applies weapon-size vs hull-class armor
--- penetration scaling against heavier hulls.
---@param damage number
---@param profile { shieldMult?: number, armorMult?: number, sizeClass?: string }|nil
---@param targetSizeClass? string|nil
---@return number hullDamage, number absorbed
function DefenseComponent:applyDamage(damage, profile, targetSizeClass)
    if not damage or damage <= 0 then
        return 0, 0
    end
    local sMult = profile and profile.shieldMult or 1.0
    local aMult = profile and profile.armorMult or 1.0
    local resist = 1.0 - math.max(0, math.min(0.65, self._shieldResist or 0))
    local absorbed = 0
    local remaining = damage
    -- (a hit that breaks the shield still meets the plating as it was)
    local exposed = self._currentShield <= 0
    if not exposed then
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
    local armor = math.max(0, (self._armor or 0) + (exposed and self._exposedArmor or 0))
    local sizePen = DefenseComponent.sizeArmorPenetration(profile and profile.sizeClass, targetSizeClass, armor)
    local hullDamage = remaining * aMult * sizePen * (10 / (10 + armor))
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

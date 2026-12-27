local Component = require("Core.ECS.Component")

---What stands between a hit and the hull of a ship or station: its shield, which recharges, then its armor,
---which only repair restores (`repairArmor`). What is left of the hull is in `HealthComponent`: the health kept
---here stays full.
---@class DefenseComponent: Component
---@field private _maxHealth number
---@field private _currentHealth number
---@field private _maxShield number
---@field private _currentShield number
---@field private _maxArmor number
---@field private _currentArmor number
---@field private _shieldRegen number
---@overload fun(maxHealth?: number, maxShield?: number, maxArmor?: number, shieldRegen?: number): DefenseComponent
local DefenseComponent = Subclass("DefenseComponent", Component, function(
    self,
    maxHealth,
    maxShield,
    maxArmor,
    shieldRegen
)
    self:setComponentName("DefenseComponent")

    self._maxHealth = maxHealth or 100
    self._currentHealth = self._maxHealth

    self._maxShield = maxShield or 0
    self._currentShield = self._maxShield

    self._maxArmor = maxArmor or 0
    self._currentArmor = self._maxArmor

    self._shieldRegen = shieldRegen or 0
end)

-- GETTERS
function DefenseComponent:getMaxHealth() return self._maxHealth end
function DefenseComponent:getCurrentHealth() return self._currentHealth end
function DefenseComponent:getMaxShield() return self._maxShield end
function DefenseComponent:getCurrentShield() return self._currentShield end
function DefenseComponent:getMaxArmor() return self._maxArmor end
---The armor left.
---@return number
function DefenseComponent:getArmor() return self._currentArmor end
function DefenseComponent:getShieldRegen() return self._shieldRegen end

-- SETTERS
function DefenseComponent:setCurrentHealth(value)
    self._currentHealth = math.max(0, math.min(value, self._maxHealth))
end

function DefenseComponent:setCurrentShield(value)
    self._currentShield = math.max(0, math.min(value, self._maxShield))
end

---Sets the shield's capacity, and fills it.
---@param value number
function DefenseComponent:setMaxShield(value)
    self._maxShield = math.max(0, value)
    self._currentShield = self._maxShield
end

---Sets the armor left, within what it can have.
---@param value number
function DefenseComponent:setCurrentArmor(value)
    self._currentArmor = math.max(0, math.min(value, self._maxArmor))
end

---Sets the armor it can have, and fills it: new armor is whole.
---@param value number
function DefenseComponent:setMaxArmor(value)
    self._maxArmor = math.max(0, value)
    self._currentArmor = self._maxArmor
end

function DefenseComponent:setShieldRegen(value)
    self._shieldRegen = value
end

-- REPAIR
---Restores armor, up to what it can have. Armor never recovers by itself: this is how repair gives it back.
---@param amount number
---@return number restored What it took of `amount`
function DefenseComponent:repairArmor(amount)
    local restored = math.max(0, math.min(amount, self._maxArmor - self._currentArmor))
    self:setCurrentArmor(self._currentArmor + restored)
    return restored
end

-- REGEN
---Advance shield recharge. Minimal per-tick state transition owned by the
---component; host states call this from their defense/regen update stage.
---@param dt number
function DefenseComponent:update(dt)
    if self._maxShield <= 0 or self._shieldRegen <= 0 then
        return
    end
    if self._currentShield < self._maxShield then
        self:setCurrentShield(self._currentShield + self._shieldRegen * dt)
    end
end

return DefenseComponent

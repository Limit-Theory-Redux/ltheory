local Component = require("Core.ECS.Component")

---@class (exact) HealthComponent: Component
---@field _maxHealth number
---@field _currentHealth number
---@field _lastStand number share of the hull a killing blow leaves, while armed (Deathless Bulkhead); 0 dies as usual
---@field _held boolean it has caught one: nothing hurts the hull until released
local HealthComponent = Subclass("HealthComponent", Component, function(self, maxHealth)
    self:setComponentName("HealthComponent")

    self._maxHealth = maxHealth or 100
    self._currentHealth = self._maxHealth
    self._lastStand = 0
    self._held = false
end)

---@class (exact) HealthComponent
---@overload fun(self: HealthComponent, maxHealth: number|nil): HealthComponent subclass internal
---@overload fun(maxHealth: number|nil): HealthComponent subclass external

-- GETTERS
function HealthComponent:getMaxHealth() return self._maxHealth end
function HealthComponent:getCurrentHealth() return self._currentHealth end

-- SETTERS
---@param value number
function HealthComponent:setCurrentHealth(value)
    if self._held and value < self._currentHealth then return end
    if value <= 0 and self._lastStand > 0 and self._currentHealth > 0 then
        value = math.max(1, self._maxHealth * self._lastStand)
        self._held = true
    end
    self._currentHealth = math.max(0, math.min(value, self._maxHealth))
end

---@param value number
function HealthComponent:setMaxHealth(value)
    self._maxHealth = math.max(1, value)
    -- Clamp currentHealth to new maxHealth
    self._currentHealth = math.min(self._currentHealth, self._maxHealth)
end

--- Arm the hull against one killing blow.
---@param share number of the hull it leaves; 0 disarms it
function HealthComponent:setLastStand(share)
    self._lastStand = share
end

--- Whether the hull has caught a killing blow and is holding together.
---@return boolean
function HealthComponent:isHeld() return self._held end

--- The hull can be hurt again.
function HealthComponent:release()
    self._held = false
end

-- Convenience method
function HealthComponent:isDestroyed()
    return self._currentHealth <= 0
end

return HealthComponent

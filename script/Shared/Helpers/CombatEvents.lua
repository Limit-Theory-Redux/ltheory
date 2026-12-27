-- The moments of a fight as they are seen and heard: a weapon fires, a shot or a beam strikes, a shield breaks,
-- something explodes. The code where it happens reports it once, and listeners are told at once. Only plain values
-- are handed on, so that a battle's thousands of shots leave no garbage behind. Who hurt whom, and how much:
-- `DamageEvents`.

---What a listener has of these is called, with the arguments of the report of the same kind.
---@class CombatListener
---@field onShot function|nil `CombatEvents:shot`
---@field onImpact function|nil `CombatEvents:impact`
---@field onShieldBroken function|nil `CombatEvents:shieldBroken`
---@field onBlast function|nil `CombatEvents:blast`

---@class CombatEvents
local CombatEvents = Class("CombatEvents", function(self)
    ---@type CombatListener[]
    self.listeners = {}
end)

---@param listener CombatListener
---@return fun() unsubscribe
function CombatEvents:subscribe(listener)
    local listeners = self.listeners
    listeners[#listeners + 1] = listener
    return function()
        for i, other in ipairs(listeners) do
            if other == listener then return table.remove(listeners, i) end
        end
    end
end

---A weapon of `ship` fired; without a place, from the ship itself.
---@param ship Entity|nil
---@param weapon WeaponDefinition
---@param pos Position|nil
function CombatEvents:shot(ship, weapon, pos)
    for _, listener in ipairs(self.listeners) do
        if listener.onShot then listener:onShot(ship, weapon, pos) end
    end
end

---A shot struck, or a beam goes on burning.
---@param targetId integer|nil
---@param pos Position|nil
---@param onShield boolean|nil
---@param damage number|nil
---@param beam boolean
function CombatEvents:impact(targetId, pos, onShield, damage, beam)
    if not pos then return end
    for _, listener in ipairs(self.listeners) do
        if listener.onImpact then listener:onImpact(targetId, pos, onShield == true, damage or 0, beam) end
    end
end

---@param targetId integer
---@param pos Position
function CombatEvents:shieldBroken(targetId, pos)
    for _, listener in ipairs(self.listeners) do
        if listener.onShieldBroken then listener:onShieldBroken(targetId, pos) end
    end
end

---@param pos Position
---@param size number The radius of the fireball, in game units
---@param kind string|nil As `ExplosionEffectComponent` has it
function CombatEvents:blast(pos, size, kind)
    for _, listener in ipairs(self.listeners) do
        if listener.onBlast then listener:onBlast(pos, size, kind) end
    end
end

return CombatEvents()

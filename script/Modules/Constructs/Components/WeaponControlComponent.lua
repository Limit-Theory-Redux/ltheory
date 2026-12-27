local Component = require("Core.ECS.Component")

---@class WeaponControlComponent: Component
---@field focusTargetId integer|nil The contact its commander engages: the weapons prefer it while it is in reach
---@field armedOnly boolean Whether the weapons fire only at contacts that are armed themselves (a hold-up)
---@field heldUpId integer|nil An unarmed contact fired at all the same
---@field sparedId integer|nil A contact the weapons never fire at, whatever it does (the station of a hold-up)
---@overload fun(mode?: string, sequence?: string[]): WeaponControlComponent
local WeaponControlComponent = Subclass("WeaponControlComponent", Component, function(self, mode, sequence)
    self:setComponentName("WeaponControl")
    local fireModes = Enums.Weapon.FireMode
    self.mode = mode or fireModes.Volley
    assert(self.mode == fireModes.Volley or self.mode == fireModes.Sequence)

    self.sequence = {}
    for _, mountId in ipairs(sequence or {}) do
        table.insert(self.sequence, mountId)
    end

    self.sequenceIndex = 1
    self.triggerHeld = false
    self.active = false
    self.interShotGap = 0
    self.shotSerial = 0
    self.focusTargetId = nil
    self.armedOnly = false
    self.heldUpId = nil
end)

---@return integer|nil entityId
function WeaponControlComponent:getFocusTarget()
    return self.focusTargetId
end

---@param entityId integer|nil
function WeaponControlComponent:setFocusTarget(entityId)
    self.focusTargetId = entityId
end

---@return boolean
function WeaponControlComponent:isArmedOnly()
    return self.armedOnly
end

---@param armedOnly boolean
function WeaponControlComponent:setArmedOnly(armedOnly)
    self.armedOnly = armedOnly
end

---@return integer|nil entityId
function WeaponControlComponent:getHeldUp()
    return self.heldUpId
end

---@param entityId integer|nil
function WeaponControlComponent:setHeldUp(entityId)
    self.heldUpId = entityId
end

function WeaponControlComponent:getMode()
    return self.mode
end

---@param mode string
function WeaponControlComponent:setMode(mode)
    local fireModes = Enums.Weapon.FireMode
    assert(mode == fireModes.Volley or mode == fireModes.Sequence)
    self.mode = mode
end

---@return integer|nil entityId
function WeaponControlComponent:getSpared()
    return self.sparedId
end

---@param entityId integer|nil
function WeaponControlComponent:setSpared(entityId)
    self.sparedId = entityId
end

function WeaponControlComponent:getSequence()
    return self.sequence
end

---@param sequence string[]
function WeaponControlComponent:setSequence(sequence)
    self.sequence = {}
    for _, mountId in ipairs(sequence) do
        table.insert(self.sequence, mountId)
    end
    self.sequenceIndex = 1
end

function WeaponControlComponent:getSequenceIndex()
    return self.sequenceIndex
end

---@param index integer
function WeaponControlComponent:setSequenceIndex(index)
    self.sequenceIndex = math.max(1, index)
end

function WeaponControlComponent:isTriggerHeld()
    return self.triggerHeld
end

---@param held boolean
function WeaponControlComponent:setTriggerHeld(held)
    self.triggerHeld = held == true
end

function WeaponControlComponent:isActive()
    return self.active
end

---@param active boolean
function WeaponControlComponent:setActive(active)
    self.active = active == true
end

return WeaponControlComponent

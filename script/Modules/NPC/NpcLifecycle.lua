local StateMachine = require("Shared.Helpers.StateMachine")

--- NPC ship lifecycle:
---
---   active <---> docked
---     |  |         |  |
---     |  '-> fleeing -> leaving -> removing -> removed
---     |         |         |          ^
---     '-------->+-------->+--> wreck-'
---@enum NpcLifecycleState
local NpcLifecycleState = {
    Active   = "active",
    Docked   = "docked",
    Fleeing  = "fleeing",
    Leaving  = "leaving",
    Wreck    = "wreck",
    Removing = "removing",
    Removed  = "removed",
}

local LIFECYCLE_TRANSITIONS = {
    [NpcLifecycleState.Active] = {
        [NpcLifecycleState.Docked]   = true,
        [NpcLifecycleState.Fleeing]  = true,
        [NpcLifecycleState.Leaving]  = true,
        [NpcLifecycleState.Wreck]    = true,
        [NpcLifecycleState.Removing] = true,
    },
    [NpcLifecycleState.Docked] = {
        [NpcLifecycleState.Active]   = true,
        [NpcLifecycleState.Leaving]  = true,
        [NpcLifecycleState.Wreck]    = true,
        [NpcLifecycleState.Removing] = true,
    },
    [NpcLifecycleState.Fleeing] = {
        [NpcLifecycleState.Leaving]  = true,
        [NpcLifecycleState.Wreck]    = true,
        [NpcLifecycleState.Removing] = true,
    },
    [NpcLifecycleState.Leaving] = {
        [NpcLifecycleState.Wreck]    = true,
        [NpcLifecycleState.Removing] = true,
    },
    [NpcLifecycleState.Wreck] = {
        [NpcLifecycleState.Removing] = true,
    },
    [NpcLifecycleState.Removing] = {
        [NpcLifecycleState.Removed]  = true,
    },
    [NpcLifecycleState.Removed] = {},
}

--- Validated NPC lifecycle StateMachine and canonical record predicates.
--- Re-exported by `NpcSystem` and usable directly in lightweight headless tests
--- without pulling in ship-generation or weapon-simulation modules.
local NpcLifecycle = {}

NpcLifecycle.State = NpcLifecycleState
NpcLifecycle.Transitions = LIFECYCLE_TRANSITIONS

--- Build a validated lifecycle StateMachine for `record` and keep legacy
--- mirror fields synchronized on every transition.
---@param record NpcRecord
---@return StateMachine
function NpcLifecycle.create(record)
    local initial = NpcLifecycleState.Active
    if record.removed then
        initial = NpcLifecycleState.Removed
    elseif record.removing then
        initial = NpcLifecycleState.Removing
    elseif record.dead then
        initial = NpcLifecycleState.Wreck
    elseif record.pilot and record.pilot.leaving then
        initial = NpcLifecycleState.Leaving
    elseif record.fleeing then
        initial = NpcLifecycleState.Fleeing
    elseif record.pilot and record.pilot.docked then
        initial = NpcLifecycleState.Docked
    end
    return StateMachine.new("NpcLifecycle", initial, LIFECYCLE_TRANSITIONS, function(_from, to)
        if to == NpcLifecycleState.Fleeing then
            record.fleeing = true
        elseif to == NpcLifecycleState.Leaving then
            if record.pilot then record.pilot.leaving = true end
        elseif to == NpcLifecycleState.Wreck then
            record.dead = true
        elseif to == NpcLifecycleState.Removing then
            record.removing = true
            record.wreckTimer = nil
        elseif to == NpcLifecycleState.Removed then
            record.removed = true
        end
    end)
end

---@param record NpcRecord
---@return StateMachine
function NpcLifecycle.ensure(record)
    if not record.lifecycle then
        record.lifecycle = NpcLifecycle.create(record)
    end
    return record.lifecycle
end

--- Whether an NPC record or contact is alive (not `wreck`, `removing`, or `removed`).
---@param record NpcRecord|NpcPlayerContact|NpcTarget|nil
---@return boolean
function NpcLifecycle:isAlive(record)
    if type(record) ~= "table" then return false end
    ---@type StateMachine|nil
    local lifecycle = rawget(record, "lifecycle")
    if lifecycle then
        local st = lifecycle:get()
        return st ~= NpcLifecycleState.Wreck
            and st ~= NpcLifecycleState.Removing
            and st ~= NpcLifecycleState.Removed
    end
    if rawget(record, "x") ~= nil and rawget(record, "entity") == nil then return false end
    return not rawget(record, "dead") and not rawget(record, "removed")
end

--- Whether an NPC record is currently docked at a station.
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isDocked(record)
    if not record then return false end
    if record.lifecycle then
        return record.lifecycle:is(NpcLifecycleState.Docked)
            or (record.pilot ~= nil and record.pilot.docked ~= nil)
    end
    return record.pilot ~= nil and record.pilot.docked ~= nil
end

--- Whether an NPC record is live and undocked in space.
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isActive(record)
    if not record then return false end
    return self:isAlive(record) and not self:isDocked(record)
end

--- Whether an NPC record is live, undocked in space, and backed by a valid entity.
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isTargetable(record)
    if not record or not self:isActive(record) then return false end
    return record.entity ~= nil and record.entity:isValid()
end

--- Whether an NPC record is currently in the `wreck` state.
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isWreck(record)
    if not record then return false end
    if record.lifecycle then
        return record.lifecycle:is(NpcLifecycleState.Wreck)
    end
    return record.dead == true and not record.removed
end

--- Whether an NPC record was destroyed (currently a wreck, or destroyed before removal).
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isDead(record)
    if not record then return false end
    return self:isWreck(record) or record.dead == true
end

--- Whether an NPC record is currently being removed by `NpcSystem:remove`.
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isRemoving(record)
    if not record then return false end
    if record.lifecycle then
        return record.lifecycle:is(NpcLifecycleState.Removing)
    end
    return record.removing == true
end

--- Whether an NPC record has been removed from `NpcSystem`.
---@param record NpcRecord|nil
---@return boolean
function NpcLifecycle:isRemoved(record)
    if not record then return true end
    if record.lifecycle then
        return record.lifecycle:is(NpcLifecycleState.Removed)
    end
    return record.removed == true
end

return NpcLifecycle

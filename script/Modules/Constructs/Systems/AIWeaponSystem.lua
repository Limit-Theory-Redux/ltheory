---Weapon AI: target selection and trigger control.
---
---Tick order (WeaponCombatSystem runs it for every WeaponBattery, from the
---game state's Sim and PostSim handlers):
---  1. contact/target lifecycle (spawn, orbit motion, respawn: scenarios)
---  2. target candidates, per-mount targets, turret transform sync
---  3. physics world update
---  4. AIWeaponSystem:update   <- selects targets, holds/releases trigger
---  5. WeaponTrackingSystem:update <- aim solutions per mount
---  6. WeaponSystem:update     <- fire planning, capacitor, spawning
---  7. ProjectileSystem/BeamSystem updates <- effect simulation (post-sim)
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Registry = require("Core.ECS.Registry")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")

---@class (exact) AIWeaponSystem
local AIWeaponSystem = {}

---@param entity Entity|nil
---@return boolean
local function isValidTarget(entity)
    if not entity or not entity.isValid or not entity:isValid() then
        return false
    end

    local targetable = entity:get(ConstructComponents.Targetable)
    local health = entity:get(CoreComponents.Health)
    return targetable ~= nil
        and targetable:isEnabled()
        and (not health or not health:isDestroyed())
end

---@class (exact) AITargetRecord
---@field id EntityId
---@field entity Entity
---@field body RigidBody
---@field position Position
---@field enabled boolean
---@field sizeClass string
---@field label? string

---@param entity Entity|nil
---@param out AITargetRecord|nil
---@return AITargetRecord|nil
local function targetRecord(entity, out)
    if not entity or not isValidTarget(entity) then
        return nil
    end

    local rigidBodyComponent = entity:get(PhysicsComponents.RigidBody)
    local body = rigidBodyComponent and rigidBodyComponent:getRigidBody()
    if not body then
        return nil
    end

    local targetable = assert(entity:get(ConstructComponents.Targetable), "a valid target is targetable")
    if out then
        out.id = entity.id
        out.entity = entity
        out.body = body
        out.position = body:getPos()
        out.enabled = targetable:isEnabled()
        out.sizeClass = targetable:getSizeClass()
        out.label = nil
        return out
    end
    return {
        id = entity.id,
        entity = entity,
        body = body,
        position = body:getPos(),
        enabled = targetable:isEnabled(),
        sizeClass = targetable:getSizeClass(),
    }
end

---@param turret TurretComponent
---@return WeaponDefinition|nil
local resolveWeapon = function(turret)
    return WeaponSystem:resolveWeapon(turret)
end

local EMPTY = {}

---@param state WeaponBattery
---@return WeaponAIConfig
function AIWeaponSystem:getWeaponAIConfig(state)
    if state.aiConfig then
        return state.aiConfig
    end

    local mount = state.turrets and state.turrets[1]
    local weapon = mount
        and (state.getResolvedWeapon and state:getResolvedWeapon(1) or resolveWeapon(mount.component))
        or state.weapon
    local maxRange = LoadoutRangePolicy.batteryMaxRange(state)
    local targetRange = maxRange > 0 and maxRange or nil

    if weapon or targetRange then
        if state._cachedAIConfig
            and state._cachedAIConfigWeapon == weapon
            and state._cachedAIConfigRange == targetRange
        then
            return state._cachedAIConfig
        end
        local firePolicy = (weapon and weapon.firePolicy) or EMPTY
        local cfg = {
            targetRange = targetRange,
            defaultMode = firePolicy.defaultMode,
            modeBySizeClass = firePolicy.modeBySizeClass,
        }
        state._cachedAIConfig = cfg
        state._cachedAIConfigWeapon = weapon
        state._cachedAIConfigRange = targetRange
        return cfg
    end

    return EMPTY
end

-- Acquire target candidates from the ECS registry: every live entity with
-- a Targetable component (and a rigid body) is a potential contact. This
-- keeps weapon targeting generic - no scenario table required.
---@return AITargetRecord[]
function AIWeaponSystem:getCandidatesFromRegistry()
    ---@type AITargetRecord[]
    local candidates = {}
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        local record = targetRecord(entity)
        if record then
            record.label = targetable:getTeam() .. ":" .. targetable:getSizeClass()
            candidates[#candidates + 1] = record
        end
    end
    return candidates
end

---Candidate resolution order:
---1. state.mountTargetRecords (dense per-mount assignments from WeaponBattery) - deduplicated.
---2. state.targetCandidates (explicit list supplied by the host state).
---3. ECS registry scan over Targetable entities.
---@param state WeaponBattery
---@return (WeaponContact|AITargetRecord)[]
function AIWeaponSystem:getCandidates(state)
    -- 1. Dense per-mount assignments: collect distinct contacts already engaged (zero allocations).
    local mountTargetRecords = state.mountTargetRecords
    if mountTargetRecords and state.hasMountTargets then
        local candidates = state._aiCandidates
        if not candidates then
            candidates = {}
            state._aiCandidates = candidates
        end
        local seenStamp = (state._aiSeenStamp or 0) + 1
        state._aiSeenStamp = seenStamp
        local count = 0
        local mountCount = state.mountCount or #state.turrets
        for i = 1, mountCount do
            local candidate = mountTargetRecords[i]
            if candidate and candidate._aiSeenStamp ~= seenStamp then
                candidate._aiSeenStamp = seenStamp
                count = count + 1
                candidates[count] = candidate
            end
        end
        for i = #candidates, count + 1, -1 do
            candidates[i] = nil
        end
        if count > 0 then
            return candidates
        end
    end

    -- 2. Host-supplied explicit list.
    if state.targetCandidates then
        return state.targetCandidates
    end

    -- 3. ECS registry scan.
    return self:getCandidatesFromRegistry()
end

---@param state WeaponBattery
---@param dt number
function AIWeaponSystem:update(state, dt)
    local control = state.control
    local targeting = state.targeting
    if not control or not control:isActive() then
        if state.aiWasActive then
            control:setTriggerHeld(false)
            state.aiWasActive = false
        end
        return
    end

    local aiConfig = self:getWeaponAIConfig(state)
    local hasExplicitRange = state.aiConfig ~= nil and state.aiConfig.targetRange ~= nil
    local range = aiConfig.targetRange
        or (targeting and targeting:getRange())
        or math.huge
    if not hasExplicitRange and range < math.huge then
        range = range * LoadoutRangePolicy.batteryRangeScale(state)
    end
    local origin = state.capitalBody and state.capitalBody:getPos()
    if not origin and state.turrets and state.turrets[1] then
        origin = state.turrets[1].body:getPos()
    end
    if not origin then
        control:setTriggerHeld(false)
        return
    end

    -- Per-role prioritized selection: PD hunts small contacts, line/heavy
    -- batteries prefer larger hulls; distance breaks ties. The current
    -- target is kept unless a candidate scores decisively better OR the
    -- rotation timer expires (spreads damage across contacts).
    local candidates = self:getCandidates(state)
    local current = targeting and targeting:getTarget()
    state.aiTargetRotationTimer = (state.aiTargetRotationTimer or 0) + dt
    local rotate = state.aiTargetRotationTimer >= (state.aiTargetRotationInterval or 8.0)
    if rotate then
        state.aiTargetRotationTimer = 0
        current = nil -- force re-selection, excluding nothing but resetting hysteresis
    end
    local excludeEntity = nil
    if rotate and #candidates > 1 then
        -- Prefer a different contact than the one we just left.
        excludeEntity = targeting and targeting:getTarget()
    end
    local pool = candidates
    if excludeEntity then
        local filtered = state._aiFilteredCandidates
        if not filtered then
            filtered = {}
            state._aiFilteredCandidates = filtered
        end
        local filteredCount = 0
        for i = 1, #candidates do
            local candidate = candidates[i]
            if candidate.entity ~= excludeEntity then
                filteredCount = filteredCount + 1
                filtered[filteredCount] = candidate
            end
        end
        for i = #filtered, filteredCount + 1, -1 do
            filtered[i] = nil
        end
        if filteredCount > 0 then
            pool = filtered
        end
    end
    local selected, _ = WeaponSystem:selectPriorityTarget(
        origin,
        pool,
        range,
        state.aiWeaponCombatRole,
        rotate and nil or current)
    ---@type WeaponContact|AITargetRecord|nil
    local currentRecord = nil
    if selected and isValidTarget(selected.entity) then
        if selected.body and selected.sizeClass then
            currentRecord = selected
        else
            local scratch = state._aiTargetRecordScratch
            if scratch then
                currentRecord = targetRecord(selected.entity, scratch)
            else
                currentRecord = targetRecord(selected.entity)
                state._aiTargetRecordScratch = currentRecord
            end
        end
    end

    if not currentRecord then
        if targeting then
            targeting:setTarget(nil)
        end
        state.weaponTargetEntity = nil
        state.weaponTargetBody = nil
        state.aiTargetSizeClass = nil
        control:setTriggerHeld(false)
        state.aiWasActive = true
        return
    end

    if state.weaponTargetEntity ~= currentRecord.entity then
        Log.Info(string.format(
            "WeaponSystem AI target: entity %s (sizeClass %s)",
            tostring(currentRecord.entity and currentRecord.entity.id or "?"),
            tostring(currentRecord.sizeClass)))
    end
    if targeting then
        targeting:setTarget(currentRecord.entity)
    end
    state.weaponTargetEntity = currentRecord.entity
    state.weaponTargetBody = currentRecord.body
    state.aiTargetSizeClass = currentRecord.sizeClass
    control:setMode(WeaponSystem:selectFireMode(currentRecord.sizeClass, aiConfig))
    control:setTriggerHeld(true)
    state.aiWasActive = true
end

return AIWeaponSystem

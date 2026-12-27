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
local FieldMark = require("Shared.Helpers.FieldMark")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local clearTable = require("table.clear")

local EMPTY = {}
-- Where the battery that is thinking is (read each turn, kept by nobody).
local scratchOrigin = Position()

---@class AIWeaponSystem
local AIWeaponSystem = {}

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

---`entity` as a target: its rigid body and size class; for one with no body (a missile in flight) its
---candidate's, when that holds a mark of it (`FieldMark`). Nil when it can't be one now.
---@param entity Entity
---@param candidate table|nil
---@return RigidBody|FieldMark|nil body
---@return string|nil sizeClass
local function targetOf(entity, candidate)
    if not isValidTarget(entity) then
        return nil
    end

    local rigidBodyComponent = entity:get(PhysicsComponents.RigidBody)
    local body = rigidBodyComponent and rigidBodyComponent:getRigidBody()
    if not body then
        local mark = candidate and candidate.body
        if FieldMark.is(mark) and mark:isCurrent() then return mark, candidate.sizeClass end
        return nil
    end

    return body, entity:get(ConstructComponents.Targetable):getSizeClass()
end

local resolveWeapon = function(turret)
    return WeaponSystem:resolveWeapon(turret)
end

function AIWeaponSystem:getWeaponAIConfig(state)
    if state.aiConfig then
        return state.aiConfig
    end

    -- Its first weapon's, read each time (a turret may be given another): in a table of the battery's.
    local mount = state.turrets and state.turrets[1]
    if not mount then return EMPTY end
    local weapon = resolveWeapon(mount.component)
    local weaponAI, firePolicy = weapon.ai or EMPTY, weapon.firePolicy or EMPTY
    local config = state.weaponAIConfig
    if not config then
        config = {}
        state.weaponAIConfig = config
    end
    config.targetRange = weaponAI.targetRange
    config.defaultMode, config.modeBySizeClass = firePolicy.defaultMode, firePolicy.modeBySizeClass
    return config
end

-- Acquire target candidates from the contact index (`ContactIndex`): every
-- enabled, intact contact with a rigid body is a potential contact. This
-- keeps weapon targeting generic - no scenario table required.
function AIWeaponSystem:getCandidatesFromRegistry()
    local rows, count = ContactIndex:all()
    local candidates = {}
    for i = 1, count do
        local row = rows[i]
        if row.enabled and row.source == "body" and not row.destroyed and row.entity:isValid() then
            candidates[#candidates + 1] = {
                id = row.id,
                entity = row.entity,
                body = row.body,
                position = row.position,
                enabled = true,
                sizeClass = row.sizeClass,
                label = row.team .. ":" .. row.sizeClass,
            }
        end
    end
    return candidates
end

---Candidate resolution order:
---1. state.mountTargetByMount values (per-mount assignments from an
---   external coordinator) - deduplicated into a candidate set.
---2. state.targetCandidates (explicit list supplied by the host state).
---3. ECS registry scan over Targetable entities.
---@return table[] candidates A list for this turn (the battery's own, filled anew at the next)
---@return boolean assigned Whether they are the mounts' own assignments (1.)
function AIWeaponSystem:getCandidates(state)
    -- 1. Per-mount assignments: collect distinct contacts already engaged.
    local store = state.candidateStore
    if not store then
        store = { assigned = {}, list = {} }
        state.candidateStore = store
    end
    local assigned, candidates = store.assigned, store.list
    clearTable(assigned)
    clearTable(candidates)
    local targets, records = state.mountTargetByMount, state.contactRecords
    -- JIT note: `next` first, as in `WeaponTrackingSystem`: a loop over nothing keeps aborting.
    if targets and records and next(targets) ~= nil then
        for _, body in pairs(targets) do
            local candidate = records[body]
            if candidate and not assigned[candidate.id] then
                assigned[candidate.id] = true
                candidates[#candidates + 1] = candidate
            end
        end
    end
    if #candidates > 0 then
        return candidates, true
    end

    -- 2. Host-supplied explicit list.
    if state.targetCandidates then
        return state.targetCandidates
    end

    -- 3. ECS registry scan.
    return self:getCandidatesFromRegistry()
end

---@param state table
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
    local range = aiConfig.targetRange
        or (targeting and targeting:getRange())
        or math.huge
    local origin = state.capitalBody and state.capitalBody:getPos(scratchOrigin)
    if not origin and state.turrets and state.turrets[1] then
        origin = state.turrets[1].body:getPos(scratchOrigin)
    end
    if not origin then
        control:setTriggerHeld(false)
        return
    end

    -- Per-role prioritized selection: PD hunts small contacts, line/heavy
    -- batteries prefer larger hulls; distance breaks ties. The current
    -- target is kept unless a candidate scores decisively better OR the
    -- rotation timer expires (spreads damage across contacts).
    local candidates, assigned = self:getCandidates(state)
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
        local filtered = {}
        for _, candidate in ipairs(candidates) do
            if candidate.entity ~= excludeEntity then
                table.insert(filtered, candidate)
            end
        end
        if #filtered > 0 then
            pool = filtered
        end
    end
    -- The commander's choice first, while it is a candidate in range.
    local selected = nil
    local focus = state.focusTargetEntity
    if focus then
        for _, candidate in ipairs(candidates) do
            if candidate.entity == focus and candidate.enabled ~= false and candidate.position then
                local dx, dy, dz = candidate.position.x - origin.x, candidate.position.y - origin.y,
                    candidate.position.z - origin.z
                if dx * dx + dy * dy + dz * dz <= range * range then selected = candidate end
                break
            end
        end
    end
    selected = selected or WeaponSystem:selectPriorityTarget(
        origin,
        pool,
        range,
        state.aiWeaponCombatRole,
        rotate and nil or current)
    -- Nothing the battery's own role engages: the nearest contact one of its mounts took by its own
    -- role (point defence's missile, on a battery of line guns), so the trigger serves the mounts
    -- that have work.
    if not selected and assigned then
        selected = WeaponSystem:selectNearestTarget(origin, pool, range)
    end
    local target, body, sizeClass = selected and selected.entity, nil, nil
    if target then body, sizeClass = targetOf(target, selected) end

    if not body then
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

    if state.weaponTargetEntity ~= target then
        Log.Info("WeaponSystem AI target: entity %s (sizeClass %s)", tostring(target.id), tostring(sizeClass))
    end
    if targeting then
        targeting:setTarget(target)
    end
    state.weaponTargetEntity = target
    state.weaponTargetBody = body
    state.aiTargetSizeClass = sizeClass
    control:setMode(WeaponSystem:selectFireMode(sizeClass, aiConfig))
    control:setTriggerHeld(true)
    state.aiWasActive = true
end

return AIWeaponSystem

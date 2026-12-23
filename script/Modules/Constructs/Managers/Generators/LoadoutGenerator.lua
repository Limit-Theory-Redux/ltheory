---Assigns weapons to discovered mounts.
---expand() walks explicit per-mount entries first, then policy rules
---(selector match, per-size-class assignment tables, fallback), mirroring
---entries across mount pairs. build() resolves each identity through a
---resolver, enforces mount/weapon size compatibility and role/identity
---quotas, and returns the loadout keyed by mount id.
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")

---@class (exact) LoadoutGenerator
---@overload fun(): LoadoutGenerator
local LoadoutGenerator = Class("LoadoutGenerator", function() end)



---@class (exact) WeaponIdentity
---@field weaponId? integer
---@field weaponRef? ProceduralContentRef

---@class (exact) LoadoutEntry: WeaponIdentity
---@field mountId? string
---@field generatedKey? string
---@field weapon? WeaponDefinition

---@class (exact) ResolvedLoadoutEntry: LoadoutEntry
---@field mountId string
---@field weapon WeaponDefinition

---@class (exact) LoadoutPolicyRule
---@field when? table<string, string|number|boolean>
---@field selector? table<string, string|number|boolean>
---@field entry? LoadoutEntry
---@field assignment? LoadoutEntry

---@class (exact) LoadoutPolicyQuota
---@field allowUnpaired? boolean
---@field generatedKey? string
---@field minimumPairs? integer
---@field minimumUnits? integer

---@class (exact) LoadoutPolicy
---@field rules? LoadoutPolicyRule[]
---@field sizeClassAssignments? table<string, LoadoutEntry[]>
---@field byMountSizeClass? table<string, LoadoutEntry[]>
---@field fallback? LoadoutEntry
---@field mirrorPairs? boolean
---@field allowAsymmetricOverrides? boolean
---@field quotas? table<string, LoadoutPolicyQuota>

---@class (exact) LoadoutPlan
---@field loadoutByMount table<string, ResolvedLoadoutEntry>
---@field loadout ResolvedLoadoutEntry[]
---@field rawLoadoutByMount table<string, LoadoutEntry>

---@type table<string, fun(mount: DiscoveredHullMount): string|number|boolean|nil>
local MOUNT_SELECTOR_FIELDS = {
    mountId = function(m) return m.mountId end,
    socketId = function(m) return m.socketId end,
    pairId = function(m) return m.pairId end,
    zone = function(m) return m.zone end,
    side = function(m) return m.side end,
    surfaceBand = function(m) return m.surfaceBand end,
    mountSizeClass = function(m) return m.mountSizeClass end,
    mountRole = function(m) return m.mountRole end,
    footprintRadius = function(m) return m.footprintRadius end,
    forwardClearance = function(m) return m.forwardClearance end,
    weaponId = function(m) return m.weaponId end,
    toolKind = function(m) return m.toolKind end,
    minimumTurretScale = function(m) return m.minimumTurretScale end,
    yawMin = function(m) return m.yawMin end,
    yawMax = function(m) return m.yawMax end,
    pitchMin = function(m) return m.pitchMin end,
    pitchMax = function(m) return m.pitchMax end,
    zoneMatch = function(m) return m.zoneMatch end,
    sideMatch = function(m) return m.sideMatch end,
}

---@param mount DiscoveredHullMount
---@param selector table<string, string|number|boolean>|nil
---@return boolean
local function matchesAssignmentRule(mount, selector)
    for key, value in pairs(selector or {}) do
        local getter = MOUNT_SELECTOR_FIELDS[key]
        ---@type string|number|boolean|nil
        local actual = getter and getter(mount) or nil
        if key == "mountSizeClass" then
            local normActual = type(actual) == "string" and WeaponMountSizing:normalize(actual) or nil
            local normExpected = type(value) == "string" and WeaponMountSizing:normalize(value) or nil
            if normActual ~= normExpected then
                return false
            end
        elseif actual ~= value then
            return false
        end
    end
    return true
end

---@param policy LoadoutPolicy
---@param mount DiscoveredHullMount
---@param cursors table<string, integer>
---@return LoadoutEntry|nil
local function selectPolicyEntry(policy, mount, cursors)
    for _, rule in ipairs(policy.rules or {}) do
        local selector = rule.when or rule.selector or {}
        if matchesAssignmentRule(mount, selector) then
            local entry = rule.entry or rule.assignment
            assert(type(entry) == "table",
                "loadout policy rules require an entry table")
            return table.copy(entry)
        end
    end

    local sizeClass = mount.mountSizeClass
        and WeaponMountSizing:normalize(mount.mountSizeClass)
    local assignments = policy.sizeClassAssignments
        or policy.byMountSizeClass
        or {}
    local choices = sizeClass and assignments[sizeClass]
    if sizeClass and choices and #choices > 0 then
        cursors[sizeClass] = (cursors[sizeClass] or 0) + 1
        local choice = choices[((cursors[sizeClass] - 1) % #choices) + 1]
        return table.copy(choice)
    end

    if policy.fallback then
        return table.copy(policy.fallback)
    end
    return nil
end

---Expand explicit entries and deterministic policy assignments over discovered mounts.
---@param mounts DiscoveredHullMount[] Ordered mount records from HullMountDiscovery.
---@param explicitLoadout LoadoutEntry[]|nil Explicit mount-to-identity entries.
---@param policy LoadoutPolicy|nil Mirroring, selector, and size policy.
---@return table<string, LoadoutEntry>
function LoadoutGenerator:expand(mounts, explicitLoadout, policy)
    assert(type(mounts) == "table", "loadout expansion requires discovered mounts")

    ---@type table<string, LoadoutEntry>
    local loadoutByMount = {}
    ---@type table<string, DiscoveredHullMount>
    local discoveredByMountId = {}
    for _, mount in ipairs(mounts) do
        assert(type(mount.mountId) == "string" and #mount.mountId > 0,
            "discovered hull mount requires a non-empty mountId")
        assert(not discoveredByMountId[mount.mountId],
            "hull discovery produced a duplicate mountId: " .. mount.mountId)
        discoveredByMountId[mount.mountId] = mount
    end

    for index, entry in ipairs(explicitLoadout or {}) do
        assert(type(entry) == "table" and entry.mountId,
            "loadout entry " .. tostring(index) .. " requires a mountId")
        local mountId = entry.mountId
        ---@cast mountId -nil
        assert(discoveredByMountId[mountId],
            "loadout references unknown mount: " .. mountId)
        assert(not loadoutByMount[mountId],
            "loadout contains duplicate mount: " .. mountId)
        local copied = table.copy(entry)
        loadoutByMount[mountId] = copied
    end

    if not policy then
        return loadoutByMount
    end

    ---@type table<string, DiscoveredHullMount[]>
    local pairsById = {}
    ---@type string[]
    local pairOrder = {}
    for _, mount in ipairs(mounts) do
        local pairId = mount.pairId
        if pairId then
            if not pairsById[pairId] then
                pairsById[pairId] = {}
                table.insert(pairOrder, pairId)
            end
            table.insert(pairsById[pairId], mount)
        end
    end

    ---@type table<string, integer>
    local cursors = {}
    ---@type table<string, boolean>
    local processedPairs = {}
    for _, mount in ipairs(mounts) do
        local pairId = mount.pairId
        if pairId and policy.mirrorPairs ~= false and not processedPairs[pairId] then
            local members = pairsById[pairId]
            assert(#members == 2,
                "mirrored loadout policy requires exactly two mounts for pair " .. pairId)
            local first = members[1]
            local second = members[2]
            local firstEntry = loadoutByMount[first.mountId]
            local secondEntry = loadoutByMount[second.mountId]
            if firstEntry and not secondEntry then
                secondEntry = table.copy(firstEntry)
                secondEntry.mountId = second.mountId
                loadoutByMount[second.mountId] = secondEntry
            elseif secondEntry and not firstEntry then
                firstEntry = table.copy(secondEntry)
                firstEntry.mountId = first.mountId
                loadoutByMount[first.mountId] = firstEntry
            elseif firstEntry and secondEntry then
                if policy.allowAsymmetricOverrides ~= true then
                    local firstIdentity = firstEntry.generatedKey
                        or firstEntry.weaponId
                        or (firstEntry.weaponRef and firstEntry.weaponRef.canonicalKey)
                    local secondIdentity = secondEntry.generatedKey
                        or secondEntry.weaponId
                        or (secondEntry.weaponRef and secondEntry.weaponRef.canonicalKey)
                    assert(firstIdentity == secondIdentity,
                        "explicit mirrored loadout overrides must be symmetric for pair " .. pairId)
                end
            elseif not firstEntry and not secondEntry then
                assert(first.mountSizeClass == nil
                    or second.mountSizeClass == nil
                    or WeaponMountSizing:normalize(first.mountSizeClass)
                    == WeaponMountSizing:normalize(second.mountSizeClass),
                    "mirrored loadout pair has incompatible mount sizes: " .. pairId)
                if policy.allowAsymmetricOverrides == true then
                    -- Consult the policy per mount so per-mount rules can
                    -- differentiate pair members (e.g. color variants).
                    local firstSelected = selectPolicyEntry(policy, first, cursors)
                    if firstSelected then
                        firstSelected.mountId = first.mountId
                        loadoutByMount[first.mountId] = firstSelected
                    end
                    local secondSelected = selectPolicyEntry(policy, second, cursors)
                    if secondSelected then
                        secondSelected.mountId = second.mountId
                        loadoutByMount[second.mountId] = secondSelected
                    end
                else
                    local selected = selectPolicyEntry(policy, first, cursors)
                    if selected then
                        selected.mountId = first.mountId
                        loadoutByMount[first.mountId] = selected
                        local mirrored = table.copy(selected)
                        mirrored.mountId = second.mountId
                        loadoutByMount[second.mountId] = mirrored
                    end
                end
            end
            processedPairs[pairId] = true
        elseif not pairId and not loadoutByMount[mount.mountId] then
            local selected = selectPolicyEntry(policy, mount, cursors)
            if selected then
                selected.mountId = mount.mountId
                loadoutByMount[mount.mountId] = selected
            end
        end
    end

    for _, pairId in ipairs(pairOrder) do
        if not processedPairs[pairId] then
            for _, mount in ipairs(pairsById[pairId]) do
                if not loadoutByMount[mount.mountId] then
                    local selected = selectPolicyEntry(policy, mount, cursors)
                    if selected then
                        selected.mountId = mount.mountId
                        loadoutByMount[mount.mountId] = selected
                    end
                end
            end
        end
    end

    return loadoutByMount
end

---Validate role/identity quotas against the resolved loadout.
---@param policy LoadoutPolicy|nil
---@param mounts DiscoveredHullMount[]
---@param loadoutByMount table<string, LoadoutEntry>
function LoadoutGenerator:validateQuotas(policy, mounts, loadoutByMount)
    for role, quota in pairs((policy and policy.quotas) or {}) do
        ---@type table<string, DiscoveredHullMount[]>
        local unitsById = {}
        for _, mount in ipairs(mounts) do
            if mount.mountRole == role then
                local unitId = mount.pairId or mount.mountId
                unitsById[unitId] = unitsById[unitId] or {}
                table.insert(unitsById[unitId], mount)
            end
        end

        local satisfiedUnits = 0
        for _, unit in pairs(unitsById) do
            local completePair = #unit == 2
                or (#unit == 1 and quota.allowUnpaired == true)
            if completePair then
                local satisfied = true
                for _, mount in ipairs(unit) do
                    local entry = loadoutByMount[mount.mountId]
                    if not entry then
                        satisfied = false
                        break
                    end
                    if quota.generatedKey ~= nil
                        and entry.generatedKey ~= quota.generatedKey
                    then
                        satisfied = false
                        break
                    end
                end
                if satisfied then
                    satisfiedUnits = satisfiedUnits + 1
                end
            end
        end

        local minimumPairs = quota.minimumPairs or quota.minimumUnits or 0
        assert(satisfiedUnits >= minimumPairs,
            "loadout policy quota for role " .. tostring(role)
            .. " requires " .. tostring(minimumPairs)
            .. " satisfied mirrored units, got " .. tostring(satisfiedUnits))
    end
end

---Resolve identities and enforce physical mount capacity.
---@param mounts DiscoveredHullMount[]
---@param explicitLoadout LoadoutEntry[]|nil
---@param policy LoadoutPolicy|nil
---@param resolver fun(entry: LoadoutEntry): WeaponDefinition, WeaponIdentity
---@param options { requireAll?: boolean }|nil
---@return LoadoutPlan result
function LoadoutGenerator:build(mounts, explicitLoadout, policy, resolver, options)
    assert(type(resolver) == "function", "loadout generation requires an identity resolver")
    options = options or {}
    local rawLoadoutByMount = self:expand(mounts, explicitLoadout, policy)
    ---@type table<string, ResolvedLoadoutEntry>
    local loadoutByMount = {}
    ---@type ResolvedLoadoutEntry[]
    local resolvedLoadout = {}

    for _, mount in ipairs(mounts) do
        local entry = rawLoadoutByMount[mount.mountId]
        if entry then
            local weapon, identity = resolver(entry)
            assert(weapon and type(identity) == "table",
                "loadout resolver returned no weapon identity for " .. mount.mountId)
            local fits = WeaponMountSizing:fits(
                mount.mountSizeClass,
                weapon.mountSizeClass)
            if mount.allowedSizeClasses then
                local allowed = false
                for _, allowedSizeClass in ipairs(mount.allowedSizeClasses) do
                    if weapon.mountSizeClass
                        and WeaponMountSizing:normalize(allowedSizeClass)
                        == WeaponMountSizing:normalize(weapon.mountSizeClass)
                    then
                        allowed = true
                        break
                    end
                end
                fits = fits and allowed
            end
            assert(fits,
                "weapon mount size is incompatible with mount " .. mount.mountId
                .. " (mount=" .. tostring(mount.mountSizeClass)
                .. ", weapon=" .. tostring(weapon.mountSizeClass) .. ")")
            ---@type ResolvedLoadoutEntry
            local resolved = {
                mountId = entry.mountId or mount.mountId,
                generatedKey = entry.generatedKey,
                weaponId = identity.weaponId,
                weaponRef = identity.weaponRef,
                weapon = weapon,
            }
            loadoutByMount[mount.mountId] = resolved
            table.insert(resolvedLoadout, resolved)
        end
    end

    self:validateQuotas(policy, mounts, loadoutByMount)
    if options.requireAll ~= false then
        for _, mount in ipairs(mounts) do
            assert(loadoutByMount[mount.mountId],
                "loadout is missing mount: " .. mount.mountId)
        end
    end

    return {
        rawLoadoutByMount = rawLoadoutByMount,
        loadoutByMount = loadoutByMount,
        loadout = resolvedLoadout,
    }
end

return LoadoutGenerator()

---@class RuleEvaluator
local RuleEvaluator = {}

---What a rule gives for the range (or type entry) its condition matched: Weighted draws with the
---entry's `weights`, Fixed gives its `value`, Chance draws against its `chance`, Range draws between
---its `from` and `to` (else the rule's `min` and `max`); Count draws a whole number the same way.
---@param rng RNG
---@param rule Rule
---@param entry table
---@return any
local function fromEntry(rng, rule, entry)
    if rule.type == Enums.Gen.Rule.Weighted then
        return RuleEvaluator.evaluateWeighted(rng, rule.values, entry.weights)
    elseif rule.type == Enums.Gen.Rule.Fixed then
        return entry.value
    elseif rule.type == Enums.Gen.Rule.Chance then
        return rng:getUniformRange(0, 1) < (entry.chance or rule.value or 0.5)
    elseif rule.type == Enums.Gen.Rule.Range then
        return rng:getUniformRange(entry.from or rule.min or 0, entry.to or rule.max or 1)
    elseif rule.type == Enums.Gen.Rule.Count then
        return rng:getInt(entry.from or rule.min or 0, entry.to or rule.max or 0)
    end
    return nil
end

-- Conditions on a number in the context, matched by `ranges` ({ min, max, ... }, first match wins).
---@type table<integer, string>
local rangeKeys = {
    [Enums.Gen.Condition.Density] = "density",
    [Enums.Gen.Condition.GalacticRadius] = "galacticRadius",
    [Enums.Gen.Condition.Habitability] = "habitability",
    [Enums.Gen.Condition.Danger] = "danger",
    [Enums.Gen.Condition.ClusterSize] = "clusterSize",
    [Enums.Gen.Condition.SystemCount] = "systemCount",
}

-- Conditions on a name in the context, matched by `types` (a table by name).
---@type table<integer, string>
local typeKeys = {
    [Enums.Gen.Condition.Region] = "region",
    [Enums.Gen.Condition.GalaxyShape] = "shape",
}

---What a rule gives as if it had no condition: its `default` if it has one, else a draw by its type
---(Weighted by its own weights). The galaxy conditions fall back to it when nothing matches or the
---context lacks their value (a star system generated outside a galaxy), so that a condition only
---steers a rule where it applies.
---@param rng RNG
---@param rule Rule
---@return any
local function unconditioned(rng, rule)
    if rule.default ~= nil then return rule.default end
    return fromEntry(rng, rule, {})
end

---@param key string|nil nil: the condition's own `key`
local function rangeHandler(key)
    return function(rng, rule, context, ruleLabel)
        if not rule.condition.ranges then
            Log.Error("Rule '%s': its condition has no `ranges`", tostring(ruleLabel))
            return unconditioned(rng, rule)
        end
        local v = context:get(key or rule.condition.key)
        if v == nil then return unconditioned(rng, rule) end
        for _, range in ipairs(rule.condition.ranges) do
            if v >= (range.min or -math.huge) and v <= (range.max or math.huge) then return fromEntry(rng, rule, range) end
        end
        return unconditioned(rng, rule)
    end
end

---@param key string
local function typeHandler(key)
    return function(rng, rule, context, ruleLabel)
        if not rule.condition.types then
            Log.Error("Rule '%s': its condition has no `types`", tostring(ruleLabel))
            return unconditioned(rng, rule)
        end
        local v = context:get(key)
        local entry = v ~= nil and rule.condition.types[v]
        if not entry then return unconditioned(rng, rule) end
        return fromEntry(rng, rule, entry)
    end
end

---@type table<integer, fun(rng: RNG, rule: Rule, context: GenerationContext, ruleLabel: string|nil): any>
local conditionHandlers = {
    [Enums.Gen.Condition.OrbitRadius] = function(rng, rule, context)
        local orbitRadius = context:get("orbitRadius")
        if not orbitRadius then return nil end
        for _, range in ipairs(rule.condition.ranges) do
            if orbitRadius >= range.min and orbitRadius <= range.max then
                if rule.type == Enums.Gen.Rule.Range then
                    return rng:getUniformRange(
                        range.minSize or range.minTemp or range.minGravity or range.minWidth or range.minDensity or range.minDistance or
                        range.min,
                        range.maxSize or range.maxTemp or range.maxGravity or range.maxWidth or range.maxDensity or range.maxDistance or
                        range.max
                    )
                elseif rule.type == Enums.Gen.Rule.Weighted then
                    return RuleEvaluator.evaluateWeighted(rng, rule.values, range.weights)
                end
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.PlanetType] = function(rng, rule, context)
        local planetType = context:get("planetType")
        if planetType and rule.condition.types[planetType] then
            local typeConfig = rule.condition.types[planetType]
            if rule.type == Enums.Gen.Rule.Weighted then
                -- Check if typeConfig has weights (for asteroid rings, etc.)
                if typeConfig.weights then
                    -- Use the weights override with the rule's values
                    return RuleEvaluator.evaluateWeighted(rng, rule.values, typeConfig.weights)
                else
                    -- No specific weights for this planet type, use defaults
                    Log.Warn("No weights for PlanetType %s, falling back to rule.values", tostring(planetType))
                    return RuleEvaluator.evaluateWeighted(rng, rule.values, nil)
                end
            elseif rule.type == Enums.Gen.Rule.Chance then
                local chance = typeConfig.chance or rule.value or 0.5
                return rng:getUniformRange(0, 1) < chance
            elseif rule.type == Enums.Gen.Rule.Fixed then
                return typeConfig.value
            end
        end
        -- Planet type not found or no condition, fall back to defaults
        Log.Debug("PlanetType %s not in condition or no planetType, using default evaluation", tostring(planetType))
        if rule.type == Enums.Gen.Rule.Weighted and rule.values and #rule.values > 0 then
            return RuleEvaluator.evaluateWeighted(rng, rule.values, nil)
        end
        return rule.default or nil
    end,
    [Enums.Gen.Condition.PlanetSize] = function(rng, rule, context)
        local planetSize = context:get("planetSize")
        if not planetSize then return nil end
        for _, range in ipairs(rule.condition.ranges) do
            if planetSize >= range.min and planetSize <= range.max then
                return rng:getUniformRange(range.minGravity or range.minDistance, range.maxGravity or range.maxDistance)
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.SystemAge] = function(rng, rule, context)
        local systemAge = context:get("systemAge")
        if not systemAge then return nil end
        for _, range in ipairs(rule.condition.ranges) do
            if systemAge >= range.min and systemAge <= range.max then
                if rule.type == Enums.Gen.Rule.Weighted then
                    return RuleEvaluator.evaluateWeighted(rng, rule.values, range.weights)
                elseif rule.type == Enums.Gen.Rule.Fixed then
                    return range.value
                end
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.StarCount] = function(rng, rule, context)
        local starCount = context:get("starCount")
        if not starCount then
            Log.Error("StarCount condition requires starCount in context")
            return rule.default or Enums.Gen.StarSystemTypes.Single
        end
        for _, range in ipairs(rule.condition.ranges) do
            if starCount >= range.min and starCount <= range.max then
                if rule.type == Enums.Gen.Rule.Fixed then
                    return range.value
                end
            end
        end
        Log.Debug("StarCount condition not met, using default")
        return rule.default or Enums.Gen.StarSystemTypes.Single
    end,
    [Enums.Gen.Condition.StarType] = function(rng, rule, context)
        local starType = context:get("starType")
        if not starType then return nil end
        local typeRules = rule.condition.types[starType]
        if typeRules then
            return rng:getUniformRange(typeRules.min, typeRules.max)
        end
        return nil
    end,
    [Enums.Gen.Condition.StarMass] = function(rng, rule, context)
        local starMass = context:get("starMass")
        if not starMass then return nil end
        for _, range in ipairs(rule.condition.ranges) do
            if starMass >= range.min and starMass <= range.max then
                return rng:getUniformRange(range.minLuminosity, range.maxLuminosity)
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.StarIndex] = function(rng, rule, context)
        local starIndex = context:get("starIndex")
        if not starIndex then
            Log.Error("StarIndex condition requires starIndex in context")
            return rule.default or Position(0, 0, 0)
        end
        for _, range in ipairs(rule.condition.ranges) do
            if starIndex >= range.min and starIndex <= range.max then
                return range.value
            end
        end
        return rule.default or Position(0, 0, 0)
    end,
    [Enums.Gen.Condition.SystemMetallicity] = function(rng, rule, context)
        local systemMetallicity = context:get("systemMetallicity") or 0.01
        for _, range in ipairs(rule.condition.ranges) do
            if systemMetallicity >= range.min and systemMetallicity <= range.max then
                local weights = {}
                for _, v in ipairs(rule.values) do
                    local key = type(v.value) == "table" and v.value.type or v.value
                    local adjustedWeight = v.weight * (range.weights[key] or 1.0)
                    table.insert(weights, { value = v.value, weight = adjustedWeight })
                end
                return RuleEvaluator.evaluateWeighted(rng, weights, nil)
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.PlanetCount] = function(rng, rule, context)
        local planetCount = context:get("planetCount")
        if not planetCount then return nil end
        for _, range in ipairs(rule.condition.ranges) do
            if planetCount >= range.min and planetCount <= range.max then
                return rng:getInt(range.min, range.max)
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.Combined] = function(rng, rule, context)
        for _, criterion in ipairs(rule.condition.criteria) do
            local allConditionsMet = true
            for _, cond in ipairs(criterion.conditions) do
                local value
                if cond.type == Enums.Gen.Condition.SystemAge then
                    value = context:get("systemAge")
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("SystemAge condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.StarCount then
                    value = context:get("starCount") or 1
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("StarCount condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.SystemMetallicity then
                    value = context:get("systemMetallicity") or 0.01
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("SystemMetallicity condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.PlanetCount then
                    value = context:get("planetCount")
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("PlanetCount condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.OrbitRadius then
                    value = context:get("orbitRadius")
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("OrbitRadius condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.PlanetSize then
                    value = context:get("planetSize")
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("PlanetSize condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.StarType then
                    value = context:get("starType")
                    if not value or not cond.types or not cond.types[value] then
                        Log.Debug("StarType condition unmet: value=%s, expected types=%s", tostring(value), table.tostring(cond.types))
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.StarMass then
                    value = context:get("starMass")
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("StarMass condition unmet: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.StarIndex then
                    value = context:get("starIndex")
                    if not value or value < cond.min or value > cond.max then
                        Log.Debug("StarIndex condition failed: value=%s, min=%s, max=%s", tostring(value), cond.min, cond.max)
                        allConditionsMet = false
                        break
                    end
                elseif cond.type == Enums.Gen.Condition.PlanetType then
                    value = context:get("planetType")
                    if not value or not cond.types or not cond.types[value] then
                        Log.Debug("PlanetType condition unmet: value=%s, expected types=%s", tostring(value), table.tostring(cond.types))
                        allConditionsMet = false
                        break
                    end
                elseif rangeKeys[cond.type] or cond.type == Enums.Gen.Condition.Context then
                    value = context:get(rangeKeys[cond.type] or cond.key)
                    if not value or value < (cond.min or -math.huge) or value > (cond.max or math.huge) then
                        allConditionsMet = false
                        break
                    end
                elseif typeKeys[cond.type] then
                    value = context:get(typeKeys[cond.type])
                    if not value or not cond.types or not cond.types[value] then
                        allConditionsMet = false
                        break
                    end
                else
                    Log.Warn("Unsupported condition type in Combined: %s", tostring(cond.type))
                    allConditionsMet = false
                    break
                end
            end
            if allConditionsMet then
                -- A criterion's `min` and `max` are the range a Range or Count rule draws from.
                local result = fromEntry(rng, rule, {
                    weights = criterion.weights, value = criterion.value, chance = criterion.chance,
                    from = criterion.from or criterion.min, to = criterion.to or criterion.max,
                })
                if result ~= nil then return result end
            end
        end
        -- Common where a condition steers a rule only somewhere (a galaxy's rich systems, say).
        Log.Debug("No matching Combined condition found, falling back to default weights")
        if rule.type == Enums.Gen.Rule.Weighted then
            return RuleEvaluator.evaluateWeighted(rng, rule.values, nil)
        elseif rule.type == Enums.Gen.Rule.Fixed then
            return rule.default
        end
        return nil
    end
}
for condition, key in pairs(rangeKeys) do conditionHandlers[condition] = rangeHandler(key) end
conditionHandlers[Enums.Gen.Condition.Context] = rangeHandler(nil)
for condition, key in pairs(typeKeys) do conditionHandlers[condition] = typeHandler(key) end

---@param rng RNG
---@param rule Rule
---@param context GenerationContext
---@return any
function RuleEvaluator.evaluate(rng, rule, context, ruleLabel)
    if not rule or not rule.type then
        Log.Error("Invalid rule%s: %s, context: %s",
            ruleLabel and (" for '" .. ruleLabel .. "'") or "",
            table.tostring(rule), table.tostring(context))
        return nil
    end

    if rule.condition then
        local handler = conditionHandlers[rule.condition.type]
        if handler then
            local result = handler(rng, rule, context, ruleLabel)
            if result ~= nil then return result end
            Log.Debug("Condition %s not met for rule type: %s", tostring(rule.condition.type), tostring(rule.type))
            return rule.default or (rule.type == Enums.Gen.Rule.Weighted and rule.values[1].value) or rule.value or 0
        end
        Log.Error("Unknown condition type: %s", tostring(rule.condition.type))
        return rule.default or 0
    end

    if rule.type == Enums.Gen.Rule.Fixed then
        return rule.value
    elseif rule.type == Enums.Gen.Rule.Range then
        return rng:getUniformRange(rule.min or 0, rule.max or 1)
    elseif rule.type == Enums.Gen.Rule.Weighted then
        return RuleEvaluator.evaluateWeighted(rng, rule.values, nil)
    elseif rule.type == Enums.Gen.Rule.Chance then
        if rule.condition then
            return conditionHandlers[rule.condition.type](rng, rule, context)
        else
            return rng:getUniformRange(0, 1) < (rule.value or 0.5)
        end
    elseif rule.type == Enums.Gen.Rule.Count then
        local min = rule.min or 0
        local max = rule.max or 0
        if min > max then min, max = max, min end
        return rng:getInt(min, max)
    elseif rule.type == Enums.Gen.Rule.ByType then
        -- ByType should use the input value itself to determine which type to pick
        -- If 'value' exists in the rule, use it; otherwise look in context using the parent key
        local typeValue = rule.value or context:get(rule.parentKey)
        if not typeValue then
            Log.Warn("ByType rule: no type value found in context for parentKey '%s'", tostring(rule.parentKey))
            return {}
        end

        local values = rule.types[typeValue] or {}
        return values
    elseif rule.type == Enums.Gen.Rule.Custom then
        if rule.fn then
            local ok, result = pcall(rule.fn, rng, rule, context)
            if ok then return result end
            Log.Error("Custom rule failed: %s", result)
        end
        return rule.default or 0
    end

    Log.Error("Unknown rule type: %s", tostring(rule.type))
    return rule.default or 0
end

---A rule's value, or `default` when the rule is left out or gives nothing.
---@param rng RNG
---@param rule Rule|nil
---@param context GenerationContext
---@param ruleLabel string|nil
---@param default any
---@return any
function RuleEvaluator.evaluateOr(rng, rule, context, ruleLabel, default)
    if rule == nil then return default end
    local v = RuleEvaluator.evaluate(rng, rule, context, ruleLabel)
    if v == nil then return default end
    return v
end

---@param rng RNG
---@param values { value: any, weight: number }[]
---@param overrideWeights table<integer, number>|nil
---@return any
function RuleEvaluator.evaluateWeighted(rng, values, overrideWeights)
    -- A negative weight counts as none.
    local function weightOf(v, key)
        return math.max(0, overrideWeights and overrideWeights[key] or v.weight)
    end
    if not values or #values == 0 then
        Log.Error("Weighted rule has no values")
        return nil
    end

    local totalWeight = 0
    for _, v in ipairs(values) do
        local key = type(v.value) == "table" and v.value.type or v.value
        totalWeight = totalWeight + weightOf(v, key)
    end
    if totalWeight == 0 then
        Log.Error("Weighted rule has zero total weight")
        return values[1].value
    end
    local r = rng:getUniformRange(0, totalWeight)
    local current = 0
    for _, v in ipairs(values) do
        local key = type(v.value) == "table" and v.value.type or v.value
        current = current + weightOf(v, key)
        if r <= current then
            return v.value
        end
    end
    Log.Error("Weighted rule fallback to first value")
    return values[1].value
end

return RuleEvaluator

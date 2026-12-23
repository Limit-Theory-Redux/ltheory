---@class (exact) CombinedSubCondition
---@field type integer
---@field min number
---@field max number
---@field types? table<string|integer, boolean>

---@class (exact) CombinedCriterion
---@field conditions CombinedSubCondition[]
---@field weights? table<RuleKey, number>
---@field value? RuleValue

---@class (exact) RuleEvaluator
---@field evaluate fun(rng: RNG, rule: Rule, context: GenerationContext, ruleLabel?: string|nil): RuleValue|nil
---@field evaluateNumber fun(rng: RNG, rule: Rule, context: GenerationContext, ruleLabel?: string|nil): number|nil
---@field evaluateInteger fun(rng: RNG, rule: Rule, context: GenerationContext, ruleLabel?: string|nil): integer|nil
---@field evaluateString fun(rng: RNG, rule: Rule, context: GenerationContext, ruleLabel?: string|nil): string|nil
---@field evaluateComposition fun(rng: RNG, rule: Rule, context: GenerationContext, ruleLabel?: string|nil): RuleCompositionEntry[]|nil
---@field evaluateWeighted fun(rng: RNG, values: { value: RuleValue, weight: number }[], overrideWeights?: table<RuleKey, number>|nil): RuleValue|nil
local RuleEvaluator = {}

---@param val RuleValue
---@return RuleKey|nil
local function weightedKey(val)
    if type(val) == "table" then
        ---@type RuleKey|nil
        local t = rawget(val, "type")
        return t
    end
    if type(val) == "string" then
        return val
    end
    if type(val) == "number" then
        return math.floor(val)
    end
    return nil
end

---@type table<integer, fun(rng: RNG, rule: Rule, context: GenerationContext): RuleValue|nil>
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
                return rng:getUniformRange(range.minGravity or range.minDistance or 0, range.maxGravity or range.maxDistance or 1)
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
    [Enums.Gen.Condition.StarCount] = function(_rng, rule, context)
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
        if typeRules and typeRules.min and typeRules.max then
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
    [Enums.Gen.Condition.StarIndex] = function(_rng, rule, context)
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
                ---@type { value: RuleValue, weight: number }[]
                local weights = {}
                for _, v in ipairs(rule.values) do
                    local key = weightedKey(v.value)
                    local adjustedWeight = v.weight * (key ~= nil and range.weights[key] or 1.0)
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
                return rng:getInt(math.floor(range.min), math.floor(range.max))
            end
        end
        return nil
    end,
    [Enums.Gen.Condition.Combined] = function(rng, rule, context)
        ---@type CombinedCriterion[]|nil
        local criteria = rule.condition.criteria
        if not criteria then return nil end
        for _, criterion in ipairs(criteria) do
            local allConditionsMet = true
            for _, cond in ipairs(criterion.conditions) do
                ---@type number|string|integer|nil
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
                else
                    Log.Warn("Unsupported condition type in Combined: %s", tostring(cond.type))
                    allConditionsMet = false
                    break
                end
            end
            if allConditionsMet then
                if rule.type == Enums.Gen.Rule.Weighted then
                    return RuleEvaluator.evaluateWeighted(rng, rule.values, criterion.weights)
                elseif rule.type == Enums.Gen.Rule.Fixed then
                    return criterion.value
                end
            end
        end
        Log.Warn("No matching Combined condition found, falling back to default weights")
        if rule.type == Enums.Gen.Rule.Weighted then
            return RuleEvaluator.evaluateWeighted(rng, rule.values, nil)
        elseif rule.type == Enums.Gen.Rule.Fixed then
            return rule.default
        end
        return nil
    end
}

---@param rng RNG
---@param rule Rule
---@param context GenerationContext
---@return RuleValue|nil
---@param ruleLabel string|nil the rule's name, for the error message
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
            local result = handler(rng, rule, context)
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
        local min = math.floor(rule.min or 0)
        local max = math.floor(rule.max or 0)
        if min > max then
            return rng:getInt(max, min)
        end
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

---@param rng RNG
---@param rule Rule
---@param context GenerationContext
---@param ruleLabel? string|nil
---@return number|nil
function RuleEvaluator.evaluateNumber(rng, rule, context, ruleLabel)
    local val = RuleEvaluator.evaluate(rng, rule, context, ruleLabel)
    if type(val) == "number" then return val end
    return nil
end

---@param rng RNG
---@param rule Rule
---@param context GenerationContext
---@param ruleLabel? string|nil
---@return integer|nil
function RuleEvaluator.evaluateInteger(rng, rule, context, ruleLabel)
    local val = RuleEvaluator.evaluate(rng, rule, context, ruleLabel)
    if type(val) == "number" then return math.floor(val) end
    return nil
end

---@param rng RNG
---@param rule Rule
---@param context GenerationContext
---@param ruleLabel? string|nil
---@return string|nil
function RuleEvaluator.evaluateString(rng, rule, context, ruleLabel)
    local val = RuleEvaluator.evaluate(rng, rule, context, ruleLabel)
    if type(val) == "string" then return val end
    return nil
end

---@param rng RNG
---@param rule Rule
---@param context GenerationContext
---@param ruleLabel? string|nil
---@return RuleCompositionEntry[]|nil
function RuleEvaluator.evaluateComposition(rng, rule, context, ruleLabel)
    local val = RuleEvaluator.evaluate(rng, rule, context, ruleLabel)
    if type(val) ~= "table" then return nil end
    ---@type RuleCompositionEntry[]
    local out = {}
    for i = 1, #val do
        local entry = val[i]
        if type(entry) == "table" then
            out[#out + 1] = entry
        end
    end
    return out
end

---@generic T: RuleValue
---@param rng RNG
---@param values { value: T, weight: number }[]
---@param overrideWeights table<RuleKey, number>|nil
---@return T|nil
function RuleEvaluator.evaluateWeighted(rng, values, overrideWeights)
    if not values or #values == 0 then
        Log.Error("Weighted rule has no values")
        return nil
    end

    local totalWeight = 0
    for _, v in ipairs(values) do
        local key = weightedKey(v.value)
        totalWeight = totalWeight + (overrideWeights and key ~= nil and overrideWeights[key] or v.weight)
    end
    if totalWeight == 0 then
        Log.Error("Weighted rule has zero total weight")
        return values[1].value
    end
    local r = rng:getUniformRange(0, totalWeight)
    local current = 0
    for _, v in ipairs(values) do
        local key = weightedKey(v.value)
        current = current + (overrideWeights and key ~= nil and overrideWeights[key] or v.weight)
        if r <= current then
            return v.value
        end
    end
    Log.Error("Weighted rule fallback to first value")
    return values[1].value
end

return RuleEvaluator

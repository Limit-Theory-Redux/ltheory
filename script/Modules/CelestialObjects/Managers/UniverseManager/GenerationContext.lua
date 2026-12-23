---@class (exact) GenerationContext
---@field data table<string, RuleValue>
---@overload fun(): GenerationContext
local GenerationContext = Class("GenerationContext", function(self)
    self.data = {}
end)

---@param key string
---@param value RuleValue|nil
function GenerationContext:set(key, value)
    self.data[key] = value
end

---@overload fun(self: GenerationContext, key: "systemAge"): integer|nil
---@overload fun(self: GenerationContext, key: "orbitRadius"|"planetSize"|"starCount"|"starMass"|"starIndex"|"systemMetallicity"|"planetCount"|"luminosity"|"starLuminosity"|"temperature"|"planetTemperature"|"gravity"|"planetGravity"|"inclination"|"planetInclination"|"rotationPeriod"|"planetRotationPeriod"|"eccentricity"|"planetEccentricity"|"planetMagneticField"|"longitudeOfAscendingNode"|"argumentOfPeriapsis"|"meanAnomaly"|"planetScale"|"beltGapOrbit"|"beltGapWidth"): number|nil
---@overload fun(self: GenerationContext, key: "stability"): GenStarSystemStability|nil
---@overload fun(self: GenerationContext, key: "atmosphere"): boolean|nil
---@overload fun(self: GenerationContext, key: "systemType"|"starType"|"ringType"|"planetType"|"beltType"|"moonType"): string|nil
---@overload fun(self: GenerationContext, key: "parentPosition"|"position"): Position|nil
---@param key string
---@return RuleValue|nil
function GenerationContext:get(key)
    return self.data[key]
end

---@return table<string, RuleValue> data
function GenerationContext:getAll()
    return self.data
end

return GenerationContext

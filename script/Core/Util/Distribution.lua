--[[----------------------------------------------------------------------------
  Convenience class for building and sampling values from a discrete
  probability distribution.

  NOTE : The distribution will be normalized automatically -- no need to ensure
         that all weights sum to 1.

  TODO : Implement Alias Method for O(1) sampling. Sampling is currently O(n).
----------------------------------------------------------------------------]]

---@class (exact) Distribution
---@field values TableVal[]
---@field weights number[]
---@field cdf number[]|nil
---@field totalWeight number|nil
---@overload fun(): Distribution
local Distribution = Class("Distribution", function(self)
    self.values = {}
    self.weights = {}
end)

-- Add a single value, weight pair to the distribution
---@param value TableVal
---@param weight number
---@return Distribution
function Distribution:add(value, weight)
    insert(self.values, value)
    insert(self.weights, weight)
    self.cdf = nil
    self.totalWeight = nil
    return self
end

-- Add an entire table of value, weight pairs to the distribution
-- The table must be in the form { value1 = weight1, value2 = weight2, ... }
---@param weightTable table<TableVal, number>
---@return Distribution
function Distribution:addTable(weightTable)
    for value, weight in pairs(weightTable) do
        self:add(value, weight)
    end
    return self
end

---@param self Distribution
function Distribution:refresh()
    ---@type number[]
    local weights = self.weights
    ---@type number
    local totalWeight = 0
    for i = 1, #weights do
        totalWeight = totalWeight + weights[i]
    end
    assert(totalWeight > 0, "Distribution has 0 total weight")

    self.cdf = {}
    ---@type number
    local cumulative = 0
    for i = 1, #weights do
        ---@type number
        local weightNorm = (weights[i] --[[@as number]]) / (totalWeight --[[@as number]])
        cumulative = cumulative + weightNorm
        self.cdf[i] = cumulative
    end
    self.totalWeight = totalWeight
end

---@param rng RNG
---@return TableVal
function Distribution:sample(rng)
    if not self.cdf then self:refresh() end
    local y = rng:getUniform()
    for i = 1, #self.cdf do
        if y <= self.cdf[i] then return self.values[i] end
    end
    return self.values[#self.values]
end

function Distribution:__tostring()
    self:refresh()
    local lines = { 'Distribution {' }
    for i = 1, #self.values do
        lines[#lines + 1] = format('  %s : %.2f  (%.2f%% chance)',
            tostring(self.values[i]),
            self.weights[i],
            100.0 * (self.weights[i] / self.totalWeight))
    end
    lines[#lines + 1] = '}'
    return table.concat(lines, '\n')
end

return Distribution

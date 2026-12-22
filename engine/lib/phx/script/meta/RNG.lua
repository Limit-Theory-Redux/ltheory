-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) RNG
---@field Create fun(seed: integer|uint64): RNG
---@field FromStr fun(s: string): RNG
---@field FromTime fun(): RNG
RNG = {}

---@param seed integer|uint64
---@return RNG
function RNG.Create(seed) end

---@param s string
---@return RNG
function RNG.FromStr(s) end

---@return RNG
function RNG.FromTime() end

function RNG:rewind() end

-- Starts the generator over from `seed`: the sequence `Create(seed)` gives, without making
-- one.
---@param seed integer|uint64
function RNG:reseed(seed) end

---@param probability number
---@return boolean
function RNG:chance(probability) end

---@return integer
function RNG:get31() end

---@return integer
function RNG:get32() end

---@return uint64
function RNG:get64() end

---@return number
function RNG:getAngle() end

---@param lower integer
---@param upper integer
---@return integer
function RNG:getInt(lower, upper) end

---@return RNG
function RNG:getRNG() end

---@return number
function RNG:getUniform() end

---@param lower number
---@param upper number
---@return number
function RNG:getUniformRange(lower, upper) end

---@param k integer
---@return number
function RNG:getErlang(k) end

---@return number
function RNG:getExp() end

---@return number
function RNG:getGaussian() end

---@return number
function RNG:getSign() end

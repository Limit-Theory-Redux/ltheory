-- Lehmer's generator, exact in doubles (`CivModel`'s streams use the same).
local M, A = 2147483647, 48271

---The random numbers of one name: a small generator in plain Lua, made from a single draw of the caller's. However
---many numbers a name takes, the caller's generator moves on by one, so naming rules can change without changing
---anything drawn after a name.
---@class NameRandom
local NameRandom = {}
NameRandom.__index = NameRandom

---@param seed integer
---@return NameRandom
function NameRandom.new(seed)
    local x = math.floor(seed) % M
    if x <= 0 then x = 1 end
    local self = setmetatable({ x = x }, NameRandom)
    for _ = 1, 3 do self:getUniform() end
    return self
end

---@param rng RNG Or anything with its `getInt`
---@return NameRandom
function NameRandom.from(rng) return NameRandom.new(rng:getInt(1, M - 1)) end

---@param text string
---@return NameRandom
function NameRandom.of(text)
    local h = 7
    for i = 1, #text do h = (h * 257 + text:byte(i)) % M end
    return NameRandom.new(h)
end

---@return number In (0, 1)
function NameRandom:getUniform()
    self.x = (self.x * A) % M
    return self.x / M
end

function NameRandom:getUniformRange(lo, hi) return lo + self:getUniform() * (hi - lo) end

function NameRandom:getInt(lo, hi) return lo + math.floor(self:getUniform() * (hi - lo + 1)) end

---@generic T
---@param list T[]
---@return T
function NameRandom:pick(list) return list[self:getInt(1, #list)] end

---An entry of a list in order of how common its entries are: the first ones more often.
---@generic T
---@param list T[]
---@return T
function NameRandom:common(list) return list[math.floor(self:getUniform() ^ 1.4 * #list) + 1] end

return NameRandom

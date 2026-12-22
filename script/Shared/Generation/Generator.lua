---@type table<string, Distribution>
local generators = {}

---@param type string
---@param weight number
---@param fn fun(...: unknown): unknown
local function Add(type, weight, fn)
    if not generators[type] then generators[type] = Distribution() end
    generators[type]:add(fn, weight)
end

---@param type string
---@param rng RNG
---@return fun(...: unknown): unknown
local function Get(type, rng)
    if not generators[type] then
        Log.Error("No generators for asset type '%s' are loaded", type)
    end
    return generators[type]:sample(rng) --[[@as fun(...: unknown): unknown]]
end

return {
    Add = Add,
    Get = Get,
}

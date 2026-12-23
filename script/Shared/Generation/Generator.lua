---@alias GeneratorFn fun(rng: RNG, res: integer, starDir: Vec3f|Vec3d): TexCube

---@type table<string, Distribution<GeneratorFn>>
local generators = {}

---@param type string
---@param weight number
---@param fn GeneratorFn
local function Add(type, weight, fn)
    if not generators[type] then generators[type] = Distribution() end
    generators[type]:add(fn, weight)
end

---@param type string
---@param rng RNG
---@return GeneratorFn
local function Get(type, rng)
    if not generators[type] then
        Log.Error("No generators for asset type '%s' are loaded", type)
    end
    return generators[type]:sample(rng)
end

return {
    Add = Add,
    Get = Get,
}

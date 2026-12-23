--- Canonical hull class to `Enums.Target.SizeClass` resolver.
--- Maps single-letter hull class codes ("S", "M", "L", "C") and full names
--- ("small", "medium", "large", "capital"), case-insensitively, to
--- `Enums.Target.SizeClass` values.
---@class (exact) HullSizeClass
---@field resolve fun(value: string|nil, fallback?: string): string
---@field forHull fun(hull: HullDefinition|nil, fallback?: string): string
local HullSizeClass = {}

---@type table<string, string>
local MAP = {
    s       = Enums.Target.SizeClass.Small,
    small   = Enums.Target.SizeClass.Small,
    m       = Enums.Target.SizeClass.Medium,
    medium  = Enums.Target.SizeClass.Medium,
    l       = Enums.Target.SizeClass.Large,
    large   = Enums.Target.SizeClass.Large,
    c       = Enums.Target.SizeClass.Capital,
    capital = Enums.Target.SizeClass.Capital,
}

--- Resolve a hull class code or size-class name to an `Enums.Target.SizeClass` value.
--- Defaults to `fallback` (or `Enums.Target.SizeClass.Medium`) when `value` is nil or unknown.
---@param value string|nil
---@param fallback? string
---@return string
function HullSizeClass.resolve(value, fallback)
    local default = fallback or Enums.Target.SizeClass.Medium
    if type(value) ~= "string" then
        return default
    end
    return MAP[string.lower(value)] or default
end

--- Resolve a `HullDefinition` (or nil) to its `Enums.Target.SizeClass` value.
---@param hull HullDefinition|nil
---@param fallback? string
---@return string
function HullSizeClass.forHull(hull, fallback)
    return HullSizeClass.resolve(hull and hull.class or nil, fallback)
end

return HullSizeClass

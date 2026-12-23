---Registry of laser profile definitions (id -> definition).
---Filled by Shared/Definitions/LaserProfileDefs.lua; read by BeamDefs,
---WeaponDefs and WeaponGenerator for color, strength and DPS.
---@class (exact) LaserProfileRegistry
---@field _definitions table<integer, LaserProfileDefinition>
---@field _order integer[]
local LaserProfileRegistry = {
    _definitions = {},
    _order = {},
}

---@param id integer
---@param definition LaserProfileDefinition
---@return LaserProfileDefinition
function LaserProfileRegistry:new(id, definition)
    assert(type(id) == "number" and id > 0, "laser profile ID must be a positive number")
    assert(rawtype(definition) == "table", "laser profile definition must be a table")

    local existing = self._definitions[id]
    if existing then
        Log.Warn("Laser profile already registered: %s", tostring(id))
        return existing
    end

    definition.id = id
    self._definitions[id] = definition
    table.insert(self._order, id)
    return definition
end

---@param id integer
---@return LaserProfileDefinition|nil
function LaserProfileRegistry:get(id)
    return self._definitions[id]
end

---@param id integer
---@return boolean
function LaserProfileRegistry:has(id)
    return self._definitions[id] ~= nil
end

---@return integer[]
function LaserProfileRegistry:getIds()
    return self._order
end

setmetatable(LaserProfileRegistry, {
    ---@param self LaserProfileRegistry
    ---@param id integer|string
    ---@return LaserProfileDefinition|nil
    __index = function(self, id)
        ---@type table<integer, LaserProfileDefinition>|nil
        local defs = rawget(self, "_definitions")
        if defs and type(id) == "number" then
            local definition = defs[id]
            if definition then
                return definition
            end
        end
        return rawget(LaserProfileRegistry, id)
    end,
})

return LaserProfileRegistry

local Component = require("Core.ECS.Component")

---An entity's name as players read it ("Bropo II", "Ciash Compact"), and the kind it was made as
---("PlanetEntity") for one nothing has named yet. `getName` gives the name, else the kind (for logs);
---`getOwnName` only the name, nil while it has none: the UI names such a thing by its kind instead.
---@class NameComponent: Component
---@field name string|nil its own name
---@field kind string|nil what it was made as
---@overload fun(self: NameComponent, name: string|nil, kind: string|nil): NameComponent subclass internal
---@overload fun(name: string|nil, kind: string|nil): NameComponent subclass external
local NameComponent = Subclass("NameComponent", Component, function(self, name, kind)
    self:setComponentName("NameComponent")

    self:setName(name)
    self.kind = kind
end)

---Names it.
---@param name string|nil
function NameComponent:setName(name)
    if name == "" then name = nil end
    self.name = name
end

---Its own name, else the kind it was made as (for logs and debugging).
---@return string
function NameComponent:getName()
    return self.name or self.kind or "Entity"
end

---Its own name, or nil while nothing has named it.
---@return string|nil
function NameComponent:getOwnName()
    return self.name
end

---The kind it was made as ("PlanetEntity"), or nil.
---@return string|nil
function NameComponent:getKind()
    return self.kind
end

return NameComponent

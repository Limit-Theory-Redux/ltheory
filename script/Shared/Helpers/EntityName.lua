local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")

---What an entity is called: its `NameComponent`'s name.
---@class EntityName
local EntityName = {}

---The name of an entity (a handle or its id), or `fallback` when it is gone or has no name.
---@param entityOrId Entity|EntityId|nil
---@param fallback string
---@return string
function EntityName.of(entityOrId, fallback)
    local entity = Registry:alive(entityOrId)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or fallback
end

return EntityName

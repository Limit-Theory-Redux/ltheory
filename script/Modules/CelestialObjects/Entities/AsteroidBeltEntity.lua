local PhysicalEntity = require("Modules.PhysicalEntity")

---@param seed GameSeed
---@return Entity
return function(seed)
    return PhysicalEntity("AsteroidBeltEntity", seed)
end

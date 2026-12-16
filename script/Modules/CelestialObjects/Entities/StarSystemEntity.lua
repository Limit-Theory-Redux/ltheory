local PhysicalEntity = require("Modules.PhysicalEntity")

---@alias StarSystemEntity Entity
---@param seed GameSeed
---@return Entity
return function(seed)
    return PhysicalEntity("StarSystemEntity", seed)
end

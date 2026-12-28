local PhysicalEntity = require("Modules.PhysicalEntity")
local CelestialObjects = require("Modules.CelestialObjects.Components")

---A dense field (`DenseFieldComponent`); its Transform holds its middle.
---@param seed integer
---@param dense DenseFieldComponent
---@return Entity
return function(seed, dense)
    return PhysicalEntity("DenseFieldEntity", seed, dense)
end

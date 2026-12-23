local PhysicalEntity = require("Modules.PhysicalEntity")
local CelestialObjects = require("Modules.CelestialObjects.Components")

---A local dust cloud (NebulaCloudComponent); its Transform holds its middle.
---@param seed integer
---@param shape DustCloudShape
---@return Entity
return function(seed, shape)
    return PhysicalEntity("NebulaCloudEntity", seed,
        CelestialObjects.NebulaCloud(shape)
    )
end

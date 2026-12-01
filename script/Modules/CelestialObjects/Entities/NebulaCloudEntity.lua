local PhysicalEntity = require("Modules.PhysicalEntity")
local CelestialObjects = require("Modules.CelestialObjects.Components")

---A local nebula or dust cloud (NebulaCloudComponent); its Transform holds its centre.
---@param seed integer
---@param blobs NebulaBlob[]
---@param density number
---@return Entity
return function(seed, blobs, density)
    return PhysicalEntity("NebulaCloudEntity", seed,
        CelestialObjects.NebulaCloud(blobs, density)
    )
end

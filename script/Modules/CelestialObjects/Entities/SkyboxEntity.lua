local PhysicalEntity = require("Modules.PhysicalEntity")
local Rendering = require("Modules.Rendering.Components")

---@param seed GameSeed
---@param meshesOrRenderFn MeshWithMaterial[]|RenderComponentFn
---@return Entity
return function(seed, meshesOrRenderFn)
    return PhysicalEntity("SkyboxEntity", seed,
        Rendering.Render(meshesOrRenderFn))
end

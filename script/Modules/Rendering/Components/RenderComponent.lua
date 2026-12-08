local Component = require("Core.ECS.Component")

---@class MeshWithMaterial
---@field mesh Mesh
---@field material Material

---@class RenderComponent: Component
---@overload fun(self: RenderComponent, meshesOrRenderFn: MeshWithMaterial[]|function): RenderComponent subclass internal
---@overload fun(meshesOrRenderFn: MeshWithMaterial[]|function): RenderComponent subclass external
local RenderComponent = Subclass("RenderComponent", Component, function(self, meshesOrRenderFn)
    self:setComponentName("RenderComponent")

    if rawtype(meshesOrRenderFn) == 'function' then
        ---@cast meshesOrRenderFn function
        self:setRenderFn(meshesOrRenderFn)
    else
        ---@cast meshesOrRenderFn MeshWithMaterial[]
        self:setMeshes(meshesOrRenderFn)
    end
    self:setVisible(true)
end)

---@param meshes MeshWithMaterial[]
function RenderComponent:setMeshes(meshes)
    self.meshes = meshes
end

---@return MeshWithMaterial[]
function RenderComponent:getMeshes()
    return self.meshes
end

---@param renderFn function
function RenderComponent:setRenderFn(renderFn)
    self.renderFn = renderFn
end

---@return function|nil
function RenderComponent:getRenderFn()
    return self.renderFn
end

--- How a render-function entity casts the star's shadow (meshes cast by
--- themselves): `shadowFn(entity, pass, cascade)` draws into the open shadow
--- pass (RenderCoreSystem:starShadows).
---@param shadowFn function|nil
function RenderComponent:setShadowFn(shadowFn)
    self.shadowFn = shadowFn
end

---@return function|nil
function RenderComponent:getShadowFn()
    return self.shadowFn
end

---Meshes of the same body by level of detail (finest first), for the star's
---shadow map: a caster with them draws the coarsest that still holds its
---outline at the cascade's texel size (RenderCoreSystem:starShadows), and none
---in a cascade it covers too few texels of. Nil draws its meshes in every cascade.
---@param lods Mesh[]|nil
function RenderComponent:setShadowLods(lods)
    self.shadowLods = lods
end

---@return Mesh[]|nil
function RenderComponent:getShadowLods()
    return self.shadowLods
end

---Sets Visibility of Mesh
---@param isVisible boolean
function RenderComponent:setVisible(isVisible)
    self.visibleMesh = isVisible
end

---@return boolean # Returns if Mesh is Visible
function RenderComponent:isVisible()
    return self.visibleMesh
end

return RenderComponent

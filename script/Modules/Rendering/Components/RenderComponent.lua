local Component = require("Core.ECS.Component")

---@class (exact) MeshWithMaterial
---@field mesh Mesh
---@field material MaterialInstance
---@field lodMesh? LodMesh

---@alias RenderComponentFn fun(entity: Entity, blendMode: BlendMode)

---@param self RenderComponent
---@param meshesOrRenderFn? MeshWithMaterial[]|RenderComponentFn
local function initRenderComponent(self, meshesOrRenderFn)
    self:setComponentName("RenderComponent")

    if type(meshesOrRenderFn) == "function" then
        self:setRenderFn(meshesOrRenderFn)
    elseif meshesOrRenderFn then
        self:setMeshes(meshesOrRenderFn)
    end
    self:setVisible(true)
end

---@class (exact) RenderComponent: Component
---@field meshes MeshWithMaterial[]|nil
---@field renderFn RenderComponentFn|nil
---@field visibleMesh boolean
---@field last boolean|nil
---@field atOnce boolean|nil
---@overload fun(self: RenderComponent, meshesOrRenderFn?: MeshWithMaterial[]|RenderComponentFn): RenderComponent subclass internal
---@overload fun(meshesOrRenderFn?: MeshWithMaterial[]|RenderComponentFn): RenderComponent subclass external
local RenderComponent = Subclass("RenderComponent", Component, initRenderComponent)

---@param meshes MeshWithMaterial[]
function RenderComponent:setMeshes(meshes)
    self.meshes = meshes
end

---@return MeshWithMaterial[]
function RenderComponent:getMeshes()
    return self.meshes
end

---@param renderFn RenderComponentFn
function RenderComponent:setRenderFn(renderFn)
    self.renderFn = renderFn
end

---@return RenderComponentFn|nil
function RenderComponent:getRenderFn()
    return self.renderFn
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

---Draws the render fn after the pass's meshes rather than before them: for
---an additive glow (engine plumes) that must land on top of translucent meshes
---drawn without a depth test (planet rings, atmospheres), which would
---otherwise paint over it.
function RenderComponent:drawLast()
    self.last = true
end

---@return boolean # Whether the render fn draws after the pass's meshes (`drawLast`)
function RenderComponent:isDrawnLast()
    return self.last == true
end

---Shows the meshes at once when they are first drawn, without fading in (`Config.render.fade`):
---for an entity that takes the place of something already drawn (a field's rock, a ship's wreck).
function RenderComponent:appearAtOnce()
    self.atOnce = true
end

---Whether the meshes are to show at once (`appearAtOnce`); asking clears it.
---@return boolean
function RenderComponent:takeAppearAtOnce()
    local atOnce = self.atOnce == true
    self.atOnce = nil
    return atOnce
end

return RenderComponent

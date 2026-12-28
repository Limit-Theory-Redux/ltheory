local Component = require("Core.ECS.Component")

---@class MeshWithMaterial
---@field mesh Mesh
---@field material Material
---@field detail boolean|nil only detail: left out while the hull draws a coarser level (`setLods`)

---@class RenderComponent: Component
---@field materialState table|nil what its material's `perDraw` keeps for this entity between draws,
---made on its first draw (a hull's wear, `HullMaterials.wearOf`); goes with the entity
---@field emitterTint number[]|nil {r, g, b, brightness}: the colour its hull material's emitters (its
---inlays) glow in, in place of the accent (a laser turret's, `TurretLoadoutGenerator:emitterTintOf`)
---@field look RenderLook|nil what is drawn of it, as `RenderCoreSystem` keeps it from frame to frame; made anew
---after a setter changed it
---@field passes table<integer, true>|nil the blend modes of the scene passes its render function draws in; nil: all
---@overload fun(self: RenderComponent, meshesOrRenderFn: MeshWithMaterial[]|function, blendModes: BlendMode[]|nil): RenderComponent subclass internal
---@overload fun(meshesOrRenderFn: MeshWithMaterial[]|function, blendModes: BlendMode[]|nil): RenderComponent subclass external
local RenderComponent = Subclass("RenderComponent", Component, function(self, meshesOrRenderFn, blendModes)
    self:setComponentName("RenderComponent")

    if rawtype(meshesOrRenderFn) == 'function' then
        ---@cast meshesOrRenderFn function
        self:setRenderFn(meshesOrRenderFn, blendModes)
    else
        ---@cast meshesOrRenderFn MeshWithMaterial[]
        self:setMeshes(meshesOrRenderFn)
    end
    self:setVisible(true)
    self.atOnce = false
end)

---Has its look (`look`) made anew; the level of detail it draws stays.
---@param self RenderComponent
local function dropLook(self)
    self.lodAt, self.look = self:getLodAt(), nil
end

---@param meshes MeshWithMaterial[]
function RenderComponent:setMeshes(meshes)
    self.meshes = meshes
    dropLook(self)
end

---Draws another mesh in place of one of its list's.
---@param entry MeshWithMaterial Of its meshes
---@param mesh Mesh
function RenderComponent:swapMesh(entry, mesh)
    entry.mesh = mesh
    dropLook(self)
end

---The level of detail it was last drawn in: 0 its own mesh, else the place in `lods` from 1.
---@return integer
function RenderComponent:getLodAt()
    local scene = self.look and self.look.scene
    return scene and scene.lodAt or self.lodAt or 0
end

---@return MeshWithMaterial[]
function RenderComponent:getMeshes()
    return self.meshes
end

---@param renderFn function `renderFn(entity, blendMode)`, called in each scene pass it draws in
---@param blendModes BlendMode[]|nil The blend modes of the passes it draws in; every pass when nil
function RenderComponent:setRenderFn(renderFn, blendModes)
    self.renderFn = renderFn
    dropLook(self)
    self.passes = nil
    if not blendModes then return end
    self.passes = {}
    for _, blendMode in ipairs(blendModes) do self.passes[blendMode] = true end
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
    dropLook(self)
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
    dropLook(self)
end

---@return Mesh[]|nil
function RenderComponent:getShadowLods()
    return self.shadowLods
end

---Coarser meshes of its first mesh (the hull), finest first, finished as the hull was: it draws the one its
---size on screen asks for (`SceneList:addBodies`, `Config.render.lods`), and leaves out its meshes marked
---`detail` while it draws the coarsest. Nil draws the hull always.
---@param lods Mesh[]|nil
---@param px number[]|nil The radius on screen below which each is drawn, in pixels, in place of the config's
function RenderComponent:setLods(lods, px)
    self.lods, self.lodPx = lods, px
    self.lodAt, self.look = nil, nil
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

---Shows the meshes at once when they are first drawn, without fading in (`Config.render.fade`): for an
---entity that takes the place of something already drawn (a field's rock, a ship's wreck).
function RenderComponent:appearAtOnce()
    self.atOnce = true
end

---Whether the meshes are to show at once (`appearAtOnce`); asking clears it.
---@return boolean
function RenderComponent:takeAppearAtOnce()
    local atOnce = self.atOnce == true
    self.atOnce = false
    return atOnce
end

return RenderComponent

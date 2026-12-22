-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Material
Material = {}

-- Number of `MaterialParams` members the last refresh added (zeroed).
---@return integer
function Material:getRefreshAddedCount() end

-- Name of added member `index` (see `getRefreshAddedCount`); empty when
-- out of range.
---@param index integer
---@return string
function Material:getRefreshAdded(index) end

-- Size in bytes of the `MaterialParams` block (0 if the shader has none).
---@return integer
function Material:getParamsSize() end

-- Bind `view` to the group-1 sampler `name` the shader declares, sampled
-- with `sampler`. Takes effect at the next `commit` (the bind group is
-- recreated). The caller keeps the texture alive.
---@param name string
---@param view TexView
---@param sampler integer
function Material:setTexture(name, view, sampler) end

-- The scene bucket (blend mode) the material draws in.
---@return BlendMode
function Material:getBlend() end

-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) SceneList
---@field Create fun(): SceneList
SceneList = {}

---@return SceneList
function SceneList.Create() end

-- Forget last frame's transforms and items (capacity is kept).
function SceneList:reset() end

-- Add one mesh of the entity whose transform is `transform` (an index
-- from `addTransform`). Returns the item index. Commits the material if
-- it has changed since it was last committed, so this must not run
-- inside an open pass. The bucket is the material's blend mode.
---@param r Renderer
---@param transform integer
---@param mesh Mesh
---@param material Material
---@return integer
function SceneList:addItem(r, transform, mesh, material) end

-- Cull and sort the items of the bucket `blend`; returns how many
-- survive. Lua then fills the per-draw values of the survivors that
-- have a callback and calls `emit`.
---@param r Renderer
---@param blend BlendMode
---@param cull boolean
---@return integer
function SceneList:prepare(r, blend, cull) end

-- Emit the draws of the last `prepare` into the open pass.
---@param r Renderer
function SceneList:emit(r) end

---@return integer
function SceneList:getItemCount() end

---@return integer
function SceneList:getTransformCount() end

-- Items submitted since the last reset (all buckets).
---@return integer
function SceneList:getSubmitted() end

-- Items that survived culling since the last reset.
---@return integer
function SceneList:getVisible() end

-- Items culled since the last reset.
---@return integer
function SceneList:getCulled() end

-- Configure per-body fade-in and mesh-to-dot cross-fade timing.
-- Call before `reset()` each frame. `dt <= 0` or `seconds <= 0` disables
-- fading and clears tracked presence state.
---@param dt number
---@param seconds number
function SceneList:setFade(dt, seconds) end

-- Mark body `id` as immediately present so it appears without fading in.
---@param id integer|uint64
function SceneList:showNow(id) end

-- Configure screen-space far-body dot substitution.
-- `below_px <= 0` or `px_per_rad <= 0` disables dot substitution.
---@param belowPx number
---@param abovePx number
---@param cullPx number
---@param pxPerRad number
function SceneList:setDots(belowPx, abovePx, cullPx, pxPerRad) end

-- Bodies turned into far dots since the last reset (including tiny ones skipped by `cull_px`).
---@return integer
function SceneList:getDottedCount() end

-- Far dots queued to draw since the last reset.
---@return integer
function SceneList:getDotCount() end

-- Draw queued far dots into the open pass as camera-facing squares.
---@param r Renderer
---@param cr number
---@param cg number
---@param cb number
---@param minPx number
---@param footprint number
function SceneList:drawDots(r, cr, cg, cb, minPx, footprint) end

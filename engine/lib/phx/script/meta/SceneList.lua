-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class SceneList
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

-- Far bodies as dots from the next `addBody` on (see the module docs):
-- `px_per_unit` is the scene pass's pixels per world unit at distance 1
-- (0 turns dots off); a body whose bounding radius covers fewer than
-- `below_px` pixels becomes a dot and stays one until it covers
-- `above_px`; a dot under `cull_px` isn't drawn.
---@param pxPerUnit number
---@param belowPx number
---@param abovePx number
---@param cullPx number
function SceneList:setDots(pxPerUnit, belowPx, abovePx, cullPx) end

-- The body shows at once from the next frame on, without fading in: it
-- takes the place of something already drawn (a field's rock turned into
-- a body, a ship's wreck).
---@param body RigidBody
function SceneList:showNow(body) end

-- Bodies that are dots this frame (drawn or too small to draw).
---@return integer
function SceneList:getDottedCount() end

-- Bodies fade from the next `reset` on (see the module docs): a body
-- appearing, or switching between its mesh and its dot, takes `seconds`;
-- `dt` is this frame's time. `seconds` 0 makes every change at once.
---@param dt number
---@param seconds number
function SceneList:setFade(dt, seconds) end

-- Dots this frame big enough to draw.
---@return integer
function SceneList:getDotCount() end

-- The frame's dots into the open pass: camera-facing squares `scale`
-- times as wide as the body's bounding sphere (a hull covers less than its
-- sphere), at least `min_px`, in `r, g, b`; a dot narrower than `min_px`
-- is fainter by the share of the square it would cover, and a dot fading
-- (`setFade`) by its share. Depth tested, alpha blended.
---@param r Renderer
---@param red number
---@param green number
---@param blue number
---@param alpha number
---@param scale number
---@param minPx number
function SceneList:drawDots(r, red, green, blue, alpha, scale, minPx) end

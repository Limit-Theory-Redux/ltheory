-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class BoxTree
BoxTree = {}

---@return BoxTree
function BoxTree.Create() end

---@param mesh Mesh
---@return BoxTree
function BoxTree.FromMesh(mesh) end

---@param box3 Box3f
---@param data integer[]
---@param data_size integer|uint64
function BoxTree:add(box3, data, data_size) end

---@return uint64
function BoxTree:getMemory() end

---@param matrix Matrix
---@param ro Vec3f
---@param rd Vec3f
---@return boolean
function BoxTree:intersectRay(matrix, ro, rd) end

---@param r Renderer
---@param maxDepth integer
function BoxTree:draw(r, maxDepth) end

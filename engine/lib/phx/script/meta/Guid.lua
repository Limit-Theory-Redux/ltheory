-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Guid
---@field Create fun(): uint64
---@field Exists fun(id: integer|uint64): boolean
---@field Reset fun()
Guid = {}

---@return uint64
function Guid.Create() end

---@param id integer|uint64
---@return boolean
function Guid.Exists(id) end

function Guid.Reset() end

-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Hash
---@field FNV32 fun(buf: integer[], buf_size: integer|uint64): integer
---@field FNV64 fun(buf: integer[], buf_size: integer|uint64): uint64
---@field FNVStr32 fun(s: string): integer
---@field FNVStr64 fun(s: string): uint64
---@field FNV64_Init fun(): uint64
---@field FNV64_Incremental fun(this: integer|uint64, buf: integer[], buf_size: integer|uint64): uint64
Hash = {}

-- Fowler–Noll–Vo
---@param buf integer[]
---@param buf_size integer|uint64
---@return integer
function Hash.FNV32(buf, buf_size) end

---@param buf integer[]
---@param buf_size integer|uint64
---@return uint64
function Hash.FNV64(buf, buf_size) end

---@param s string
---@return integer
function Hash.FNVStr32(s) end

---@param s string
---@return uint64
function Hash.FNVStr64(s) end

---@return uint64
function Hash.FNV64_Init() end

---@param this integer|uint64
---@param buf integer[]
---@param buf_size integer|uint64
---@return uint64
function Hash.FNV64_Incremental(this, buf, buf_size) end

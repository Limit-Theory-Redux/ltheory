-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Bit
---@field And32 fun(x: integer, y: integer): integer
---@field Or32 fun(x: integer, y: integer): integer
---@field Xor32 fun(x: integer, y: integer): integer
---@field Not32 fun(x: integer): integer
---@field Has32 fun(x: integer, y: integer): boolean
---@field HasAny32 fun(x: integer, y: integer): boolean
---@field Lshift32 fun(x: integer, n: integer): integer
---@field Rshift32 fun(x: integer, n: integer): integer
---@field Bitmask32 fun(pos: integer): integer
---@field And64 fun(x: integer|uint64, y: integer|uint64): uint64
---@field Or64 fun(x: integer|uint64, y: integer|uint64): uint64
---@field Xor64 fun(x: integer|uint64, y: integer|uint64): uint64
---@field Not64 fun(x: integer|uint64): uint64
---@field Has64 fun(x: integer|uint64, y: integer|uint64): boolean
---@field HasAny64 fun(x: integer|uint64, y: integer|uint64): boolean
---@field Lshift64 fun(x: integer|uint64, n: integer): uint64
---@field Rshift64 fun(x: integer|uint64, n: integer): uint64
---@field Bitmask64 fun(pos: integer): uint64
Bit = {}

---@param x integer
---@param y integer
---@return integer
function Bit.And32(x, y) end

---@param x integer
---@param y integer
---@return integer
function Bit.Or32(x, y) end

---@param x integer
---@param y integer
---@return integer
function Bit.Xor32(x, y) end

---@param x integer
---@return integer
function Bit.Not32(x) end

---@param x integer
---@param y integer
---@return boolean
function Bit.Has32(x, y) end

---@param x integer
---@param y integer
---@return boolean
function Bit.HasAny32(x, y) end

---@param x integer
---@param n integer
---@return integer
function Bit.Lshift32(x, n) end

---@param x integer
---@param n integer
---@return integer
function Bit.Rshift32(x, n) end

---@param pos integer
---@return integer
function Bit.Bitmask32(pos) end

---@param x integer|uint64
---@param y integer|uint64
---@return uint64
function Bit.And64(x, y) end

---@param x integer|uint64
---@param y integer|uint64
---@return uint64
function Bit.Or64(x, y) end

---@param x integer|uint64
---@param y integer|uint64
---@return uint64
function Bit.Xor64(x, y) end

---@param x integer|uint64
---@return uint64
function Bit.Not64(x) end

---@param x integer|uint64
---@param y integer|uint64
---@return boolean
function Bit.Has64(x, y) end

---@param x integer|uint64
---@param y integer|uint64
---@return boolean
function Bit.HasAny64(x, y) end

---@param x integer|uint64
---@param n integer
---@return uint64
function Bit.Lshift64(x, n) end

---@param x integer|uint64
---@param n integer
---@return uint64
function Bit.Rshift64(x, n) end

---@param pos integer
---@return uint64
function Bit.Bitmask64(pos) end

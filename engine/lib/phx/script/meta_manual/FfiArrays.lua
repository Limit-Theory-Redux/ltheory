-- Manual LuaLS type definitions for LuaJIT ffi.new C-array allocations.
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

---@class FfiNumberArray: ffi.cdata*
---@field [integer] number

---@class FfiIntegerArray: ffi.cdata*
---@field [integer] integer

---@class FfiUint64Array: ffi.cdata*
---@field [integer] uint64

---@alias FfiInitValue number|integer|boolean|string|ffi.cdata*
---@alias FfiInitTable table<integer|string, FfiInitValue>

---@class (exact) ffilib
---@field new fun(ct: ffi.ct*, nelem?: integer|FfiInitValue|FfiInitTable, init?: FfiInitValue|FfiInitTable, ...: FfiInitValue|FfiInitTable): ffi.cdata*
local ffi = {}

---@overload fun(ct: "double[?]"|"float[?]", nelem: integer, init?: number, ...): FfiNumberArray
---@overload fun(ct: "uint8_t[?]"|"int32_t[?]"|"uint32_t[?]"|"int8_t[?]"|"int16_t[?]"|"uint16_t[?]", nelem: integer, init?: integer, ...): FfiIntegerArray
---@overload fun(ct: "uint8_t[32]", init?: integer, ...): FfiIntegerArray
---@overload fun(ct: "uint64_t[?]", nelem: integer, init?: integer|uint64, ...): FfiUint64Array
---@overload fun(ct: "uint64_t", init: integer|uint64): uint64
---@overload fun(ct: "uint64_t"): uint64
---@param ct ffi.ct*
---@param nelem? integer|FfiInitValue|FfiInitTable
---@param init? FfiInitValue|FfiInitTable
---@param ... FfiInitValue|FfiInitTable
---@return ffi.cdata*
function ffi.new(ct, nelem, init, ...) end

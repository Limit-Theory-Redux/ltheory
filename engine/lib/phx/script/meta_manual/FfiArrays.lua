-- Manual LuaLS type definitions for LuaJIT ffi.new C-array allocations.
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

---@class FfiNumberArray: ffi.cdata*
---@field [integer] number

---@class FfiIntegerArray: ffi.cdata*
---@field [integer] integer

---@class FfiUint64Array: ffi.cdata*
---@field [integer] uint64

---@alias FfiInitScalar integer|number|boolean|string|ffi.cdata*
---@alias FfiInitArg FfiInitScalar|table<string|integer, FfiInitScalar|table<string|integer, FfiInitScalar>>

---@alias FfiNumericConstPtr "uint8_t const*"|"int8_t const*"|"int16_t const*"|"uint16_t const*"|"int32_t const*"|"uint32_t const*"|"int64_t const*"|"uint64_t const*"|"float const*"|"double const*"

---@class (exact) ffilib
---@field new fun(ct: ffi.ct*, nelem?: FfiInitArg, init?: FfiInitArg, ...: FfiInitArg): ffi.cdata*
---@field cast fun(ct: "Payload*", init: number|ffi.cdata*): Payload
---@field cast fun(ct: FfiNumericConstPtr, init: number|uint64|int64|ffi.cdata*): FfiNumberArray
---@field cast fun(ct: ffi.ct*, init: FfiInitArg|uint64|int64|(fun(...): ...)|nil): ffi.cdata*
local ffi = {}

---@overload fun(ct: "double[?]"|"float[?]", nelem: integer, init?: number, ...): FfiNumberArray
---@overload fun(ct: "uint8_t[?]"|"int32_t[?]"|"uint32_t[?]"|"int8_t[?]"|"int16_t[?]"|"uint16_t[?]", nelem: integer, init?: integer, ...): FfiIntegerArray
---@overload fun(ct: "uint8_t[32]", init?: integer, ...): FfiIntegerArray
---@overload fun(ct: "uint64_t[?]", nelem: integer, init?: integer|uint64, ...): FfiUint64Array
---@overload fun(ct: "uint64_t", init: integer|uint64): uint64
---@overload fun(ct: "uint64_t"): uint64
---@param ct ffi.ct*
---@param nelem? FfiInitArg
---@param init? FfiInitArg
---@param ... FfiInitArg
---@return ffi.cdata*
function ffi.new(ct, nelem, init, ...) end

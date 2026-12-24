-- Manual LuaLS field declarations for the plain FFI structs declared in
-- engine/lib/phx/script/libphx.lua. They have no generated meta, so without
-- these LuaLS would let any field name through. tools/ci/test_lua_check.py
-- checks that every field here matches the cdef.

---@meta

---@class (exact) Vertex
---@field public px number
---@field public py number
---@field public pz number
---@field public nx number
---@field public ny number
---@field public nz number
---@field public uvx number
---@field public uvy number

---@class (exact) Collision
---@field public index integer
---@field public count integer
---@field public body0 RigidBody|nil
---@field public body1 RigidBody|nil

---@class (exact) ShapeCastResult
---@field public hits RigidBody[]
---@field public hits_len integer

---@class (exact) InstanceData
---@field public model_matrix number[]
---@field public color number[]
---@field public scale number

-- Plain C typedefs and hand-written enum tables from libphx.lua / ffi_common/.

---@alias GamepadId uint64
---@alias Error integer

---@class (exact) Bytes: ffi.cdata*
---@field Create fun(size: integer): Bytes
---@field CreateWithCapacity fun(capacity: integer|uint64): Bytes
---@field FromData fun(data: integer[], data_size: integer|uint64): Bytes
---@field Load fun(path: string): Bytes
---@class (exact) EventData: ffi.cdata*
---@class (exact) Payload: ffi.cdata*
---@class (exact) TaskResult: ffi.cdata*

-- Manual LuaLS field declarations for the plain FFI structs declared in
-- engine/lib/phx/script/libphx.lua. They have no generated meta, so without
-- these LuaLS would let any field name through. tools/ci/test_lua_check.py
-- checks that every field here matches the cdef.

---@meta

---@class Vertex
---@field public px number
---@field public py number
---@field public pz number
---@field public nx number
---@field public ny number
---@field public nz number
---@field public uvx number
---@field public uvy number

---@class Collision
---@field public index integer
---@field public count integer
---@field public body0 RigidBody|nil
---@field public body1 RigidBody|nil

---@class ShapeCastResult
---@field public hits RigidBody[]
---@field public hits_len integer

---@class TriangleTest
---@field public triangle Triangle
---@field public hit boolean

---@class InstanceData
---@field public model_matrix number[]
---@field public color number[]
---@field public scale number

---@class IntersectSphereProfiling
---@field public nodes integer
---@field public leaves integer
---@field public triangles integer
---@field public triangleTests_size integer
---@field public triangleTests_capacity integer
---@field public triangleTests_data TriangleTest[]

-- Plain C typedefs and hand-written enum tables from libphx.lua / ffi_common/.

---@alias GamepadId uint64
---@alias Error integer

---@enum PointClassification
PointClassification = {
    InFront = 1,
    Behind = 2,
    Coplanar = 3,
}

---@enum PolygonClassification
PolygonClassification = {
    InFront = 1,
    Behind = 2,
    Coplanar = 3,
    Straddling = 4,
}

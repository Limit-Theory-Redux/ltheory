-- Manual LuaLS type definitions for globals from engine/lib/phx/script/ffi_common/
-- that are not already declared as global values in meta/ or MathTypes.lua.
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

--------------------------------------------------------------------------------
-- Global constructors for FFI structs whose classes live in FfiStructs.lua / RenderExt.lua

---@class Collision
---@overload fun(...: unknown): Collision
Collision = {}

---@class IntersectSphereProfiling
---@overload fun(...: unknown): IntersectSphereProfiling
IntersectSphereProfiling = {}

---@class RayCastResult
---@overload fun(...: unknown): RayCastResult
RayCastResult = {}

---@class ShapeCastResult
---@overload fun(...: unknown): ShapeCastResult
ShapeCastResult = {}

---@class TriangleTest
---@overload fun(...: unknown): TriangleTest
TriangleTest = {}

---@class Vertex
---@overload fun(px?: number, py?: number, pz?: number, nx?: number, ny?: number, nz?: number, uvx?: number, uvy?: number): Vertex
Vertex = {}

--------------------------------------------------------------------------------
-- Enum / utility modules from engine/lib/phx/script/ffi_common/

---@class CollisionGroup
CollisionGroup = {}

---@class CollisionMask
CollisionMask = {}

---@class Error
---@field public None integer
---@field public Null integer
---@field public Invalid integer
---@field public Overflow integer
---@field public Underflow integer
---@field public Empty integer
---@field public NaN integer
---@field public Degenerate integer
---@field public BadCount integer
---@field public Input integer
---@field public Intermediate integer
---@field public Output integer
---@field public Stack integer
---@field public Heap integer
---@field public Buffer integer
---@field public Path integer
---@field public Index integer
---@field public Vertex integer
---@field public VertPos integer
---@field public VertNorm integer
---@field public VertUV integer
---@field public Print fun(err: integer)
Error = {}

---@class Memory
---@field public Alloc fun(size: integer): ffi.cdata*
---@field public Calloc fun(n: integer, size: integer): ffi.cdata*
---@field public Free fun(ptr: ffi.cdata*)
---@field public MemCopy fun(dst: ffi.cdata*, src: ffi.cdata*, size: integer)
---@field public MemMove fun(dst: ffi.cdata*, src: ffi.cdata*, size: integer)
---@field public Realloc fun(ptr: ffi.cdata*, newSize: integer): ffi.cdata*
Memory = {}

---@class MemPool
---@field public Create fun(cellSize: integer, blockSize: integer): MemPool
---@field public CreateAuto fun(elemSize: integer): MemPool
---@field public Free fun(pool: MemPool)
---@field public Alloc fun(pool: MemPool): ffi.cdata*
---@field public Clear fun(pool: MemPool)
---@field public Dealloc fun(pool: MemPool, ptr: ffi.cdata*)
---@field public GetCapacity fun(pool: MemPool): integer
---@field public GetSize fun(pool: MemPool): integer
---@field public managed fun(self: MemPool): MemPool
---@field public free fun(self: MemPool)
---@field public alloc fun(self: MemPool): ffi.cdata*
---@field public clear fun(self: MemPool)
---@field public dealloc fun(self: MemPool, ptr: ffi.cdata*)
---@field public getCapacity fun(self: MemPool): integer
---@field public getSize fun(self: MemPool): integer
MemPool = {}

---@class PointClassification
---@field public InFront integer
---@field public Behind integer
---@field public Coplanar integer
PointClassification = {}

---@class PolygonClassification
---@field public InFront integer
---@field public Behind integer
---@field public Coplanar integer
---@field public Straddling integer
PolygonClassification = {}

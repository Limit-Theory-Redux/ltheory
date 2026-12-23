-- Manual LuaLS type definitions for globals from engine/lib/phx/script/ffi_common/
-- that are not already declared as global values in meta/ or MathTypes.lua.
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

--------------------------------------------------------------------------------
-- Global constructors for FFI structs whose classes live in FfiStructs.lua / RenderExt.lua

---@class (exact) Collision
---@overload fun(index?: integer, count?: integer, body0?: RigidBody|nil, body1?: RigidBody|nil): Collision
Collision = {}

---@class (exact) RayCastResult
---@overload fun(body?: RigidBody|nil, normx?: number, normy?: number, normz?: number, posx?: number, posy?: number, posz?: number, t?: number): RayCastResult
RayCastResult = {}

---@class (exact) ShapeCastResult
---@overload fun(hits?: RigidBody[], hits_len?: integer): ShapeCastResult
ShapeCastResult = {}

---@class (exact) Vertex
---@overload fun(px?: number, py?: number, pz?: number, nx?: number, ny?: number, nz?: number, uvx?: number, uvy?: number): Vertex
Vertex = {}

--------------------------------------------------------------------------------
-- Enum / utility modules from engine/lib/phx/script/ffi_common/

---@class (exact) CollisionGroup
CollisionGroup = {}

---@class (exact) CollisionMask
CollisionMask = {}

---@class (exact) ErrorModule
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

---@class (exact) Memory
---@field public Alloc fun(size: integer): ffi.cdata*
---@field public Calloc fun(n: integer, size: integer): ffi.cdata*
---@field public Free fun(ptr: ffi.cdata*)
---@field public MemCopy fun(dst: ffi.cdata*, src: ffi.cdata*, size: integer)
---@field public MemMove fun(dst: ffi.cdata*, src: ffi.cdata*, size: integer)
---@field public Realloc fun(ptr: ffi.cdata*, newSize: integer): ffi.cdata*
Memory = {}

---@class (exact) MemPool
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

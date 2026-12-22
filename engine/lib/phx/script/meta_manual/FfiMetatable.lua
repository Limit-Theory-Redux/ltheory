-- Manual LuaLS type definitions for FFI extension hooks (`onDef_<Type>` and
-- `onDef_<Type>_t`) in `engine/lib/phx/script/ffi_ext/`.
-- Kept in meta_manual/ so luajit_ffi_gen never overwrites them.

---@meta

--- Shared metatable contract passed to `onDef_<Type>` and `onDef_<Type>_t` hooks
--- by `engine/lib/phx/script/ffi_common/` and `engine/lib/phx/script/ffi_gen/`.
---@class (exact) FfiMetatable<T>
---@field public __index T
---@field public __call fun(...): T
---@field public __add fun(a: T|number, b: T|number): T
---@field public __sub fun(a: T|number, b: T|number): T
---@field public __mul fun(a: T|number, b: T|number): T
---@field public __div fun(a: T|number, b: T|number): T
---@field public __pow fun(a: T, b: T): T
---@field public __unm fun(v: T): T
---@field public __tostring fun(self: T): string

--- Optional subscriber/sender context passed to `EventBus:subscribe` and
--- `EventBus:send` (commonly an entity or class instance with `:getGuid()`).
---@class EventBusContext
---@field public getGuid? fun(self: EventBusContext): integer|nil

--------------------------------------------------------------------------------
-- Additional ffi_ext declarations not present in auto-generated meta/

---@class Directory
---@field public Filter fun(path: string, filterFn: (fun(root: string, filename: string, fullpath: string): boolean), recurse?: boolean): List
---@field public ForEach fun(path: string, fn: fun(root: string, filename: string, fullpath: string), recurse?: boolean)
---@field public Foreach fun(path: string, fn: fun(root: string, filename: string, fullpath: string), recurse?: boolean)
---@field public List fun(path: string): List
---@field public close fun(self: Directory)

---@class File
---@field public Read fun(path: string): string|nil

---@class Input
---@field public GetMouseDelta fun(): Vec2i
---@field public GetMousePosition fun(): Vec2i
---@field public GetMouseScroll fun(): Vec2i
---@field public SetMousePosition fun(x: integer, y: integer): Vec2i
---@field public SetMouseScroll fun(): Vec2i

---@class Profiler
---@field public BeginMemoryProfile fun()
---@field public EndMemoryProfile fun(): number
---@field public TimeGPU fun(name: string, fn: fun())

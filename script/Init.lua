--[[
    If Flags not set in Main.cpp set them to false or 0
]]
if __debug__ == nil then __debug__ = false end
if __checklevel__ == nil then __checklevel__ = 0 end
if __embedded__ == nil then __embedded__ = false end

--[[
    Import both libphx ffi, jit and lfs into global library.
]]
ffi = require('ffi')
jit = require('jit')
lfs = require('lfs_ffi')

--[[
    The JIT is on everywhere, macOS ARM64 included.

    It used to be turned off there, over LuaJIT's arm64 trace allocation
    (issue #285). Interpreting the gameplay scripts costs far more: they are
    the main thread's largest cost (doc/engine/parallel-recording.md), so
    the JIT is the default again, on every platform.

    Set MERIDIAN_JIT=0 to turn it off (to compare, or to tell a JIT bug from
    a script bug). If Apple Silicon turns out to still stall with the JIT
    on, measure it with the profiler before turning it off here again.

    Relevant context:
    * https://github.com/LuaJIT/LuaJIT/issues/285
]]
if jit and os.getenv("MERIDIAN_JIT") == "0" then
    jit.off()
end

--[[
    Importing all math functions (presumably from ffi and jit? Need Confirmation)
    into Global Table.
]]
for k, v in pairs(math --[[@as table<string, number|fun(...: unknown): unknown>]]) do
    if type(v) == 'function' then
        rawset(_G, k, v)
    end
end

---- Global Variables
require('Globals')

---- Aliases Required for ToString. (Should I require them inside ToString?)
require('Config.Aliases')
require('Core.LuaExtensions.ToString')

---- LuaExtensions IOEx and StringEx required for "RequireAll"
require('Core.LuaExtensions.IOEx')
require('Core.LuaExtensions.StringEx')
require('Core.Util.RequireAll')

---- Finish Requiring all Lua Built-In Class Extensions
require('Core.LuaExtensions.TableEx')
require('Core.LuaExtensions.TypeEx')

---- Now handle loading Util and Structures into Core and Global Namespace
Core.Struct = requireAll('Core.Structures')
Core.Util = requireAll('Core.Util')
Core.Util.Namespace.Inline(Core.Util, 'Core.Util')
Namespace.Inline(Core.Struct, 'Core.Struct')

---@type Log
Log = require('Core.Util.Log')

---- Load in FFI
-- Please note. All of this will need double checking. This is near 1-1 to Josh's.
-- His Reasoning for using requireAll, Inline, Inject. Is unclear.
do -- Basic Typedefs
    ffi.cdef [[
        typedef unsigned long  ulong;
        typedef unsigned int   uint;
        typedef unsigned short ushort;
        typedef unsigned char  uchar;
        typedef char const*    cstr;
        typedef int8_t         int8;
        typedef int16_t        int16;
        typedef int32_t        int32;
        typedef int64_t        int64;
        typedef uint8_t        uint8;
        typedef uint16_t       uint16;
        typedef uint32_t       uint32;
        typedef uint64_t       uint64;
    ]]
end

---@param name string
local function registerOpaqueType(name)
    local wrapperName = format('Opaque_%s', name)
    ffi.cdef(format('typedef %s %s;', name, wrapperName));
    local type = Type.Create(wrapperName, true)
    local ptr  = CType.Pointer(type)
    Type.Alias(ptr.name, name)
    CType[name] = ptr
end

---@param name string
local function registerStructType(name)
    local type = Type.Create(name, true)
    CType[name] = type
end

---@class (exact) CoreFFINamespace
Core.FFI = {}
Core.FFI.Lib = require('libphx')
Core.FFI.CFFI = requireAll('Core.CFFI')
Namespace.Inline(Core.FFI.CFFI, 'Core.FFI.CFFI')

for i = 1, #Core.FFI.Lib.Opaques do
    registerOpaqueType(Core.FFI.Lib.Opaques[i])
end

for i = 1, #Core.FFI.Lib.Structs do
    registerStructType(Core.FFI.Lib.Structs[i])
end


---- Additional Lua Configurations (Not sure how any of it works will comment further later.)

-- Builtins registered with Type library
local builtins = {
    'int8_t',
    'int16_t',
    'int32_t',
    'int64_t',
    'uint8_t',
    'uint16_t',
    'uint32_t',
    'uint64_t',
    'float',
    'double',
    'cstr',
}

-- Typedefs registered with Type library
local lua_typedefs = {
    { 'int8_t',   'Int8' },
    { 'int16_t',  'Int16' },
    { 'int32_t',  'Int32' },
    { 'int64_t',  'Int64' },
    { 'uint8_t',  'Uint8' },
    { 'uint16_t', 'Uint16' },
    { 'uint32_t', 'Uint32' },
    { 'uint64_t', 'Uint64' },
    { 'float',    'Float32' },
    { 'double',   'Float64' },
    { 'cstr',     'String' },
}

for i = 1, #builtins do
    Type.Create(builtins[i], true)
end

---@type table<string, CFFIType>
local ctypeTable = CType --[[@as table<string, CFFIType>]]
for i = 1, #lua_typedefs do
    local src = lua_typedefs[i][1]
    local dst = lua_typedefs[i][2]
    Type.Alias(src, dst)
    ctypeTable[dst] = Type.Get(src)
end


local genObjects, genFiles, genOpaques, genStructs = requireAllGenerated('ffi_gen')

--- Extensions and common objects

Core.FFI.Ext = requireAll('ffi_ext')

Core.FFI.Base = requireAll('ffi_common')
Namespace.Inline(Core.FFI.Base, 'Core.FFI.Base')
Namespace.Inject(Core.FFI, 'Core.FFI', Core.FFI.Base, 'Core.FFI.Base')


--- Generated objects

-- Load type definitions. A function the engine binary lacks means it is
-- older than these scripts (pulled, not rebuilt): say so, not where.
for k, v in pairs(genFiles or {}) do
    local ok, obj = pcall(v.defineType)
    if not ok then
        local symbol = string.match(tostring(obj), "cannot resolve symbol '([%w_]+)'")
        if symbol then
            error(string.format("Stale build: the engine binary has no %s, so it is older than the scripts. "
                .. "Rebuild it (./build.sh) after pulling.", symbol), 0)
        end
        error(obj, 0)
    end
    if obj then
        genObjects[k] = obj
    end
end

Core.FFI.Gen = genObjects
Namespace.Inline(Core.FFI.Gen, 'Core.FFI.Gen')
Namespace.Inject(Core.FFI, 'Core.FFI', Core.FFI.Gen, 'Core.FFI.Gen')

for _, name in ipairs(genOpaques or {}) do
    table.insert(Core.FFI.Lib.Opaques, name)
    registerOpaqueType(name)
end

for _, name in ipairs(genStructs or {}) do
    table.insert(Core.FFI.Lib.Structs, name)
    registerStructType(name)
end

---- Load Renderer into Global Space
Render = requireAll('Render')
Namespace.Inline(Render, 'Render')

-- Call Function for Running main with errorHandler
---@param fn fun(...: unknown): unknown
function Core.Call(fn, ...)
    local status, ret = xpcall(fn, ErrorHandler, ...)
    if not status then
        printf('Error calling: %s(%s). Ret: %s', fn, ..., ret)
        os.exit(1) -- a failure exit code, so scripts and tests see the crash
    end
    return ret
end

--- Hand an engine object to the garbage collector, which calls `free_func`
--- on it once nothing refers to it. A nil (failed create) stays nil.
---@generic T
---@param instance T|nil
---@param free_func fun(instance: T)
---@return T|nil
function Core.ManagedObject(instance, free_func)
    if instance == nil then
        return nil
    end

    return ffi.gc(instance, free_func)
end

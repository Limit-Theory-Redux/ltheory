-- Manual LuaLS type definitions for runtime globals injected during startup:
--   - script/Globals.lua (top-level namespaces)
--   - script/Init.lua (startup flags, ffi/jit/lfs, globalized math.*, inlined modules)
--   - script/Config/Aliases.lua and Core/LuaExtensions/* (function aliases & helpers)
--   - script/Main.lua (Gui singleton, UI, UIRouter, lifecycle callbacks)
--
-- Kept in meta_manual/ so luajit-ffi-gen never overwrites them.

---@meta

--------------------------------------------------------------------------------
-- Top-level namespaces & application globals (script/Globals.lua, script/Main.lua)

---@type table<string, any>
Core = {}
---@type table<string, any>
Render = {}
---@type table<string, any>
Config = {}
---@type table<string, any>
Enums = {}
---@type table<string, any>
GameState = {}

---@type table<string, any>
UICore = {}
---@type table<string, any>
UILayout = {}
---@type table<string, any>
UIComponent = {}
---@type table<string, any>
UI = {}

UIRouter = require('UI.HmGui.UICore.UIRouter')

--- Application initialization hook populated by script/Main.lua.
function AppInit() end
--- Application main event loop hook populated by script/Main.lua.
function AppEventLoop() end
---@type table<string, any>
EventTunnels = {}
--- Application shutdown hook populated by script/Main.lua.
function AppClose() end
Meridian = require('States.App.Meridian')

Gui = Engine:hmGui()

--------------------------------------------------------------------------------
-- Startup flags injected by the host (script/Init.lua, script/Main.lua)

---@type boolean
__debug__ = false
---@type integer
__checklevel__ = 0
---@type boolean
__embedded__ = false
---@type string|nil
__app__ = nil

--------------------------------------------------------------------------------
-- Runtime libraries (script/Init.lua)

ffi = require('ffi')

---@class jitlib
---@field opt { start: fun(...: string) }
jit = jit

lfs = require('lfs_ffi')

--------------------------------------------------------------------------------
-- Globalized math symbols (script/Init.lua:L38-L42)

abs = math.abs
acos = math.acos
asin = math.asin
atan = math.atan
atan2 = math.atan2
ceil = math.ceil
cos = math.cos
cosh = math.cosh
deg = math.deg
exp = math.exp
floor = math.floor
fmod = math.fmod
frexp = math.frexp
huge = math.huge
ldexp = math.ldexp
log = math.log
log10 = math.log10
max = math.max
min = math.min
modf = math.modf
pi = math.pi
pow = math.pow
rad = math.rad
random = math.random
randomseed = math.randomseed
sin = math.sin
sinh = math.sinh
sqrt = math.sqrt
tan = math.tan
tanh = math.tanh

--------------------------------------------------------------------------------
-- Global aliases & helpers (Config/Aliases.lua, Core/LuaExtensions/*, Core/*)

Log = require('Core.Util.Log')

insert = table.insert
remove = table.remove
format = string.format
join = table.concat
_tostring = tostring
rawtype = type

---@param ... unknown
function printf(...) end

--- Print a debug stack trace.
function trace() end

--- Print the calling function's debug trace.
function traceFn() end

---@param path string
---@return table<string, any>
function requireAll(path) end

---@param path string
---@return table<string, any>, table<string, any>, string[], string[]
function requireAllGenerated(path) end

---@param path string
---@param processFile fun(fileName: string, filePath: string): unknown
---@param processResults fun(path: string, results: table<string, unknown>)
---@return table<string, unknown>
function collectAllLuaFiles(path, processFile, processResults) end

---@param v unknown
---@return string
function typeName(v) end

---@param v unknown
---@return table<unknown, unknown>|nil
function classOf(v) end

---@param v unknown
---@param cls unknown
---@return boolean
function isInstance(v, cls) end

---@param v unknown
---@return boolean
function isPlainTable(v) end

---@generic T
---@param obj T
---@return T
function ShallowClone(obj) end

---@generic T
---@param obj T
---@param seen? table<unknown, unknown>
---@return T
function DeepClone(obj, seen) end

---@param tbl table<unknown, unknown>
function SetLengthMetamethod(tbl) end

---@generic V
---@param t table<any, V>
---@return fun(): integer, V
function IteratorIndexed(t) end

---@param t unknown
---@return integer
function IncRef(t) end

---@param id integer
function DecRef(id) end

---@param id integer
---@return unknown
function Deref(id) end

---@param event string
---@param fn fun(data?: unknown)
function OnEvent(event, fn) end

---@param event string
---@param data? unknown
function SendEvent(event, data) end

---@param p unknown
---@return number|nil
function ptrToKey(p) end

---@param guid integer|uint64
---@return string
function guidToKey(guid) end

--------------------------------------------------------------------------------
-- Inlined Core.Util modules (script/Init.lua:L62-L63)

---@type boolean
Clone = true
Converter = require('Core.Util.Converter')
Distribution = require('Core.Util.Distribution')
ErrorHandler = require('Core.Util.ErrorHandler')
GC = require('Core.Util.GC')
GlobalRestrict = require('Core.Util.GlobalRestrict')
InitFiles = require('Core.Util.InitFiles')
Inspect = require('Core.Util.Inspect')

---@generic V
---@param t table<any, V>
---@return fun(): V
function Iterator(t) end

Jit = require('Core.Util.Jit')
Namespace = require('Core.Util.Namespace')
PayloadConverter = require('Core.Util.PayloadConverter')
---@type boolean
RequireAll = true
---@type boolean
TableLengthMetamethod = true
---@type boolean
ToKey = true
WorkerFunction = require('Core.Util.WorkerFunction')

--------------------------------------------------------------------------------
-- Inlined Core.Structures modules (script/Init.lua:L61, L64)

---@param name string
---@param ctor? fun(self: any, ...: any)
---@return table<string, any>
function Class(name, ctor) end

---@param name string
---@param base unknown
---@param ctor? fun(self: any, ...: any)
---@return table<string, any>
function Subclass(name, base, ctor) end

List = require('Core.Structures.List')
Map = require('Core.Structures.Map')
MapList = require('Core.Structures.MapList')
Settings = require('Core.Structures.Settings')

--------------------------------------------------------------------------------
-- Inlined Core.Events modules (script/Init.lua:L65-L66)

---@type boolean
EventListener = true
EventManager = require('Core.Events.EventManager')
OldEvent = require('Core.Events.OldEvent')

--------------------------------------------------------------------------------
-- Inlined Core.CFFI modules (script/Init.lua:L108-L109)

CArray = require('Core.CFFI.CArray')
CMultiArray = require('Core.CFFI.CMultiArray')
CMultiPointer = require('Core.CFFI.CMultiPointer')
CPointer = require('Core.CFFI.CPointer')
CReference = require('Core.CFFI.CReference')
CStruct = require('Core.CFFI.CStruct')
CType = require('Core.CFFI.CType')
---@type boolean
Ref = true
Type = require('Core.CFFI.Type')
Wrapper = require('Core.CFFI.Wrapper')

--------------------------------------------------------------------------------
-- Inlined Render modules (script/Init.lua:L200-L201)

Backdrop = require('Render.Backdrop')
Cache = require('Render.Cache')
Pipelines = require('Render.Pipelines')
PolyMesh = require('Render.PolyMesh')
Preload = require('Render.Preload')
ScreenCap = require('Render.ScreenCap')
ShaderHotReload = require('Render.ShaderHotReload')

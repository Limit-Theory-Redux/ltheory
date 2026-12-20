-- Manual LuaLS type definitions for script globals installed at runtime by
-- script/Init.lua (math aliases, table/string helpers, Cache, GC, Settings,
-- Distribution, PolyMesh). Kept in meta_manual/ so luajit_ffi_gen never
-- overwrites them.

---@meta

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

insert = table.insert
remove = table.remove
format = string.format

---@param fmt string
---@param ... any
function printf(fmt, ...) end

---@class Cache
---@field Clear fun()
---@field OnShaderReload fun(fn: fun(shader: Shader, changed: table<string, boolean>): table<string, boolean>|nil)
---@field ReloadShader fun(key: string): boolean
---@field ReloadShaders fun(): integer, integer
---@field File fun(path: string): string|nil
---@field Font fun(name: string, size: number): Font
---@field Shader fun(vs: string, fs: string): Shader
---@field GetShader fun(key: string): Shader|nil
---@field GetShaderKeys fun(): string[]
---@field GetShaderInfo fun(key: string): { vsPath: string, fsPath: string }|nil
---@field Texture fun(name: string, filtered?: boolean): Tex2D
Cache = {}

---@class GCDebugStats
---@field spreadFrames integer
---@field lastMem number
---@field emergencyTriggered boolean
---@field stepSize number

---@class GC
---@field debug GCDebugStats
---@field Collect fun()
---@field GetFrequency fun(): number
---@field GetMemory fun(): number
---@field GetPasses fun(): integer
---@field RegisterCallback fun(fn: fun())
---@field Start fun()
---@field Stop fun()
---@field Step fun(budget: number): boolean
---@field StepFor fun(budgetMs: number, chunkKB: integer): boolean
---@field UnregisterCallback fun(fn: fun())
GC = {}

---@class SettingsEntry
---@field key string
---@field name string
---@field value number|boolean|string
---@field default number|boolean|string
---@field type string
---@field elems? string[]
---@field min? number
---@field max? number
---@field getter fun(): number|boolean|string
---@field setter fun(v: number|boolean|string)

---@class Settings
---@field addBool fun(key: string, name: string, default: boolean)
---@field addEnum fun(key: string, name: string, default: integer, elems: string[])
---@field addFloat fun(key: string, name: string, default: number, min: number, max: number)
---@field exists fun(key: string): boolean
---@field get fun(key: string): any
---@field getter fun(key: string): fun(): any
---@field getEntry fun(key: string): SettingsEntry
---@field getEnumValName fun(key: string, val: integer): string
---@field getAll fun(): SettingsEntry[]
---@field set fun(key: string, value: number|boolean|string)
---@field [string] any
Settings = {}

---@class Distribution
---@field values any[]
---@field weights number[]
---@field cdf number[]|nil
---@field totalWeight number|nil
---@field add fun(self: Distribution, value: any, weight: number): Distribution
---@field addTable fun(self: Distribution, weightTable: table<any, number>): Distribution
---@field refresh fun(self: Distribution)
---@field sample fun(self: Distribution, rng: RNG): any
---@overload fun(): Distribution
Distribution = {}

---@class PolyMesh
---@overload fun(): PolyMesh
PolyMesh = {}

---@class List
---@overload fun(...: any): any
List = {}

---@class Map
---@overload fun(ctor: (fun(): any)|List): any
Map = {}

---@class DrawBlockData
---@field mWorld table<integer, number>
---@field mWorldIT table<integer, number>
---@field drawUser table<integer, number>

---@class Preload
---@field Add fun(fn: fun())
---@field Run fun()
Preload = {}

---@class CTypeStruct
---@field add fun(self: CTypeStruct, ctype: any, name: string)
---@field setInitializer fun(self: CTypeStruct, fn: fun(self: any))
---@field addOnDestruct fun(self: CTypeStruct, fn: fun(self: any))
---@field define fun(self: CTypeStruct)
---@field new fun(self: CTypeStruct): any
---@overload fun(): any

---@class CType
---@field Struct fun(name: string): CTypeStruct
---@field Subclass fun(name: string, parent: any): CTypeStruct
---@field Array fun(T: any): any
---@field Pointer fun(T: any): any
---@field Reference fun(T: any): any
---@field Int32 any
---@field Float32 any
---@field Position any
---@field Vec3f any
---@field Matrix any
---@field [string] any
CType = {}

---@class JitUtil
---@field StartProfile fun()
---@field StopProfile fun()
---@field StartDump fun()
---@field StopDump fun()
---@field StartVerbose fun()
---@field StopVerbose fun()
Jit = {}

function ScreenCap() end

---@class Collision
---@overload fun(): Collision
Collision = {}

---@class UIDrawEx
---@field TextAdditive fun(font: string, text: string, size: number, x: number, y: number, w: number, h: number, r: number, g: number, b: number, a: number, ax?: number, ay?: number)
---@field [string] any

---@class UIGlobal
---@field DrawEx UIDrawEx
---@field [string] any
UI = {}

---@type table<integer, fun(eventData: EventData, payload: any)>
EventTunnels = {}

---@class GenPrimitive
---@field Billboard fun(x0: number, y0: number, x1: number, y1: number): Mesh
---@field IcoSphere fun(subdivisions: integer, radius?: number): Mesh
---@field Box fun(sx?: number, sy?: number, sz?: number): Mesh

---@class GenGlobal
---@field Primitive GenPrimitive
---@field [string] any
Gen = {}


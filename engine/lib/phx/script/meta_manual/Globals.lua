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

---@class (exact) CoreStructNamespace
---@field Class fun<T>(name: string, ctor?: fun(...)): T
---@field List List
---@field Map Map
---@field Settings Settings

---@class (exact) CoreUtilNamespace
---@field Clone boolean
---@field Converter Converter
---@field Distribution Distribution
---@field ErrorHandler fun<E>(e: E)
---@field GC GC
---@field GlobalRestrict GlobalRestrict
---@field InitFiles InitFiles
---@field Inspect Inspect
---@field Iterator fun<K, V>(t: table<K, V>): fun(): V
---@field Jit Jit
---@field Log Log
---@field Namespace Namespace
---@field PayloadConverter PayloadConverter
---@field RequireAll boolean
---@field TableLengthMetamethod boolean
---@field WorkerFunction WorkerFunction

---@class CoreFFINamespace
---@field [string] ModuleValue
---@field Lib { Opaques: string[], Structs: string[], lib: LibPhx }
---@field CFFI ModuleTable
---@field Ext ModuleTable
---@field Base ModuleTable
---@field Gen ModuleTable
---@field Engine Engine

---@class (exact) CoreNamespace
---@field Struct CoreStructNamespace
---@field Util CoreUtilNamespace
---@field FFI CoreFFINamespace
---@field Call fun<T>(fn: fun(...): T?, ...): T?
---@field ManagedObject fun<T>(instance: T|nil, free_func: fun(instance: T)): T|nil
Core = {}

---@class (exact) RenderNamespace
---@field Backdrop Backdrop
---@field Cache Cache
---@field Hologram Hologram
---@field Pipelines Pipelines
---@field PolyMesh fun(): PolyMesh
---@field Preload Preload
---@field SceneDepth SceneDepth
---@field ScreenCap fun()
---@field ShaderHotReload ShaderHotReload
Render = {}

---@class (exact) ConfigOrgInfo
---@field repository string
---@field discord string
---@field wiki string
---@field blog string
---@field reddit string

---@class (exact) ConfigPaths
---@field files string|nil
---@field soundAmbiance string
---@field soundEffects string
---@field soundVoice string
---@field enums string
---@field types string

-- Concrete Config* section classes are declared in meta_manual/ConfigTypes.lua.

---@class (exact) ConfigNamespace
---@field app string
---@field audio ConfigAudio
---@field credits ConfigCredits
---@field debug ConfigDebug
---@field econ ConfigEcon
---@field game ConfigGame
---@field gameTitle string
---@field gameVersion string
---@field gen ConfigGen
---@field getCurrentTimestamp fun(): integer
---@field jit ConfigJit
---@field org string
---@field orgInfo ConfigOrgInfo
---@field paths ConfigPaths
---@field render ConfigRender
---@field timeToResetToSplashscreen number
---@field ui ConfigUI
---@field userInitFilename string
---@field userInitFiletype string
---@field weapons ConfigWeapons
Config = {}

-- Concrete Enums* classes are declared in meta_manual/EnumsTypes.lua.

---@class (exact) EnumsNamespace
---@field BufferName EnumsBufferName
---@field CameraMode EnumsCameraMode
---@field CameraModeNames EnumsCameraModeNames
---@field ColorGrades EnumsColorGrades
---@field ControlCategory EnumsControlCategory
---@field ControlModes EnumsControlModes
---@field ControlType EnumsControlType
---@field CursorStyleNames EnumsCursorStyleNames
---@field CursorStyles EnumsCursorStyles
---@field GameStates EnumsGameStates
---@field Gen EnumsGen
---@field HudStyleNames EnumsHudStyleNames
---@field HudTacMapRanges EnumsHudTacMapRanges
---@field Looks EnumsLooks
---@field Registry EnumsRegistry
---@field RenderingPasses EnumsRenderingPasses
---@field ShipGeneration EnumsShipGeneration
---@field ShipHulls EnumsShipHulls
---@field ShipType EnumsShipType
---@field SoundGroupLimits EnumsSoundGroupLimits
---@field SoundGroups EnumsSoundGroups
---@field SoundtrackNames string[]|nil
---@field Target EnumsTarget
---@field Tonemappers EnumsTonemappers
---@field UI EnumsUI
---@field Weapon EnumsWeapon
---@field ZoneShape EnumsZoneShape
Enums = {}

---@class (exact) GameStateInput
---@field invertPitch boolean
---@field mouseSensitivity number

---@class (exact) GameStatePrivacy
---@field sendCrashReports boolean

---@class (exact) GameStateDebugPhysics
---@field drawWireframes boolean
---@field drawBoundingBoxesLocal boolean
---@field drawBoundingBoxesworld boolean

---@class (exact) GameStateDebug
---@field metricsEnabled boolean
---@field instantJobs boolean
---@field jobSpeed number
---@field timeAccelFactor number
---@field printConfig boolean
---@field showMapActionLines boolean
---@field physics GameStateDebugPhysics

---@class (exact) GameStateRenderDistances
---@field Ship number
---@field Station number

---@class (exact) GameStateRender
---@field fullscreen boolean
---@field fullscreenExclusive boolean
---@field gameWindow Window|nil
---@field resX integer
---@field resY integer
---@field presentMode integer
---@field superSampleRate number
---@field vsync boolean
---@field bloom boolean
---@field smoothing boolean
---@field look string
---@field filmGrain boolean
---@field textureQuality integer
---@field fov number
---@field zNear number
---@field zFar number
---@field speedFov boolean
---@field speedShake boolean
---@field speedBlur boolean
---@field speedAberration boolean
---@field speedVignette boolean
---@field speedTravelDrive boolean
---@field speedDust boolean
---@field speedIntensity number
---@field shakeIntensity number
---@field renderDistances GameStateRenderDistances

---@class (exact) GameStateAudio
---@field manager Audio|nil
---@field soundEnabled boolean
---@field masterVolume number
---@field effectsVolume number
---@field voiceVolume number
---@field musicVolume number
---@field menuTheme string

---@class (exact) GameStateUITrackerDistances
---@field Planet number
---@field Asteroid number
---@field Jumpgate number
---@field Station number
---@field Ship number
---@field Colony number

---@class (exact) GameStateUI
---@field controlBarHeight number
---@field hudStyle integer
---@field cursorStyle integer
---@field cursorX number
---@field cursorY number
---@field sensorsDisplayed boolean
---@field hudScale number
---@field drawHud boolean
---@field overviewFilters string
---@field overviewSort string
---@field overviewSortDescending boolean
---@field overviewFilterOrder string
---@field showIndicatorNames boolean
---@field hudPopupTime number
---@field hudFade number
---@field showTrackers boolean
---@field maxTrackingRange number
---@field trackerBracketingRenderDistances GameStateUITrackerDistances
---@field trackerObjectOcclusion boolean
---@field tacMapRange integer
---@field mapSystemPanSpeed number
---@field mapSystemZoomSpeed number
---@field backgroundClockEnabled boolean

---@class (exact) GameStatePlayer
---@field humanPlayerName string
---@field humanPlayerShipName string
---@field playerFactionName string
---@field currentControl integer
---@field shipHull integer
---@field weaponGroup integer
---@field currentCamera integer
---@field lastCamera integer|nil
---@field startupCamera integer
---@field currentMapSystemPos Vec3f
---@field currentMapSystemZoom number
---@field currentMapSystemPan number
---@field autonavActive boolean

---@class (exact) GameStateWorld

---@class (exact) GameStateGen
---@field debug boolean
---@field nFields integer
---@field nFieldsMax integer
---@field nAsteroids integer
---@field nPlanets integer
---@field nPlanetsMax integer
---@field nStations integer
---@field nAIPlayers integer
---@field randomizeAIPlayers boolean
---@field nEconNPCs integer
---@field randomizeEconNPCs boolean
---@field nEscortNPCs integer
---@field randomizeEscortNPCs boolean
---@field nPirateNPCs integer
---@field randomizePirateNPCs boolean
---@field uniqueShips boolean

---@class (exact) GameStateNamespace
---@field state integer
---@field paused boolean
---@field panelActive boolean
---@field skipTitleScreen boolean
---@field input GameStateInput
---@field privacy GameStatePrivacy
---@field debug GameStateDebug
---@field render GameStateRender
---@field audio GameStateAudio
---@field ui GameStateUI
---@field player GameStatePlayer
---@field world GameStateWorld
---@field gen GameStateGen
---@field startGame (fun(seed: GameSeed|nil, scenario: Scenario|nil, name: string))|nil
---@field SetState fun(self: GameStateNamespace, state: integer)
---@field GetCurrentState fun(self: GameStateNamespace): integer
---@field Pause fun(self: GameStateNamespace)
---@field Unpause fun(self: GameStateNamespace)
GameState = {}

---@class (exact) UICoreNamespace
---@field ComponentFactory UIComponentFactoryModule
---@field ComponentState UIComponentStateFactory
---@field Look UICoreLook
---@field Page UIPageFactory
---@field View UIViewFactory
UICore = {}

---@class (exact) UIComponentNamespace
---@field Annulus fun(args: UIComponentBandConstructor): UIComponentShape|nil
---@field Arc fun(args: UIComponentArcConstructor): UIComponentShape|nil
---@field Button UIComponentButtonFactory
---@field Circle fun(args: UIComponentRoundShapeConstructor): UIComponentShape|nil
---@field Container UIComponentContainerFactory
---@field Line fun(args: UIComponentLineConstructor): UIComponentShape|nil
---@field MenuButton fun(args: MenuButtonArgs): MenuWidget
---@field MenuCheckbox fun(args: MenuCheckboxArgs): MenuWidget
---@field MenuClose fun(args: MenuCloseArgs): MenuWidget
---@field MenuDropdown MenuDropdownFactory
---@field MenuGroup fun(args: MenuGroupArgs): MenuWidget
---@field MenuLabel fun(args: MenuLabelArgs): MenuWidget
---@field MenuMainNav fun(args: MenuMainNavArgs): MenuWidget
---@field MenuNav fun(args: MenuNavArgs): MenuWidget
---@field MenuOverlay fun(args: MenuOverlayArgs): MenuWidget
---@field MenuPanel fun(args: MenuPanelArgs): MenuWidget
---@field MenuRaw fun(args: MenuRawArgs): MenuWidget
---@field MenuScreen fun(args: MenuScreenArgs): UIComponent
---@field MenuSegmented fun(args: MenuSegmentedArgs): MenuWidget
---@field MenuSidebar fun(args: MenuSidebarArgs): MenuWidget
---@field MenuSlider fun(args: MenuSliderArgs): MenuWidget
---@field MenuTextField fun(args: MenuTextFieldArgs): MenuWidget
---@field MenuVersion fun(): MenuWidget
---@field Point fun(args: UIComponentRoundShapeConstructor): UIComponentShape|nil
---@field ProgressBar UIComponentProgressBarFactory
---@field RawInput UIRawInputFactory
---@field Ring fun(args: UIComponentRoundShapeConstructor): UIComponentShape|nil
---@field SensorHud UIComponentSensorHudFactory
---@field SensorTuningPanel UIComponentSensorTuningPanelFactory
---@field Slider UIComponentSliderFactory
---@field SpeedTape UIComponentSpeedTapeFactory
---@field Switch UIComponentSwitchFactory
---@field Text UIComponentTextFactory
---@field TextView UIComponentTextViewFactory
---@field ToolTip UIComponentToolTipFactory
---@field Triangle fun(args: UIComponentTriangleConstructor): UIComponentShape|nil
---@field Wedge fun(args: UIComponentWedgeConstructor): UIComponentShape|nil
UIComponent = {}

---@class (exact) UIHmGuiNamespace

---@class (exact) UINamespace
---@field BountyBadge BountyBadge
---@field DrawEx DrawEx
---@field HmGui UIHmGuiNamespace
---@field InteractMarkers InteractMarkers
---@field InteractPrompt InteractPrompt
---@field LoadingScreen LoadingScreen
---@field MapFrame MapFrame
---@field MapLabels MapLabels
---@field OrbitSpinner OrbitSpinner
---@field PoiIcons PoiIcons
---@field TargetBrackets TargetBrackets
---@field WorldMarker WorldMarker
UI = {}

UIRouter = require('UI.HmGui.UICore.UIRouter')

--- Native engine binding hook populated by script/Main.lua.
---@param engine ffi.cdata*
function SetEngine(engine) end
--- System initialization hook populated by script/Main.lua.
function InitSystem() end
--- Application initialization hook populated by script/Main.lua.
function AppInit() end
--- Application main event loop hook populated by script/Main.lua.
function AppEventLoop() end
---@type table<integer, fun(eventData: EventData, payload: PayloadValue|nil)>
EventTunnels = {}
---@type table<integer, string>
EventTunnelNames = {}
--- Application shutdown hook populated by script/Main.lua.
function AppClose() end
--- Engine error handler hook populated by script/Main.lua.
---@generic T
---@param err T
function HandleEngineError(err) end
--- Worker entry hook populated by worker scripts via WorkerFunction.Create.
---@type (fun(payload: number): string?)?
Run = nil
---@type Meridian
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

---@class (exact) jitlib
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
ldexp = math.ldexp
log = math.log
log10 = math.log10
max = math.max
min = math.min
modf = math.modf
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

printf = Log.Info

--- Print a debug stack trace.
function trace() end

--- Print the calling function's debug trace.
function traceFn() end

---@overload fun(path: 'Render'): RenderNamespace
---@overload fun(path: 'Core.Structures'): CoreStructNamespace
---@overload fun(path: 'Core.Util'): CoreUtilNamespace
---@overload fun(path: 'UI'): UINamespace
---@param path string
---@return ModuleTable
function requireAll(path) end

---@param path string
---@return ModuleTable, table<string, GeneratedTypeLoader>?, string[]?, string[]?
function requireAllGenerated(path) end

---@param path string
---@param processFile fun(fileName: string, filePath: string): ModuleValue
---@param processResults fun(path: string, results: ModuleTable)
---@return ModuleTable
function collectAllLuaFiles(path, processFile, processResults) end

---@generic T
---@param v T
---@return string
function typeName(v) end

---@generic T
---@param v T
---@return ClassDef|nil
function classOf(v) end

---@generic T, C
---@param v T
---@param cls C
---@return boolean
function isInstance(v, cls) end

---@generic T
---@param v T
---@return boolean
function isPlainTable(v) end

---@generic T
---@param obj T
---@return T
function ShallowClone(obj) end

---@generic T, K, V
---@param obj T
---@param seen? table<K, V>
---@return T
function DeepClone(obj, seen) end

---@generic K, V
---@param tbl table<K, V>
function SetLengthMetamethod(tbl) end

---@generic K, V
---@param t table<K, V>
---@return fun(): integer, V
function IteratorIndexed(t) end

---@generic T
---@param t T
---@return integer
function IncRef(t) end

---@param id integer
function DecRef(id) end

---@param id integer
---@return RefValue|nil
function Deref(id) end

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

---@generic K, V
---@param t table<K, V>
---@return fun(): V
function Iterator(t) end

Jit = require('Core.Util.Jit')
Namespace = require('Core.Util.Namespace')
PayloadConverter = require('Core.Util.PayloadConverter')
---@type boolean
RequireAll = true
---@type boolean
TableLengthMetamethod = true
WorkerFunction = require('Core.Util.WorkerFunction')

--------------------------------------------------------------------------------
-- Inlined Core.Structures modules (script/Init.lua:L61, L64)

---@generic T
---@param name string
---@param ctor? fun(...)
---@return T
function Class(name, ctor) end

---@generic T, B
---@param name string
---@param base B
---@param ctor? fun(...)
---@return T
function Subclass(name, base, ctor) end

List = require('Core.Structures.List')
Map = require('Core.Structures.Map')
Settings = require('Core.Structures.Settings')

--------------------------------------------------------------------------------
-- Inlined Core.CFFI modules (script/Init.lua:L108-L109)

CPointer = require('Core.CFFI.CPointer')
CStruct = require('Core.CFFI.CStruct')
CType = require('Core.CFFI.CType')
---@type boolean
Ref = true
Type = require('Core.CFFI.Type')

--------------------------------------------------------------------------------
-- Inlined Render modules (script/Init.lua:L200-L201)

Backdrop = require('Render.Backdrop')
Cache = require('Render.Cache')
Pipelines = require('Render.Pipelines')
PolyMesh = require('Render.PolyMesh')
Preload = require('Render.Preload')
ScreenCap = require('Render.ScreenCap')
ShaderHotReload = require('Render.ShaderHotReload')

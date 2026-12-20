-- Luacheck configuration for Meridian / Limit Theory Redux (LuaJIT)
-- Used locally (`luacheck script/`) and in CI (`.github/workflows/lua-check.yaml`).

std = "luajit"

-- Exclude vendored LuaJIT standard/profiler scripts, generated engine FFI files, build outputs, and standalone tools
exclude_files = {
    "script/jit/**/*.lua",
    "engine/**/*.lua",
    "res/**/*.lua",
    "target/**/*.lua",
    "tools/**/*.lua",
}

-- Focus on correctness and real bugs rather than line wrapping or whitespace
max_line_length = false

ignore = {
    -- Allow unused `self` and `_`-prefixed parameters/variables
    "212/self",
    "212/^_",
    "211/^_",
    "213/^_",
    -- Ignore pure whitespace warnings (focus on correctness)
    "611",
    "612",
    "614",
}

-- Files that intentionally extend standard library tables or define global aliases
-- Files that define the globals and stdlib extensions the rest of the scripts read
-- (declared read-only below): each may set what it defines, and nothing else.
files["script/Core/LuaExtensions/IOEx.lua"] = {
    globals = { io = { fields = { "abspath", "exists", "isdir", "islink", "listdir", "listdirex", "mkdir" } } },
}
files["script/Core/LuaExtensions/TableEx.lua"] = {
    globals = { table = { fields = { "clear", "tostring", "equal", "removeValue", "copy", "toSet", "contains" } } },
}
files["script/Core/LuaExtensions/ToString.lua"] = { globals = { "_tostring", "tostring" } }
files["script/Core/LuaExtensions/TypeEx.lua"] = { globals = { "rawtype", "typeName" } }
files["script/Config/Aliases.lua"] = {
    globals = { "insert", "remove", "format", "join", "printf", "trace", "traceFn" },
}
files["script/Core/Util/Clone.lua"] = { globals = { "ShallowClone", "DeepClone" } }
files["script/Core/Util/Iterator.lua"] = { globals = { "Iterator", "IteratorIndexed" } }
files["script/Core/Util/TableLengthMetamethod.lua"] = { globals = { "SetLengthMetamethod" } }
files["script/Core/Util/ToKey.lua"] = { globals = { "ptrToKey", "guidToKey" } }
files["script/Core/CFFI/Ref.lua"] = { globals = { "IncRef", "Deref", "DecRef" } }
files["script/Core/Events/EventListener.lua"] = { globals = { "OnEvent", "SendEvent" } }
files["script/Core/Structures/Class.lua"] = {
    globals = { "Class", "Subclass", "classOf", "isInstance", "isPlainTable" },
}
files["script/Core/Util/RequireAll.lua"] = {
    globals = { "requireAll", "requireAllGenerated", "collectAllLuaFiles" },
}
files["script/States/App/**/Workers/*.lua"] = {
    globals = { "Run" },
}
files["script/Shared/Save/SaveWorker.lua"] = {
    globals = { "Run" },
}

-- Mutable globals intentionally created/updated by the engine and startup scripts
globals = {
    -- Globals.lua namespaces
    "Core",
    "Render",
    "Config",
    "Enums",
    "GameState",
    "UICore",
    "UILayout",
    "UIComponent",
    "AppInit",
    "AppEventLoop",
    "EventTunnels",
    "AppClose",
    "Meridian",

    -- Engine / Main.lua entrypoints and singletons
    "Engine",
    "EventBus",
    "TaskQueue",
    "Input",
    "Window",
    "Gui",
    "Renderer",
    "SetEngine",
    "InitSystem",
    "HandleEngineError",

    -- Init.lua / startup flags & libraries
    "__debug__",
    "__checklevel__",
    "__embedded__",
    "__app__",
    "ffi",
    "jit",
    "lfs",
    "Log",
    "CType",
    "GC",
    "InputContext",
}

-- Read-only globals injected at startup via Namespace.Inline, Aliases, LuaExtensions, ffi_common, and engine meta
read_globals = {
    -- Config/Aliases.lua, RequireAll.lua, and Core/LuaExtensions globals
    "insert",
    "remove",
    "format",
    "join",
    "printf",
    "trace",
    "traceFn",
    "requireAll",
    "requireAllGenerated",
    "collectAllLuaFiles",
    "rawtype",
    "typeName",
    "classOf",
    "isInstance",
    "isPlainTable",
    "ShallowClone",
    "DeepClone",
    "SetLengthMetamethod",
    "IteratorIndexed",
    "IncRef",
    "DecRef",
    "Deref",
    "OnEvent",
    "SendEvent",
    "ptrToKey",
    "guidToKey",
    "_tostring",

    -- math.* functions copied into _G by Init.lua
    "abs", "acos", "asin", "atan", "atan2", "ceil", "cos", "cosh", "deg",
    "exp", "floor", "fmod", "frexp", "huge", "ldexp", "log", "log10",
    "max", "min", "modf", "pi", "pow", "rad", "random", "randomseed",
    "sin", "sinh", "sqrt", "tan", "tanh",

    -- Core.Util (inlined into _G)
    "Clone", "Converter", "Distribution", "ErrorHandler",
    "GlobalRestrict", "InitFiles", "Inspect", "Iterator", "Jit",
    "Namespace", "PayloadConverter", "RequireAll", "TableLengthMetamethod",
    "ToKey", "WorkerFunction",

    -- Core.Structures (inlined into _G)
    "Class", "Subclass", "List", "Map", "MapList", "Settings",

    -- Core.Events (inlined into _G)
    "EventListener", "EventManager", "OldEvent",

    -- Core.CFFI (inlined into _G)
    "CArray", "CMultiArray", "CMultiPointer", "CPointer", "CReference",
    "CStruct", "Ref", "Type", "Wrapper",

    -- Render (inlined into _G)
    "Backdrop", "Cache", "LegacyMaterial", "Pipelines", "PolyMesh",
    "Preload", "ScreenCap", "ShaderHotReload",

    -- UI & Gen namespaces
    "UI", "UIRouter", "Gen",

    -- LuaJIT 5.2-compat & Core/LuaExtensions stdlib methods
    io = { fields = { "abspath", "exists", "isdir", "islink", "listdir", "listdirex", "mkdir" } },
    table = { fields = { "unpack", "clear", "tostring", "equal", "removeValue", "copy", "toSet", "contains" } },
    string = { fields = {
        "__mod", "beginsWith", "capitalize", "contains", "endsWith", "escape",
        "indent", "join", "parse", "replace", "split", "splitPair", "stripPrefix", "stripTo",
    } },

    -- engine/lib/phx/script/ffi_common (inlined into _G)
    "Box3d", "Box3f", "Box3i", "Collision", "CollisionGroup", "CollisionMask",
    "Color", "Error", "IntersectSphereProfiling", "Memory", "MemPool",
    "PointClassification", "PolygonClassification", "Position",
    "RayCastResult", "ShapeCastResult", "TriangleTest",
    "Vec2d", "Vec2f", "Vec2i", "Vec2u",
    "Vec3d", "Vec3f", "Vec3i", "Vec3u",
    "Vec4d", "Vec4f", "Vec4i", "Vec4u",
    "Vertex",

    -- engine/lib/phx/script/meta (FFI generated globals)
    "AlignHorizontal", "AlignVertical", "Audio", "BindGroup", "BindGroupDesc",
    "Bit", "BlendMode", "BoxMesh", "BoxTree", "BSP", "BSPNodeRef", "BSPNodeRel",
    "Button", "Bytes", "ClipRect", "CmdPrimitiveType", "CompareFn", "CubeFace",
    "CullFace", "Cursor", "CursorGrabMode", "CursorIcon", "DataFormat",
    "Directory", "DragAndDropEvent", "DragAndDropState", "Event", "EventData",
    "File", "FocusType", "Font", "FrameStage", "GamepadAxis", "GamepadButton",
    "GamepadState", "GenDesc", "Guid", "GuiLayoutType", "Hash", "HmGui", "Imm",
    "InputDevice", "InputDeviceId", "InputDeviceType", "InstanceField",
    "ContactIndex", "InstantTime", "Intersect", "KeyboardButton", "KeyboardState", "LineSegment",
    "LoadOp", "LodMesh", "Logger", "Material", "Math", "Matrix", "MemoryReport",
    "Mesh", "Metric", "MipFilter", "MouseControl", "MouseState", "Octree",
    "NpcFlight", "Payload", "PayloadTable", "PayloadType", "Physics", "Pipeline",
    "PipelineDesc", "PixelFormat", "Plane", "Polygon", "PolygonMode",
    "PresentMode", "Profiler", "Quat", "Ray", "ReadbackTicket", "RenderPass", "RockIndex", "ScopeTimers", "SensorField", "ShipPoints", "Intercept",
    "RenderPassDesc", "Resource", "ResourceType", "RigidBody", "RNG", "Sampler",
    "SamplerDesc", "SamplerFilter", "Samplers", "SceneList", "SDF", "Shader",
    "ShaderError", "ShaderWatcher", "Shape", "ShotField", "Sound", "SoundInstance", "Sphere",
    "SystemEvent", "SystemEventState", "TargetSurface", "TaskResult",
    "Tex1D", "Tex2D", "Tex3D", "TexCube", "TexFilter", "TexFormat",
    -- (a loading screen sets `TexGen.pause` while it builds)
    TexGen = { other_fields = true, fields = { pause = { read_only = false } } },
    "TextAlignment", "TextData", "TextStyle", "TexUsage", "TexView",
    "TexWrapMode", "Time", "Timer", "TimeStamp", "Topology", "TouchpadAxis",
    "TouchpadState", "Triangle", "Trigger", "VertexLayout", "WindowMode",
    "WorkerId",
}

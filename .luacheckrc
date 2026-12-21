-- Luacheck configuration for Meridian / Limit Theory Redux (LuaJIT)
-- Used locally (`luacheck script/`) and in CI (`.github/workflows/lua-check.yaml`).

std = "luajit"

-- Exclude vendored LuaJIT standard/profiler scripts, generated/vendored engine FFI files, and build outputs
exclude_files = {
    "script/jit/**/*.lua",
    "engine/lib/luajit-ffi-gen/**/*.lua",
    "engine/lib/phx/script/ffi_gen/**/*.lua",
    "engine/lib/phx/script/ffi_common/**/*.lua",
    "engine/lib/phx/script/meta/**/*.lua",
    "engine/lib/phx/script/meta_manual/**/*.lua",
    "engine/lib/phx/script/lfs_ffi.lua",
    "engine/lib/phx/script/libphx.lua",
    "res/**/*.lua",
    "target/**/*.lua",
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
files["script/Core/CFFI/Ref.lua"] = { globals = { "IncRef", "Deref", "DecRef" } }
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

-- Core startup & defining files that initialize read-only engine singletons and namespaces
files["script/Globals.lua"] = {
    globals = {
        "Core", "Render", "Config", "Enums", "GameState",
        "UICore", "UILayout", "UIComponent",
        "AppInit", "AppEventLoop", "EventTunnels", "EventTunnelNames", "AppClose", "Meridian",
    },
}
files["script/Main.lua"] = {
    globals = {
        "Engine", "EventBus", "TaskQueue", "Input", "Window", "Gui", "Renderer",
        "SetEngine", "InitSystem", "HandleEngineError",
        "AppInit", "AppEventLoop", "AppClose",
    },
    read_globals = {
        Config = { other_fields = true, fields = { gameVersion = { read_only = false } } },
    },
}
files["script/Init.lua"] = {
    globals = {
        "__debug__", "__checklevel__", "__embedded__",
        "ffi", "jit", "lfs", "Log", "Render", "Core", "CType",
    },
}
files["script/Types/GameState.lua"] = { globals = { "GameState" } }
files["script/States/App/Meridian.lua"] = {
    globals = { "Meridian" },
    read_globals = {
        Config = {
            other_fields = true,
            fields = {
                gen = {
                    other_fields = true,
                    fields = {
                        scalePlanet = { read_only = false },
                        scalePlanetMod = { read_only = false },
                        scaleSystem = { read_only = false },
                    },
                },
            },
        },
        GameState = {
            other_fields = true,
            fields = {
                startGame = { read_only = false },
                audio = { other_fields = true, fields = { soundEnabled = { read_only = false } } },
                player = { other_fields = true, fields = { startupCamera = { read_only = false } } },
                render = {
                    other_fields = true,
                    fields = { zNear = { read_only = false }, zFar = { read_only = false } },
                },
            },
        },
    },
}

-- Namespace population directories
files["script/UI/HmGui/UICore/*.lua"] = { globals = { "UICore" } }
files["script/UI/HmGui/Layouts/*.lua"] = { globals = { "UILayout" } }
files["script/UI/HmGui/Components/**/*.lua"] = { globals = { "UIComponent" } }
files["script/Enums/**/*.lua"] = { globals = { "Enums" } }
files["script/Config/**/*.lua"] = { globals = { "Config" } }

-- Targeted runtime field writers for GC, Meridian, Enums, Config, and GameState
files["script/States/Application.lua"] = {
    read_globals = {
        GameState = {
            other_fields = true,
            fields = {
                paused = { read_only = false },
                audio = { other_fields = true, fields = { manager = { read_only = false } } },
                debug = {
                    other_fields = true,
                    fields = {
                        metricsEnabled = { read_only = false },
                        physics = { other_fields = true, fields = { drawWireframes = { read_only = false } } },
                    },
                },
                render = {
                    other_fields = true,
                    fields = {
                        fullscreen = { read_only = false },
                        gameWindow = { read_only = false },
                        resX = { read_only = false },
                        resY = { read_only = false },
                    },
                },
            },
        },
        GC = {
            other_fields = true,
            fields = { debug = { other_fields = true, fields = { spreadFrames = { read_only = false } } } },
        },
    },
}
files["script/Modules/Constructs/Systems/AutoPilotSystem.lua"] = {
    read_globals = { Meridian = { other_fields = true, fields = { course = { read_only = false } } } },
}
files["script/Modules/Constructs/Systems/TravelDriveSystem.lua"] = {
    read_globals = { Meridian = { other_fields = true, fields = { course = { read_only = false } } } },
}
files["script/Modules/Navigation/Systems/GalaxyMap.lua"] = {
    read_globals = {
        Meridian = {
            other_fields = true,
            fields = { mapClosedFrame = { read_only = false }, mapMode = { read_only = false } },
        },
    },
}
files["script/UI/HmGui/Views/Gameplay/OverviewPanel.lua"] = {
    read_globals = { Meridian = { other_fields = true, fields = { arrivalAction = { read_only = false } } } },
}
files["script/UI/HmGui/Views/Gameplay/WindowsPanel.lua"] = {
    read_globals = { Meridian = { other_fields = true, fields = { drawerTab = { read_only = false } } } },
}
files["script/Shared/Audio/MusicPlayer.lua"] = {
    read_globals = {
        Enums = {
            other_fields = true,
            fields = { SoundtrackCount = { read_only = false }, SoundtrackNames = { read_only = false } },
        },
        GameState = {
            other_fields = true,
            fields = { audio = { other_fields = true, fields = { musicVolume = { read_only = false } } } },
        },
    },
}
files["script/Shared/UserSettings.lua"] = {
    read_globals = {
        Config = {
            other_fields = true,
            fields = {
                game = {
                    other_fields = true,
                    fields = { moonTexRes = { read_only = false }, planetTexRes = { read_only = false } },
                },
                render = {
                    other_fields = true,
                    fields = {
                        camera = { other_fields = true, fields = { fov = { read_only = false } } },
                        postFx = {
                            other_fields = true,
                            fields = {
                                bloom = { other_fields = true, fields = { enable = { read_only = false } } },
                                film = { other_fields = true, fields = { enable = { read_only = false } } },
                                fxaa = { other_fields = true, fields = { enable = { read_only = false } } },
                                tonemap = { other_fields = true, fields = { exposure = { read_only = false } } },
                            },
                        },
                    },
                },
            },
        },
        GameState = {
            other_fields = true,
            fields = {
                render = {
                    other_fields = true,
                    fields = {
                        fullscreen = { read_only = false },
                        fullscreenExclusive = { read_only = false },
                        presentMode = { read_only = false },
                        resX = { read_only = false },
                        resY = { read_only = false },
                        vsync = { read_only = false },
                    },
                },
            },
        },
    },
}
files["script/States/App/Meridian/Deps.lua"] = {
    read_globals = {
        Config = {
            other_fields = true,
            fields = {
                gen = {
                    other_fields = true,
                    fields = {
                        scalePlanet = { read_only = false },
                        scalePlanetMod = { read_only = false },
                        scaleSystem = { read_only = false },
                    },
                },
            },
        },
        GameState = {
            other_fields = true,
            fields = {
                render = {
                    other_fields = true,
                    fields = { zNear = { read_only = false }, zFar = { read_only = false } },
                },
            },
        },
    },
}
files["script/States/App/Tests/JumpTest.lua"] = {
    read_globals = {
        Config = {
            other_fields = true,
            fields = { paths = { other_fields = true, fields = { files = { read_only = false } } } },
        },
        GameState = {
            other_fields = true,
            fields = { render = { other_fields = true, fields = { fullscreen = { read_only = false } } } },
        },
    },
}
files["script/States/App/Tests/MenuSmokeTest.lua"] = {
    read_globals = {
        Config = {
            other_fields = true,
            fields = { paths = { other_fields = true, fields = { files = { read_only = false } } } },
        },
        GameState = {
            other_fields = true,
            fields = { render = { other_fields = true, fields = { fullscreen = { read_only = false } } } },
        },
    },
}
files["script/UI/HmGui/Views/Gameplay/DebugMenu.lua"] = {
    read_globals = {
        Config = {
            other_fields = true,
            fields = {
                game = {
                    other_fields = true,
                    fields = { debug = { other_fields = true, fields = { revealShips = { read_only = false } } } },
                },
            },
        },
    },
}
files["script/Modules/Navigation/Systems/SystemOverview.lua"] = {
    read_globals = {
        GameState = {
            other_fields = true,
            fields = {
                ui = {
                    other_fields = true,
                    fields = {
                        overviewFilterOrder = { read_only = false },
                        overviewFilters = { read_only = false },
                        overviewSort = { read_only = false },
                        overviewSortDescending = { read_only = false },
                    },
                },
            },
        },
    },
}
files["script/UI/HmGui/Views/MainMenu/Background.lua"] = {
    read_globals = {
        GameState = {
            other_fields = true,
            fields = { ui = { other_fields = true, fields = { backgroundClockEnabled = { read_only = false } } } },
        },
    },
}
files["script/UI/HmGui/Views/MainMenu/Settings.lua"] = {
    read_globals = {
        GameState = {
            other_fields = true,
            fields = {
                audio = {
                    other_fields = true,
                    fields = {
                        effectsVolume = { read_only = false },
                        masterVolume = { read_only = false },
                        soundEnabled = { read_only = false },
                        voiceVolume = { read_only = false },
                    },
                },
                input = {
                    other_fields = true,
                    fields = {
                        invertPitch = { read_only = false },
                        mouseSensitivity = { read_only = false },
                    },
                },
                privacy = {
                    other_fields = true,
                    fields = { sendCrashReports = { read_only = false } },
                },
                render = {
                    other_fields = true,
                    fields = {
                        bloom = { read_only = false },
                        brightness = { read_only = false },
                        filmGrain = { read_only = false },
                        fov = { read_only = false },
                        look = { read_only = false },
                        shakeIntensity = { read_only = false },
                        smoothing = { read_only = false },
                        speedIntensity = { read_only = false },
                        superSampleRate = { read_only = false },
                        textureQuality = { read_only = false },
                        vsync = { read_only = false },
                    },
                },
                ui = {
                    other_fields = true,
                    fields = {
                        drawHud = { read_only = false },
                        hudFade = { read_only = false },
                        hudPopupTime = { read_only = false },
                        hudScale = { read_only = false },
                        showIndicatorNames = { read_only = false },
                    },
                },
            },
        },
    },
}

-- Engine FFI extensions: define global onDef_* hooks and register dynamic event/worker IDs
files["engine/lib/phx/script/ffi_ext/*.lua"] = {
    ignore = { "111/^onDef_" },
}
files["engine/lib/phx/script/ffi_ext/EventBus.lua"] = {
    globals = { "Event", "EventTunnels", "EventTunnelNames" },
}
files["engine/lib/phx/script/ffi_ext/TaskQueue.lua"] = {
    globals = { "WorkerId" },
}

-- Shared headless LuaJIT bootstrap that initializes engine shims for tools/
files["tools/lib/headless_env.lua"] = {
    globals = {
        "Log", "Math", "SetLengthMetamethod", "rawtype", "Guid",
        "Color", "Vec3f", "Vec3d", "Vec2f", "Position", "Ray",
        "Enums", "RNG", "Config",
    },
}

-- Read-only globals injected at startup via Globals, Main, Init, Namespace.Inline, Aliases, LuaExtensions, ffi_common, and engine meta
read_globals = {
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
    "EventTunnelNames",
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
    "_tostring",

    -- math.* functions copied into _G by Init.lua
    "abs", "acos", "asin", "atan", "atan2", "ceil", "cos", "cosh", "deg",
    "exp", "floor", "fmod", "frexp", "ldexp", "log", "log10",
    "max", "min", "modf", "pow", "rad", "random", "randomseed",
    "sin", "sinh", "sqrt", "tan", "tanh",

    -- Core.Util (inlined into _G)
    "Clone", "Converter", "Distribution", "ErrorHandler",
    "GlobalRestrict", "InitFiles", "Inspect", "Iterator", "Jit",
    "Namespace", "PayloadConverter", "RequireAll", "TableLengthMetamethod",
    "WorkerFunction",

    -- Core.Structures (inlined into _G)
    "Class", "Subclass", "List", "Map", "Settings",

    -- Core.CFFI (inlined into _G)
    "CArray", "CMultiArray", "CMultiPointer", "CPointer", "CReference",
    "CStruct", "Ref", "Type",

    -- Render (inlined into _G)
    "Backdrop", "Cache", "Pipelines", "PolyMesh",
    "Preload", "ScreenCap", "ShaderHotReload",

    -- UI namespaces
    "UI", "UIRouter",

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
    "PresentMode", "ProcessMemory", "Profiler", "Quat", "Ray", "ReadbackTicket", "RenderPass", "RockIndex", "ScopeTimers", "SensorField", "ShipPoints", "Intercept",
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

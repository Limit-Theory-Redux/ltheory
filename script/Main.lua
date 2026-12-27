-- The game's own paths first: a LUA_PATH set for another LuaJIT must not shadow its modules.
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;./script/?/__init__.lua;'
    .. './script/?.ext.lua;./script/?.ffi.lua;' .. package.path

require('Init')
local ErrorHandler = require('Core.Util.ErrorHandler')

-- Lua hot reloading, and what drives the run from files, when they are on (doc/script/hot-reload.md).
local luaReload, devHost = nil, nil

function SetEngine(engine)
    Engine = ffi.cast('Engine*', engine)
    ---@cast Engine Engine

    EventBus = Engine:eventBus()
    TaskQueue = Engine:taskQueue()
    Input = Engine:input()
    Window = Engine:window()
    Gui = Engine:hmGui()
    Renderer = Engine:renderer()

    if package.loaded['Core.Reload.SourceRecord'] then
        luaReload = require('Core.Reload.LuaReload')
        luaReload:start()
        local dir = os.getenv("LTHEORY_DEV_DIR") or ""
        if dir ~= "" then
            devHost = require('Core.Reload.DevHost')
            if not devHost:begin(dir) then devHost = nil end
        end
    end
end

-- The app state that InitSystem loads; nil until it succeeds.
local appState = nil

function InitSystem()
    Core.Call(function()
        -- Default state: LTheoryRedux. The engine sets __app__ only when it is started with an app name; from here on
        -- it always has the app's name, since reading an undefined global is an error below.
        local app = (__app__ or "") ~= "" and __app__ or 'LTheoryRedux'
        __app__ = app
        Log.Debug("Application name: %s", app)

        GlobalRestrict.On()

        dofile('./script/Config/Version.lua')

        if Config.engineVersion ~= "0.0.0" and Config.engineVersion ~= Core.FFI.Engine.GetVersion() then
            Log.Error("Engine and script version mismatch. Engine: %s. Script expects: %s.",
                Core.FFI.Engine.GetVersion(), Config.engineVersion)
        end

        -- ensure App.lua is loaded first
        dofile('./script/Config/App.lua')

        -- Load Enums
        for _, fname in ipairs(io.listdirex(Config.paths.enums)) do
            dofile(Config.paths.enums .. fname)
        end

        local configDir = io.listdir('./script/Config', true)

        local function loadConfigFiles(configDir)
            -- Ensure dependencies are loaded first
            local success, items = pcall(require, "Shared.Registries.Items")
            if not success then
                Log.Error("Failed to load Shared.Registries.Items: %s", tostring(items))
            end

            for _, fpath in ipairs(configDir) do
                -- Skip App.lua, __init__.lua, and the Rulesets and Scenarios
                -- directories (loaded through their lists when needed)
                if fpath ~= "./script/Config/App.lua" and
                    not string.find(fpath, "__init__") and
                    not string.find(fpath, "Rulesets") and
                    not string.find(fpath, "Scenarios") then
                    Log.Debug("Loading config file: %s", fpath)
                    local success, res = pcall(dofile, fpath)
                    if not success then
                        Log.Warn("Config file %s could not be executed: %s", fpath, tostring(res))
                    end
                end
            end
        end

        -- Load Config Files
        loadConfigFiles(configDir)

        -- Load Types
        for _, fname in ipairs(io.listdirex(Config.paths.types)) do
            dofile(Config.paths.types .. fname)
        end

        Namespace.LoadInline('UI.HmGui.UICore')
        Namespace.LoadInline('UI.HmGui.Components')
        Namespace.LoadInline('UI.HmGui.Layouts')
        Namespace.LoadInline('UI.HmGui.Views')
        Namespace.LoadInline('UI.HmGui.Pages') -- needs to be loaded in correct order
        Namespace.Load('UI')

        -- LTHEORY_JITV=<file> logs every trace LuaJIT compiles or aborts (jit.v), to find code it can't compile.
        if os.getenv("LTHEORY_JITV") then require("jit.v").on(os.getenv("LTHEORY_JITV")) end
        jit.opt.start(
            format('maxtrace=%d', Config.jit.tune.maxTrace),
            format('maxrecord=%d', Config.jit.tune.maxRecord),
            format('maxirconst=%d', Config.jit.tune.maxConst),
            format('maxside=%d', Config.jit.tune.maxSide),
            format('maxsnap=%d', Config.jit.tune.maxSnap),
            format('hotloop=%d', Config.jit.tune.hotLoop),
            format('hotexit=%d', Config.jit.tune.hotExit),
            format('tryside=%d', Config.jit.tune.trySide),
            format('instunroll=%d', Config.jit.tune.instUnroll),
            format('loopunroll=%d', Config.jit.tune.loopUnroll),
            format('callunroll=%d', Config.jit.tune.callUnroll),
            format('recunroll=%d', Config.jit.tune.recUnroll),
            format('sizemcode=%d', Config.jit.tune.sizeMCode),
            format('maxmcode=%d', Config.jit.tune.maxMCode)
        )

        -- local logG = io.open("_g.log", "w+")
        -- io.output(logG)
        -- io.write(Inspect(_G))
        -- io.close(logG)

        -- check for / and replace with . to allow for subdirectory calls (e.g. ECS/UniverseCreationTest)
        if app:find("/") then app = app:gsub("/", ".") end

        local foundState, state = pcall(require, 'States.App.' .. app)
        local foundTest, test = pcall(require, 'States.App.Tests.' .. app)

        if foundState then
            appState = state
        elseif foundTest then
            appState = test
        -- If the error returned is "module 'States.App.<app>' not found:",
        -- then the error is in test instead.
        elseif tostring(state):match("^module 'States%.App%." .. app .. "' not found:") then
            error(format("Failed to load States.Apps.Tests.%s: %s", app, tostring(test)))
        else
            error(format("Failed to load States.Apps.%s: %s", app, tostring(state)))
        end
        if devHost then devHost:setApp(app, appState) end
    end)
end

-- The engine calls these only while no exit is requested, except AppClose,
-- which also runs after a failed InitSystem left no app.
function AppInit()
    if devHost and not devHost.app then return end
    Core.Call(appState.appInit, appState)
end

function AppEventLoop()
    if devHost then return devHost:frame() end
    if luaReload then luaReload:update() end
    Core.Call(appState.eventLoop, appState)
end

function AppClose()
    if devHost then appState = devHost.app end
    if appState then
        Core.Call(appState.doExit, appState)
    end
    GlobalRestrict.Off()
end

function HandleEngineError(err)
    ErrorHandler(err)
end

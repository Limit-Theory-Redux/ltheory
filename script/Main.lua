package.path = './engine/lib/phx/script/?.lua'
    .. ';./script/?.lua'
    .. ';./script/?/__init__.lua'
    .. ';./script/?.ext.lua'
    .. ';./script/?.ffi.lua'
    .. ';' .. package.path

require('Init')
local ErrorHandler = require('Core.Util.ErrorHandler')

--- Bind the native Engine pointer and cache its subsystem handles as globals.
---@param engine ffi.cdata*
function SetEngine(engine)
    -- ffi.cast knows only the C type: say which Lua class it is
    Engine = ffi.cast('Engine*', engine) --[[@as Engine]]

    EventBus = Engine:eventBus()
    TaskQueue = Engine:taskQueue()
    Input = Engine:input()
    Window = Engine:window()
    Gui = Engine:hmGui()
    Renderer = Engine:renderer()
end

--- Initialize configuration, data registries, UI namespaces, JIT options, and app lifecycle hooks.
function InitSystem()
    Core.Call(function()
        -- Default state: Meridian. The engine passes "" (not nil) when no
        -- --app-name is given, so an empty string must fall through too.
        local app = (__app__ or "") ~= "" and __app__ or 'Meridian'
        Log.Debug("Application name: %s", app)

        GlobalRestrict.On()

        dofile('./script/Config/Version.lua')

        -- Not stamped by CI (a local build): the engine's version, which is
        -- the workspace's (Cargo.toml) with "-dev"
        if Config.gameVersion == "0.0.0" then
            Config.gameVersion = Core.FFI.Engine.GetVersion()
        end

        if Config.gameVersion ~= Core.FFI.Engine.GetVersion() then
            Log.Error("Engine and script version mismatch. Engine: %s. Script: %s.", Core.FFI.Engine.GetVersion(),
                Config.gameVersion)
        end

        -- ensure App.lua is loaded first
        dofile('./script/Config/App.lua')

        -- Load Enums
        for _, fname in ipairs(io.listdirex(Config.paths.enums)) do
            dofile(Config.paths.enums .. fname)
        end

        local configDir = io.listdir('./script/Config', true)

        ---@param files string[]
        local function loadConfigFiles(files)
            -- Ensure dependencies are loaded first
            local itemsOk, items = pcall(require, "Shared.Registries.Items")
            if not itemsOk then
                Log.Error("Failed to load Shared.Registries.Items: %s", tostring(items))
            end

            for _, fpath in ipairs(files) do
                -- Skip App.lua, Version.lua (already loaded and resolved above),
                -- __init__.lua, and the Rulesets and Scenarios directories
                if fpath ~= "./script/Config/App.lua" and
                    fpath ~= "./script/Config/Version.lua" and
                    not string.find(fpath, "__init__") and
                    not string.find(fpath, "Rulesets") and
                    not string.find(fpath, "Scenarios") then
                    Log.Debug("Loading config file: %s", fpath)
                    local ok, res = pcall(dofile, fpath)
                    if not ok then
                        Log.Warn("Config file %s could not be executed: %s", fpath, tostring(res))
                    end
                end
            end
        end

        -- Load Config Files
        loadConfigFiles(configDir)

        -- Fill the data registries (items, recipes, fittings, hulls): see
        -- Shared/Definitions/__init__.lua for why this is explicit
        -- A mistake in res/data/*.toml stops the game here, saying where it is:
        -- a game with half its items missing would only fail later, somewhere
        -- that has nothing to do with the mistake.
        local defsOk, defsErr = pcall(require, "Shared.Definitions")
        if not defsOk then
            Log.Error("Failed to load the game's data: %s", tostring(defsErr))
            error("The game's data could not be loaded:\n" .. tostring(defsErr), 0)
        end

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

        -- A launch state (a testbed, a test) is what a crash report's repro starts again
        if app ~= 'Meridian' then require('Shared.Tools.Repro').fact("app", app) end

        -- check for / and replace with . to allow for subdirectory calls (e.g. ECS/UniverseCreationTest)
        if app:find("/") then app = app:gsub("/", ".") end

        local foundState, state = pcall(require, 'States.App.' .. app)
        local foundTest, test = pcall(require, 'States.App.Tests.' .. app)

        local appState = nil
        if foundState then
            appState = state
        elseif foundTest then
            appState = test
        end

        if appState == nil then
            -- If the error returned is "module 'States.App.<app>' not found:",
            -- then the error is in test instead.
            if tostring(state):match("^module 'States%.App%." .. app .. "' not found:") then
                Log.Error("Failed to load States.Apps.Tests.%s: %s", app, tostring(test))
            else
                Log.Error("Failed to load States.Apps.%s: %s", app, tostring(state))
            end
        end

        --- Run the active application state's initialization hook.
        function AppInit()
            Core.Call(appState.appInit, appState)
        end

        --- Run the active application state's main event loop.
        function AppEventLoop()
            Core.Call(appState.eventLoop, appState)
        end

        --- Run the active application state's exit hook and disable global restrictions.
        function AppClose()
            Core.Call(appState.doExit, appState)
            GlobalRestrict.Off()
        end
    end)
end

--- Forward an engine error to the global Lua error handler.
---@param err string|TableVal|nil
function HandleEngineError(err)
    ErrorHandler(err)
end

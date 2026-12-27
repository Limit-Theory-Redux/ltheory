-- Drives a running game from files, for development: with LTHEORY_DEV_DIR=<folder> the game runs the Lua files
-- put into that folder and writes what they print next to them. It is how a script or an agent that can't click
-- in the window tries things in a running game, and how several test apps run in one process: an app that ends
-- doesn't end the process, and the next one starts with all scripts loaded again.
-- How it is used: doc/script/hot-reload.md; `tools/dev/ltr_dev.py` writes the files and waits for the answers.
--
-- `<name>.lua` is taken away as it is read and `<name>.out` is there, whole, once it is done: what it printed,
-- what it returned, and a last line "-- ok" or "-- error". A command runs as a coroutine, several of them side
-- by side, with `Dev` (below) and everything global. It reads files of this machine only and opens no port.

local LuaReload    = require("Core.Reload.LuaReload")
local SourceRecord = require("Core.Reload.SourceRecord")

local rawtype = rawtype or type

-- The app that runs while there is nothing to do.
local IDLE = "DevIdle"
-- Seconds between two looks into the folder.
local LOOK_S = 0.05
-- Seconds an app started by a command may run, unless the command says otherwise.
local APP_TIMEOUT_S = 120
-- Seconds an ended app stays before the idle one takes its place: the next command may start another.
local LINGER_S = 0.3
-- Lines of the log kept for an app's run.
local LOG_LINES = 2000
-- The exit code of an app that ran out of time.
local TIMED_OUT = 124

-- The global tables the scripts fill as they load: emptied to what they were for the next app.
local FILLED = {
    "Core", "Render", "Config", "Enums", "GameState", "UICore", "UILayout", "UIComponent", "EventTunnels",
    "EventTunnelNames", "EventTunnelOwners", "LimitTheoryRedux", "Event",
}

---@class DevCommand
---@field name string
---@field co thread
---@field lines string[]
---@field startedAt number
---@field wake (fun(): boolean, any, any)|nil What it waits for: true and up to two values once it is there

---@class DevAppRun
---@field name string
---@field startedAt number
---@field timeoutS number
---@field code integer|nil Its exit code, once it has ended
---@field endedAt number|nil
---@field waited boolean|nil Whether a command waits for its end
---@field log string[] What it wrote to the log (`Log.Info`, `Log.Warn`) and its errors with where they were

---@class DevHost
local DevHost = {
    dir = nil,
    ---@type Application|nil
    app = nil,
    ---@type DevAppRun|nil
    run = nil,
    ---@type { name: string, env: table<string, string>, timeoutS: number, run: DevAppRun|nil }|nil
    request = nil,
    quitting = false,
    ---@type DevCommand[]
    commands = {},
    env = {},
    workers = {},
    nextLook = 0,
}

---@param t table
local function shallow(t)
    local copy = {}
    for k, v in next, t do copy[k] = v end
    return copy
end

---@param t table
---@param content table
local function refill(t, content)
    for k in next, shallow(t) do
        if content[k] == nil then rawset(t, k, nil) end
    end
    for k, v in next, content do
        if not rawequal(rawget(t, k), v) then rawset(t, k, v) end
    end
end

---@param name string
---@param timeoutS number
---@return DevAppRun
local function newRun(name, timeoutS)
    return { name = name, startedAt = Engine:getTime(), timeoutS = timeoutS, log = {} }
end

---Keeps what the app that runs tells, for the command that waits for it.
---@param line string
function DevHost:tell(line)
    local log = self.run and self.run.log
    if not log then return end
    if #log >= LOG_LINES then table.remove(log, 1) end
    log[#log + 1] = line
end

---Has the log's lines and the errors come past `tell`.
function DevHost:listen()
    local info, warn, handle = Log.Info, Log.Warn, ErrorHandler
    function Log.Info(...)
        self:tell(format(...))
        return info(...)
    end
    function Log.Warn(...)
        self:tell("warning: " .. format(...))
        return warn(...)
    end
    rawset(_G, "ErrorHandler", function(e)
        self:tell(debug.traceback("error: " .. tostring(e):gsub("\27%[[%d;]*m", ""), 2))
        -- It prints much of the stack through the log, which would come past here as well.
        local plain = Log.Info
        Log.Info = info
        handle(e)
        Log.Info = plain
        return e
    end)
end

---Why a folder can't be the one for commands: its scripts are deleted as they are read, so it must not be one
---that has scripts of anyone's. Commands of `tools/dev/ltr_dev.py` may be there: it can be quicker than the game.
---@param dir string Ending in "/"
---@return string|nil
local function whyNot(dir)
    if not io.isdir(dir) then return "there is no such folder" end
    local function plain(path) return (path:gsub("\\", "/"):gsub("/*$", "/"):lower()) end
    local here = plain(lfs.currentdir())
    if plain(io.abspath(dir)):sub(1, #here) == here then return "it is inside the game's folder" end
    for _, name in ipairs((io.listdirex(dir))) do
        if name:lower():find("%.lua$") and not name:find("^cmd%-%d+%-%d+%-%d+%.lua$") then return "it has .lua files already (" .. name .. ")" end
    end
    return nil
end

---Remembers the Lua state as it is before any app is loaded, and starts to answer commands.
---@param dir string
function DevHost:begin(dir)
    self.dir = dir:gsub("[/\\]+$", "") .. "/"
    local why = whyNot(self.dir)
    if why then
        Log.Warn("DEV refused LTHEORY_DEV_DIR=%s: %s. Commands are deleted as they are read, so it must be an "
            .. "empty folder of its own; no commands are read", self.dir, why)
        return false
    end
    self.modules = shallow(package.loaded)
    self.tables = {}
    for _, name in ipairs(FILLED) do
        local t = rawget(_G, name)
        if rawtype(t) == "table" then self.tables[t] = shallow(t) end
    end
    local getenv = os.getenv
    os.getenv = function(name)
        local value = self.env[name]
        if value ~= nil then return value or nil end
        return getenv(name)
    end
    Core.RunHost = self
    self:listen()
    self.globals = shallow(_G)
    -- `Core` was noted before it knew its host.
    if self.tables[Core] then self.tables[Core].RunHost = self end
    Log.Info("DEV ready dir=%s", self.dir)
    return true
end

---@param name string
---@param app Application
function DevHost:setApp(name, app)
    self.app = app
    if not self.run or self.run.code then
        self.run = newRun(name, math.huge)
    end
end

---An exit was asked for (`Engine:exit`, `Engine:exitWithCode`): the app has ended, the process goes on.
---@param code integer
---@return boolean handled
function DevHost:onExit(code)
    if self.quitting or not self.run or self.run.name == IDLE then return false end
    if not self.run.code then
        self.run.code, self.run.endedAt = tonumber(code), Engine:getTime()
        Log.Info("DEV app ended name=%s code=%d seconds=%.2f", self.run.name, self.run.code,
            Engine:getTime() - self.run.startedAt)
    end
    return true
end

---A worker of an app before, still running: it takes the next app's tasks too, and looks for changed scripts itself.
---@return integer|nil workerId
function DevHost:runningWorker(name, scriptPath, count)
    local worker = self.workers[name]
    if not worker or worker.scriptPath ~= scriptPath or worker.count ~= count then return nil end
    -- What the app before didn't fetch isn't for this one.
    local until_ = Engine:getTime() + 5
    while Engine:getTime() < until_ do
        local left = TaskQueue:tasksInWork(worker.id)
        if left == nil or left[0] == 0 then break end
        TaskQueue:waitTaskResult(worker.id, 50)
    end
    return worker.id
end

function DevHost:workerStarted(name, id, scriptPath, count)
    self.workers[name] = { id = id, scriptPath = scriptPath, count = count }
end

---Ends the app and brings the Lua state back to before it was loaded.
function DevHost:stopApp()
    local app = self.app
    self.app = nil
    if app then xpcall(app.doExit, require("Core.Util.ErrorHandler"), app) end
    -- A frame that ended in an error left events behind; the bus starts the next one only without any.
    if self.cutShort then
        while EventBus:nextEvent() ~= nil do end
        self.cutShort = false
    end

    local tunnels = {}
    for id in next, EventTunnels do tunnels[#tunnels + 1] = id end
    for _, id in ipairs(tunnels) do EventBus:unsubscribe(id) end
    EventBus:setTimeScale(1)

    -- The bus keeps an app's events, with no one listening: the next app's get new numbers.
    self.tables[Event].NextFreeId = Event.NextFreeId

    for name in next, shallow(package.loaded) do
        if self.modules[name] == nil then
            local keep = false
            for _, source in ipairs(SourceRecord.list) do
                -- C types can't be declared twice.
                if source.modules[name] and (source.text:find("ffi%.cdef") or source.text:find("CType%.Struct")) then
                    keep = true
                end
            end
            if not keep then package.loaded[name] = nil end
        end
    end
    requireAllForget()
    for t, content in next, self.tables do refill(t, content) end
    refill(_G, self.globals)
    LuaReload:forgetUnloaded()
    Input:setCursorVisible(true)
    GC.Collect()
    GC.Collect() -- the second runs the finalizers the first has queued
end

---Loads and starts an app as the engine does at its start.
---@param request { name: string, env: table<string, string>, timeoutS: number }
---@return DevAppRun
function DevHost:startApp(request)
    self:stopApp()
    LuaReload:check()
    self.env = request.env
    local run = newRun(request.name, request.timeoutS)
    self.run = run
    rawset(_G, "__app__", request.name)
    Log.Info("DEV app start name=%s", request.name)
    InitSystem()
    if self.app and not run.code then AppInit() end
    if not run.code then
        Log.Info("DEV app running name=%s load_seconds=%.2f", request.name, Engine:getTime() - run.startedAt)
    end
    return run
end

-- What a command can call -------------------------------------------------------------------------------------

---@class Dev
local Dev = {}

---Waits until `check` returns something true, and returns that.
---@param check fun(): any
---@param timeoutS number|nil 60 by default
function Dev.waitFor(check, timeoutS)
    local deadline = Engine:getTime() + (timeoutS or 60)
    return coroutine.yield(function()
        local value = check()
        if value then return true, value end
        if Engine:getTime() >= deadline then error("Dev.waitFor: ran out of time", 0) end
        return false
    end)
end

---@param n integer frames
function Dev.frames(n)
    return coroutine.yield(function()
        n = n - 1
        return n < 0
    end)
end

---@param seconds number
function Dev.wait(seconds)
    local at = Engine:getTime() + seconds
    return coroutine.yield(function() return Engine:getTime() >= at end)
end

---Runs an app from the start, with all scripts loaded again, and waits for its end.
---@param name string As on the command line: "Economy/MarketTest"
---@param options { env: table<string, string|false>|nil, timeout: number|nil, wait: boolean|nil }|nil `env`:
---environment variables as the scripts see them (false: not set); `timeout`: seconds; `wait` = false: come back
---once it runs
---@return integer|nil code Its exit code (124: it ran out of time); nil with `wait` = false
---@return string[] log What it wrote to the log; with `wait` = false it goes on growing
function Dev.runApp(name, options)
    options = options or {}
    local request
    return coroutine.yield(function()
        if not request then
            -- One at a time: an app another command waits for goes on to its end.
            if DevHost.request or (DevHost.run and DevHost.run.waited and not DevHost.run.code) then return false end
            request = { name = name, env = options.env or {}, timeoutS = options.timeout or APP_TIMEOUT_S }
            request.waited = options.wait ~= false
            if not request.waited and not options.timeout then request.timeoutS = math.huge end
            DevHost.request = request
            return false
        end
        local run = request.run
        if not run then return false end
        return not request.waited or run.code ~= nil, run.code, run.log
    end)
end

---Ends the app; the idle one takes its place.
function Dev.stopApp()
    DevHost.request = { name = IDLE, env = {}, timeoutS = math.huge }
    return Dev.frames(1)
end

---@return string|nil name The app that runs
---@return Application|nil app
function Dev.app()
    return DevHost.run and DevHost.run.name, DevHost.app
end

---Puts saved scripts into the game now and tells what came of it, a line per file.
---@return string
function Dev.reload()
    local lines = {}
    for _, r in ipairs(LuaReload:check()) do
        lines[#lines + 1] = r.ok and format("ok %s %s", r.path, r.line or "") or format("FAILED %s %s", r.path, r.error)
        for _, text in ipairs(r.notes) do lines[#lines + 1] = "  note: " .. text end
    end
    return #lines > 0 and table.concat(lines, "\n") or "no script in use has changed"
end

---Saves the picture of the last frame drawn.
---@param path string a .png
function Dev.screenshot(path)
    if DevHost.app and DevHost.app.captureSave then DevHost.app:captureSave(path) end
    return path
end

---Ends the process.
---@param code integer|nil
function Dev.quit(code)
    DevHost.quitting = true
    Engine:exitWithCode(code or 0)
end

DevHost.Dev = Dev

-- The commands -----------------------------------------------------------------------------------------------

local function show(v)
    if rawtype(v) ~= "table" then return tostring(v) end
    local ok, text = pcall(Inspect, v, { depth = 3 })
    return ok and text or tostring(v)
end

---@param command DevCommand
---@param ok boolean
---@param err string|nil
function DevHost:finish(command, ok, err)
    local seconds = Engine:getTime() - command.startedAt
    local lines = command.lines
    if err then lines[#lines + 1] = err end
    lines[#lines + 1] = format("-- %s %.3f s", ok and "ok" or "error", seconds)
    local path = self.dir .. command.name .. ".out"
    local file, openErr = io.open(path .. ".tmp", "wb")
    if file then
        file:write(table.concat(lines, "\n"), "\n")
        file:close()
        os.remove(path)
        os.rename(path .. ".tmp", path)
    else
        Log.Warn("DEV cannot write %s: %s", path, tostring(openErr))
    end
    Log.Info("DEV done name=%s ok=%s seconds=%.3f out=%s", command.name, tostring(ok), seconds, path)
end

---Takes the folder's new files, in the order of their names.
function DevHost:takeCommands()
    for _, name in ipairs((io.listdirex(self.dir))) do
        local bare = name:match("^([%w_][%w_%-%.]*)%.lua$")
        local text = bare and SourceRecord.read(self.dir .. name)
        if text then
            os.remove(self.dir .. name)
            local command = { name = bare, lines = {}, startedAt = Engine:getTime() }
            local chunk, err = SourceRecord.compile(text, name)
            if chunk then
                local function say(...)
                    local parts = {}
                    for i = 1, select("#", ...) do parts[i] = show((select(i, ...))) end
                    command.lines[#command.lines + 1] = table.concat(parts, "\t")
                end
                setfenv(chunk, setmetatable({ Dev = Dev, print = say }, { __index = _G }))
                command.co = coroutine.create(function()
                    local values = { n = 0 }
                    local function keep(...) values = { n = select("#", ...), ... } end
                    keep(chunk())
                    for i = 1, values.n do say(values[i]) end
                end)
                self.commands[#self.commands + 1] = command
            else
                self:finish(command, false, err)
            end
        end
    end
end

---Goes on with a command as far as it gets in this frame.
---@param command DevCommand
---@return boolean done
function DevHost:goOn(command)
    while true do
        local value, more
        if command.wake then
            local ok, ready
            ok, ready, value, more = pcall(command.wake)
            if not ok then
                self:finish(command, false, tostring(ready))
                return true
            end
            if not ready then return false end
        end
        local ok, wake = coroutine.resume(command.co, value, more)
        if not ok then
            self:finish(command, false, debug.traceback(command.co, tostring(wake)))
            return true
        elseif coroutine.status(command.co) == "dead" then
            self:finish(command, true)
            return true
        end
        -- What it waits for. A yield of the game's own code (a frame's budget is spent) waits for the next frame.
        command.wake = rawtype(wake) == "function" and wake or nil
        if not command.wake then return false end
    end
end

function DevHost:runCommands()
    local going = {}
    for _, command in ipairs(self.commands) do
        if not self:goOn(command) then going[#going + 1] = command end
    end
    self.commands = going
end

---A frame: the app's, then the commands, then a change of apps.
function DevHost:frame()
    LuaReload:update()
    local run = self.run
    if self.app and run and not run.code then
        self.cutShort = true
        Core.Call(function()
            self.app:eventLoop()
            self.cutShort = false
        end)
        if not run.code and Engine:getTime() - run.startedAt > run.timeoutS then
            Log.Warn("DEV app name=%s ran out of its %g s", run.name, run.timeoutS)
            self:onExit(TIMED_OUT)
        end
    end
    local at = Engine:getTime()
    if at >= self.nextLook then
        self.nextLook = at + LOOK_S
        self:takeCommands()
    end
    self:runCommands()
    if self.quitting then return end
    local request = self.request
    if not request and (not run or (run.code and at - run.endedAt > LINGER_S)) then
        request = { name = IDLE, env = {}, timeoutS = math.huge }
    end
    if request then
        self.request = nil
        local started = self:startApp(request)
        started.waited = request.waited
        request.run = started
    end
end

return DevHost

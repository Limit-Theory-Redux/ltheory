-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Engine
---@field Abort fun()
---@field GetBits fun(): integer
---@field ConsoleColor fun(): boolean
---@field PushContext fun(text: string)
---@field PopContext fun()
---@field SetCrashFact fun(key: string, value: string)
---@field WriteCrashReport fun(message: string, luaTrace: string): string
---@field GpuLost fun(): boolean
---@field GpuProblem fun(): string
---@field GetVersion fun(): string
---@field Terminate fun()
---@field Update fun()
Engine = {}

---@return Window
function Engine:window() end

---@return Input
function Engine:input() end

---@return EventBus
function Engine:eventBus() end

---@return TaskQueue
function Engine:taskQueue() end

---@return HmGui
function Engine:hmGui() end

---@return Renderer
function Engine:renderer() end

function Engine.Abort() end

---@return integer
function Engine.GetBits() end

-- Return time passed since engine start.
---@return number
function Engine:getTime() end

-- Whether this run has no window and no GPU (`--headless`): drawing
-- is dropped, and the game may skip it.
---@return boolean
function Engine:isHeadless() end

-- Whether the console log is in colour (ANSI codes in a message show).
---@return boolean
function Engine.ConsoleColor() end

-- Something in progress, for a crash report ("generating station X"),
-- until `pop_context`.
---@param text string
function Engine.PushContext(text) end

-- The last `push_context` is done.
function Engine.PopContext() end

-- A fact for a crash report (`scenario`, `seed` ...); "" removes it.
---@param key string
---@param value string
function Engine.SetCrashFact(key, value) end

-- Write the crash report (once a run) for `message`, with the Lua
-- traceback `lua_trace`; its path, or "" if it could not be written.
---@param message string
---@param luaTrace string
---@return string
function Engine.WriteCrashReport(message, luaTrace) end

-- Whether the GPU device was lost: nothing drawn reaches the screen
-- any more, and only a restart brings it back.
---@return boolean
function Engine.GpuLost() end

-- What went wrong with the GPU this run (the device lost, the first
-- error it reported), or "" when nothing did.
---@return string
function Engine.GpuProblem() end

---@return string
function Engine.GetVersion() end

function Engine:exit() end

function Engine.Terminate() end

function Engine.Update() end

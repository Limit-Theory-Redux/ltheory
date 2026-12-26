-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Engine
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

-- Draws at most `fps` frames a second from now on, waiting out the rest of each; 0 lifts the cap.
---@param fps number
function Engine:setMaxFps(fps) end

-- The lowest rate of at least `least` frames a second that the window's screen shows evenly (72 of 144 Hz for
-- 60), or the screen's own when that is lower.
---@param least number
---@return number
function Engine:getEvenFps(least) end

---@return string
function Engine.GetVersion() end

-- Ends the run with the success exit code (0).
function Engine:exit() end

-- Ends the run with `code` as the process exit code. No frame Lua runs
-- after the request; `AppClose` still does. The first non-zero code wins.
---@param code integer
function Engine:exitWithCode(code) end

function Engine.Terminate() end

function Engine.Update() end

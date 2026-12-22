--[[----------------------------------------------------------------------------
                  Message logging functions.
----------------------------------------------------------------------------]]
--
---@class (exact) Log
---@field traceOn boolean
---@field debugOn boolean
---@field Trace fun(...)
---@field Debug fun(...)
---@field Info fun(...)
---@field Warn fun(...)
---@field Error fun(...)
local Log = {}

-- The engine logs info and up unless RUST_LOG asks for more (logging.rs).
-- Below that, Log.Debug and Log.Trace return before formatting their message
-- or crossing into the engine.
local filter = (os.getenv("RUST_LOG") or ""):lower()
Log.traceOn = filter:find("trace", 1, true) ~= nil
Log.debugOn = Log.traceOn or filter:find("debug", 1, true) ~= nil

-- Lowlevel tracing information
function Log.Trace(...)
    if not Log.traceOn then return end
    Logger.Trace(format("[lua] %s", format(...)))
end

-- General information
function Log.Debug(...)
    if not Log.debugOn then return end
    Logger.Debug(format("[lua] %s", format(...)))
end

-- General information
function Log.Info(...)
    Logger.Info(format("[lua] %s", format(...)))
end

-- Recoverable issue
function Log.Warn(...)
    Logger.Warn(format("[lua] %s", format(...)))
end

-- Hard error (non-recoverable)
function Log.Error(...)
    local pre = '\x1B[43m \x1B[0m \x1B[33;1mError: '
    local app = '\x1B[0m'
    local msg = format(...)

    Logger.Error(format("[lua] %s", msg))

    error(pre .. msg .. app)
end

return Log

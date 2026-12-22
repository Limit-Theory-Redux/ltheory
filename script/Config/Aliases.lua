-- Function aliases
insert = table.insert
remove = table.remove
format = string.format
join = table.concat

-- Slightly more indepth function aliases. Including Debug Functions for Trace.
--- Log a formatted message at Info level.
---@generic T
---@param ... T
function printf(...) Log.Info(...) end

--- Print the current stack traceback.
function trace() print(debug.traceback()) end

--- Log the caller's source file and function name at Debug level.
function traceFn()
    local info = debug.getinfo(2, 'nS')
    local file = info.short_src:match('[\\/]([^\\/%.]*)%.')
    Log.Debug('%s.%s', file, info.name)
end

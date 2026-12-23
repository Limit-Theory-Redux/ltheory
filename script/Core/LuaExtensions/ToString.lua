--[[----------------------------------------------------------------------------
  Provides a more-detailed tostring function that automatically retrieves debug
  information for function objects and converts C strings. Note that since
  tostring() is used for print(), using this function to globally replace the
  default tostring will also replace the default print behavior.
----------------------------------------------------------------------------]]

_tostring = tostring
local rawtype = rawtype or type -- the built-in: this file loads before TypeEx
-- JIT note: numbers and strings (track keys, log arguments) return through the built-in first, which LuaJIT
-- compiles. `debug.getinfo` and `ffi.string` don't compile, so the branches that use them stay off hot paths.
--- Convert a value to a string, with debug info for functions and C string conversion for cdata.
---@generic T
---@param x T
---@return string
function tostring(x)
    local raw = rawtype(x)
    if raw == 'number' or raw == 'string' then
        return _tostring(x)
    end
    ---@type string|nil
    local result
    if raw == 'function' then
        local info = debug.getinfo(x --[[@as fun(...: unknown): unknown]])
        if info.what == 'Lua' then
            if info.linedefined == -1 then
                result = format('[Lua function @ %p %s]', x, info.short_src)
            else
                result = format('[Lua function @ %p -- %s:%d]', x, info.short_src, info.linedefined)
            end
        else
            result = format('[C function @ %p]', x)
        end
    elseif raw == 'cdata' then
        if x == nil then
            result = '(nullptr)'
        else
            if ffi.istype('char const*', x) then
                result = format('"%s"', ffi.string(x))
            end
        end
    end
    return result or _tostring(x)
end

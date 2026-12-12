rawtype = type

-- `type` names a Class instance by its class (the metatable's `__type`); every other value by its raw type.
--
-- JIT note: only tables carry `__type`, so only they are asked for a metatable. LuaJIT can't compile
-- `getmetatable` on cdata (FFI values such as Vec3f), and a trace that aborts here often enough gets this
-- function blacklisted. Every trace that calls a blacklisted function aborts too, and nearly all game code
-- calls `type` or `tostring`. Keep this function trace-friendly.
type = function(value)
    local raw = rawtype(value)
    if raw == "table" then
        local mt = getmetatable(value)
        if mt and mt.__type then
            return mt.__type
        end
    end
    return raw
end

-- Finds everything that holds a function of the scripts being reloaded: a class, an `EventBus` callback,
-- a table of handlers, another file's local. It walks all tables and functions the Lua state reaches, once
-- per reload; `Core/Reload/Merge.lua` then puts the new functions in the places found. The set of tables and
-- functions it has seen also tells the live game's objects from those a run of the new text has made.

local rawtype = rawtype or type
local getinfo, getupvalue, upvalueid = debug.getinfo, debug.getupvalue, debug.upvalueid

-- Where the reloader's own files are.
local RELOADER = "script/Core/Reload/"

-- Levels of a suspended coroutine's stack looked at.
local MAX_LEVELS = 64

---A place that holds a function: a table's value (`key`), a table's key (`isKey`), a function's upvalue (`index`).
---@class FunctionHolder
---@field owner table|function
---@field key any
---@field index integer|nil
---@field isKey boolean|nil

---@class HolderWalkResult
---@field seen table<any, true> Every table and function reached
---@field own table<function, string> The functions of the walked-for scripts, by the path of theirs
---@field ownOf table<string, function[]> The same, by path
---@field holders table<function, FunctionHolder[]>
---@field running table<string, integer> Suspended coroutines that are inside a function of a script, by path
---@field tables integer
---@field functions integer
---@field upvalueTables table<table, true> The tables that are in a local of a script's function
---@field counters { f: function, index: integer }[] The locals of the scripts' functions that hold a number

local HolderWalk = {}

---@param paths table<string, any> The scripts whose functions are looked for: a key per path
---@param ignore table[] Tables left out, with what only they reach
---@return HolderWalkResult
function HolderWalk.run(paths, ignore)
    local seen, own, holders, running = {}, {}, {}, {}
    local upvalueTables, counters, counted, ownOf = {}, {}, {}, {}
    local reloaders = {} -- the reloader's own functions: what they hold is no part of the game
    local stack, top = {}, 0
    local tables, functions = 0, 0
    for _, t in ipairs(ignore) do seen[t] = true end

    local function push(v)
        if not seen[v] then
            seen[v] = true
            top = top + 1
            stack[top] = v
            if rawtype(v) == "function" then
                functions = functions + 1
                local source = getinfo(v, "S").source
                local path = source:sub(1, 1) == "@" and source:sub(2)
                if path and path:find(RELOADER, 1, true) then reloaders[v] = true end
                if path and paths[path] then
                    own[v] = path
                    local list = ownOf[path]
                    if not list then
                        list = {}
                        ownOf[path] = list
                    end
                    list[#list + 1] = v
                end
            end
        end
    end

    local function hold(fn, holder)
        local list = holders[fn]
        if not list then
            list = {}
            holders[fn] = list
        end
        list[#list + 1] = holder
    end

    local function walkTable(t)
        tables = tables + 1
        for k, v in next, t do
            local tk, tv = rawtype(k), rawtype(v)
            if tv == "table" or tv == "thread" then
                push(v)
            elseif tv == "function" then
                push(v)
                if own[v] then hold(v, { owner = t, key = k }) end
            end
            if tk == "table" or tk == "thread" then
                push(k)
            elseif tk == "function" then
                push(k)
                if own[k] then hold(k, { owner = t, isKey = true }) end
            end
        end
        local mt = debug.getmetatable(t)
        if mt then push(mt) end
    end

    local function walkFunction(f)
        local i = 1
        while true do
            local name, v = getupvalue(f, i)
            if not name then return end
            local tv = rawtype(v)
            if tv == "table" or tv == "thread" then
                push(v)
                if tv == "table" and not reloaders[f] then upvalueTables[v] = true end
            elseif tv == "function" then
                push(v)
                if own[v] then hold(v, { owner = f, index = i }) end
            elseif tv == "number" and name ~= "" and not reloaders[f] then
                local id = upvalueid(f, i)
                if not counted[id] then
                    counted[id] = true
                    counters[#counters + 1] = { f = f, index = i }
                end
            end
            i = i + 1
        end
    end

    -- A suspended coroutine finishes with the code it started with: its functions are only counted.
    local function walkThread(co)
        if co == coroutine.running() or coroutine.status(co) ~= "suspended" then return end
        local met = {}
        for level = 0, MAX_LEVELS do
            local info = getinfo(co, level, "S")
            if not info then return end
            local path = info.source:sub(2)
            if paths[path] and not met[path] then
                met[path] = true
                running[path] = (running[path] or 0) + 1
            end
            for i = 1, 200 do
                local name, v = debug.getlocal(co, level, i)
                if not name then break end
                local tv = rawtype(v)
                if tv == "table" or tv == "function" then push(v) end
            end
        end
    end

    push(debug.getregistry())
    push(_G)
    push(package.loaded)
    while top > 0 do
        local v = stack[top]
        stack[top] = nil
        top = top - 1
        local kind = rawtype(v)
        if kind == "table" then
            walkTable(v)
        elseif kind == "function" then
            walkFunction(v)
        else
            walkThread(v)
        end
    end
    -- What belongs to the caller, or is of the walk itself, is no part of the live game.
    for _, t in ipairs(ignore) do
        seen[t] = nil
        upvalueTables[t] = nil
    end
    return {
        seen = seen, own = own, holders = holders, running = running, tables = tables, functions = functions,
        upvalueTables = upvalueTables, counters = counters, ownOf = ownOf,
    }
end

return HolderWalk

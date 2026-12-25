-- Runs a script's text apart from the live game, for the reloader: the chunk runs as `require` would run it,
-- but what it makes and writes stays out of the game. `Core/Reload/Merge.lua` compares two such runs, of the
-- text a file had and of the text it has now.
--
-- While the chunk runs:
--   * its global assignments go to a table of their own (`globals`);
--   * for a config, enum or type file, `Config` and `Enums` are copies, so what it sets there is seen;
--   * writes to tables of other modules (a registry's list, a class a script adds methods to) are noted
--     and taken back (`writes`), and so are the numbers other files count with;
--   * a class of the file that is made without arguments is a placeholder (`placeholders`): the live
--     system made of it already exists, and a constructor would subscribe and register a second one;
--   * `EventBus` and `TaskQueue` take nothing: subscriptions are noted (`subscriptions`).
--
-- Some files don't run that way (`MODES`): a registry refuses what the file has registered before, or the file
-- goes on to use the object it has made. Then what other modules hold of the file is hidden from it, and its
-- objects are made by their constructors.

local SourceRecord = require("Core.Reload.SourceRecord")

local rawtype = rawtype or type

-- Entries up to which a module's own tables are looked at for writes.
local MAX_WATCHED = 5000

---@class Subscription
---@field event integer
---@field context table|nil
---@field callback function

---@class Evaluation
---@field value any What the chunk returned
---@field globals table<string, any> Global assignments
---@field writes table<table, table<any, any>> By table: the new value by key (`Evaluate.REMOVED` for a key taken out)
---@field classes table<table, table> The file's classes: { name, new, ctor, base }
---@field placeholders table<table, table> Object -> class
---@field subscriptions Subscription[]
---@field definitions table<table, table> By registry (a module with `_definitions`): what the file defines
---@field copies table<table, table> Copy -> the live table it was made of
---@field config table|nil The copy of `Config` the chunk worked on
---@field enums table|nil The copy of `Enums` the chunk worked on
---@field hidden table<table, table<any, true>> What was hidden from it, by table
---@field types string[] What it declared with `ffi.cdef`
---@field chunk function

---@class EvaluationMode
---@field hide boolean|nil What other modules hold of the file is hidden from it
---@field construct boolean|nil Its objects are made by their constructors, not placeholders

local Evaluate = {
    REMOVED = setmetatable({}, { __tostring = function() return "removed" end }),
    ---@type table<any, any> What stood in for a global during a run -> the global, for a script that kept it in
    -- a local; emptied after each batch
    standIns = {},
    ---@type EvaluationMode[] In the order they are tried
    MODES = { {}, { hide = true }, { construct = true }, { hide = true, construct = true } },
    ---@type HolderWalkResult|nil What the live game holds, of this batch
    walk = nil,
    -- The tables looked at for writes, as they are; made again after the game has changed.
    watched = nil,
}

-- How deep, and at how many entries, a definition is searched for functions of its file.
local DEFINITION_DEPTH, DEFINITION_ENTRIES = 4, 200

---A copy of plain nested tables; everything else is shared.
---@param value any
---@param copies table<table, table> copy -> original, filled in
---@param made table<table, table>|nil original -> copy
local function copyTables(value, copies, made)
    if rawtype(value) ~= "table" then return value end
    made = made or {}
    if made[value] then return made[value] end
    local copy = {}
    made[value], copies[copy] = copy, value
    for k, v in next, value do rawset(copy, k, copyTables(v, copies, made)) end
    return setmetatable(copy, debug.getmetatable(value))
end

---@param t table
---@return table|nil copy Nil for a table with too many entries
local function shallow(t)
    local copy, n = {}, 0
    for k, v in next, t do
        n = n + 1
        if n > MAX_WATCHED then return nil end
        copy[k] = v
    end
    return copy
end

---The tables of loaded modules, the tables in them and those in the scripts' locals, as they are now.
---@return table<table, table>
local function watchModules()
    local watched = {}
    local function watch(t)
        if watched[t] == nil then watched[t] = shallow(t) or false end
        return watched[t]
    end
    watch(_G)
    for name, value in next, package.loaded do
        if rawtype(value) == "table" and value ~= _G and value ~= package.loaded
            and not name:find("^Core%.Reload%.") then
            local copy = watch(value)
            for _, inner in next, copy or {} do
                if rawtype(inner) == "table" and inner ~= package.loaded then watch(inner) end
            end
        end
    end
    for t in next, Evaluate.walk and Evaluate.walk.upvalueTables or {} do
        if t ~= package.loaded and not Evaluate.standIns[t] then watch(t) end
    end
    return watched
end

---Takes out of the watched tables what the file has registered there: entries by name with functions of the file,
---or whose id is their name and in the file's text.
---@param watched table<table, table>
---@param path string
---@return { t: table, k: any, v: any }[] hidden
local function hide(watched, path)
    local text = SourceRecord.byPath[path].text
    local own = Evaluate.walk.own
    local budget
    local function isOf(v, depth)
        for _, inner in next, v do
            budget = budget - 1
            if budget < 0 then return false end
            if rawtype(inner) == "function" then
                if own[inner] == path then return true end
            elseif rawtype(inner) == "table" and depth > 1 and isOf(inner, depth - 1) then
                return true
            end
        end
        return false
    end
    local hidden = {}
    for t, before in next, watched do
        if before and t ~= _G then
            for k, v in next, before do
                budget = DEFINITION_ENTRIES
                if rawtype(k) == "string" and rawtype(v) == "table" and debug.getmetatable(v) == nil
                    and (rawget(v, "id") == k and text:find('"' .. k .. '"', 1, true)
                        -- A registry in its own right is looked at by itself.
                        or isOf(v, watched[v] and 1 or DEFINITION_DEPTH)) then
                    hidden[#hidden + 1] = { t = t, k = k, v = v }
                end
            end
        end
    end
    for _, h in ipairs(hidden) do
        rawset(h.t, h.k, nil)
        watched[h.t][h.k] = nil
    end
    return hidden
end

---The numbers the scripts' functions count with, as they are now.
---@return number[]
local function readCounters()
    local values = {}
    for n, counter in ipairs(Evaluate.walk and Evaluate.walk.counters or {}) do
        local _, v = debug.getupvalue(counter.f, counter.index)
        values[n] = v
    end
    return values
end

---@param values number[]
local function restoreCounters(values)
    for n, counter in ipairs(Evaluate.walk and Evaluate.walk.counters or {}) do
        local _, v = debug.getupvalue(counter.f, counter.index)
        if v ~= values[n] then debug.setupvalue(counter.f, counter.index, values[n]) end
    end
end

---Takes over what a merge has written, for the next file of the batch.
function Evaluate.refresh()
    for t, before in next, Evaluate.watched or {} do
        if before then
            for k, v in next, t do
                if not rawequal(before[k], v) then before[k] = v end
            end
            for k in next, before do
                if rawget(t, k) == nil then before[k] = nil end
            end
        end
    end
end

---What was written to the watched tables since, taken back.
---@param watched table<table, table>
---@return table<table, table<any, any>>
local function takeBack(watched)
    local writes = {}
    for t, before in next, watched do
        if before then
            local changed
            for k, v in next, t do
                if not rawequal(before[k], v) then
                    changed = changed or {}
                    changed[k] = v
                end
            end
            for k in next, before do
                if rawget(t, k) == nil then
                    changed = changed or {}
                    changed[k] = Evaluate.REMOVED
                end
            end
            if changed then
                for k in next, changed do rawset(t, k, before[k]) end
                writes[t] = changed
            end
        end
    end
    return writes
end

---Stands in for an engine object: the methods in `own` are answered here, the rest by the object.
local function standIn(object, own)
    return setmetatable({}, {
        __index = function(_, name)
            return own[name] or function(_, ...) return object[name](object, ...) end
        end,
    })
end

local function nothing() end

---Runs `body` with the game's globals replaced as the header says.
---@param result Evaluation
---@param body function
---@param mode EvaluationMode
---@param path string
---@return boolean ok
---@return any valueOrError
local function apart(result, body, mode, path)
    local real = {
        Class = Class, Subclass = Subclass, require = require,
        EventBus = rawget(_G, "EventBus"), TaskQueue = rawget(_G, "TaskQueue"),
    }
    local logged = { Info = Log.Info, Debug = Log.Debug, Warn = Log.Warn }
    -- Inside a constructor of a class of the file, other objects are made as always.
    local depth = 0

    local function own(cls, name, ctor, base)
        local new = cls.new
        local function makeOrStandIn(...)
            if depth == 0 and select("#", ...) == 0 then
                local object
                if mode.construct then
                    depth = 1
                    object = new()
                    depth = 0
                else
                    object = setmetatable({}, cls)
                end
                result.placeholders[object] = cls
                return object
            end
            depth = depth + 1
            local object = new(...)
            depth = depth - 1
            return object
        end
        cls.new = makeOrStandIn
        result.classes[cls] = { name = name, new = new, standIn = makeOrStandIn, ctor = ctor, base = base }
        return cls
    end

    local stand = {
        Class = function(name, ctor) return own(real.Class(name, ctor), name, ctor) end,
        Subclass = function(name, base, ctor) return own(real.Subclass(name, base, ctor), name, ctor, base) end,
    }
    if real.EventBus ~= nil then
        stand.EventBus = standIn(real.EventBus, {
            subscribe = function(_, event, context, callback)
                assert(callback ~= nil, "EventBus:subscribe: callback is nil for event " .. tostring(event))
                local list = result.subscriptions
                list[#list + 1] = { event = event, context = context, callback = callback }
                return -#list
            end,
            unsubscribe = nothing, register = nothing, unregister = nothing, send = nothing, dispatch = nothing,
            setTimeScale = nothing,
        })
    end
    if real.TaskQueue ~= nil then
        stand.TaskQueue = standIn(real.TaskQueue, {
            startWorker = function(_, name) return WorkerId[name] end,
            stopWorker = nothing, stopAllWorkers = nothing, sendTask = nothing,
        })
    end

    -- The registries of definitions look empty to `new`, so that a definition of this file is made again;
    -- `get` and `has` still find the others.
    local registries = {}
    for _, value in next, package.loaded do
        local live = rawtype(value) == "table" and rawget(value, "_definitions")
        if rawtype(live) == "table" and not registries[value] then
            local fresh = {}
            registries[value] = {
                fresh = fresh, live = live, order = rawget(value, "_order"),
                get = rawget(value, "get"), has = rawget(value, "has"),
            }
        end
    end

    -- The file's C types are there already.
    local cdef = ffi.cdef
    local function declare(text, ...)
        result.types[#result.types + 1] = text
        local ok, err = pcall(cdef, text, ...)
        if not ok and not tostring(err):find("attempt to redefine", 1, true) then error(err, 0) end
    end

    local function enter()
        ffi.cdef = declare
        for name, value in next, stand do rawset(_G, name, value) end
        Log.Info, Log.Debug, Log.Warn = nothing, nothing, nothing
        for registry, kept in next, registries do
            rawset(registry, "_definitions", kept.fresh)
            rawset(registry, "_order", {})
            rawset(registry, "get", function(_, id) return kept.fresh[id] or kept.live[id] end)
            if kept.has then
                rawset(registry, "has", function(_, id) return (kept.fresh[id] or kept.live[id]) ~= nil end)
            end
        end
    end
    local function leave()
        ffi.cdef = cdef
        for name in next, stand do rawset(_G, name, real[name]) end
        Log.Info, Log.Debug, Log.Warn = logged.Info, logged.Debug, logged.Warn
        for registry, kept in next, registries do
            rawset(registry, "_definitions", kept.live)
            rawset(registry, "_order", kept.order)
            rawset(registry, "get", kept.get)
            rawset(registry, "has", kept.has)
        end
    end

    local watched = Evaluate.watched or watchModules()
    Evaluate.watched = watched
    local counters = readCounters()
    local hidden = mode.hide and hide(watched, path) or {}
    -- A module loaded for the first time is loaded for real, outside all this; what it writes stays.
    stand.require = function(name)
        local loaded = package.loaded[name]
        if loaded ~= nil then return loaded end
        leave()
        local ok, value = pcall(real.require, name)
        for t in next, watched do watched[t] = shallow(t) or false end
        counters = readCounters()
        enter()
        if not ok then error(value, 0) end
        return value
    end

    for name, value in next, stand do Evaluate.standIns[value] = real[name] end
    Evaluate.standIns[declare] = cdef

    enter()
    local ok, value = xpcall(body, function(err)
        -- The frames of the script and what it called, without the reloader's own.
        return (debug.traceback(tostring(err), 2):gsub("\n%s*%[C%]: in function 'xpcall'.*", ""))
    end)
    leave()
    result.writes = takeBack(watched)
    restoreCounters(counters)
    for _, h in ipairs(hidden) do
        rawset(h.t, h.k, h.v)
        watched[h.t][h.k] = h.v
        result.hidden[h.t] = result.hidden[h.t] or {}
        result.hidden[h.t][h.k] = true
    end
    for registry, kept in next, registries do
        if next(kept.fresh) ~= nil then result.definitions[registry] = kept.fresh end
    end
    for cls, info in next, result.classes do
        if rawget(cls, "new") == info.standIn then cls.new = info.new end
    end
    return ok, value
end

---@return Evaluation
local function newResult()
    return {
        globals = {}, writes = {}, classes = {}, placeholders = {}, subscriptions = {}, definitions = {},
        copies = {}, types = {}, hidden = {},
    }
end

---Loads the modules a text requires at the start of a line that aren't loaded yet, for real.
---@param text string
function Evaluate.loadRequired(text)
    for line in text:gmatch("[^\n]+") do
        if line:find("^[%a_]") then
            for name in line:gmatch("require%s*%(?%s*[\"']([%w_%.%-/]+)[\"']") do
                if package.loaded[name] == nil then require(name) end
            end
        end
    end
end

---Runs a script's text.
---@param path string
---@param text string
---@param moduleName string|nil The name it is required by
---@param isolate boolean|table True: the chunk works on copies of `Config` and `Enums`; an evaluation: on its copies
---@param mode EvaluationMode|nil
---@return Evaluation|nil result
---@return string|nil err
function Evaluate.run(path, text, moduleName, isolate, mode)
    local chunk, err = SourceRecord.compile(text, path)
    if not chunk then return nil, err end

    local result = newResult()
    local env = {}
    if isolate == true then
        result.config, result.enums = copyTables(Config, result.copies), copyTables(Enums, result.copies)
    elseif isolate then
        result.config, result.enums, result.copies = isolate.config, isolate.enums, isolate.copies
    end
    env.Config, env.Enums = result.config, result.enums
    setmetatable(env, { __index = _G })
    setfenv(chunk, env)
    result.env, result.chunk, result.mode = env, chunk, mode or Evaluate.MODES[1]

    local ok, value = apart(result, function() return chunk(moduleName, path) end, result.mode, path)
    if not ok then return nil, value end
    result.value = value
    for name, v in next, env do
        if not rawequal(v, result.config) and not rawequal(v, result.enums) then result.globals[name] = v end
    end
    return result
end

---Runs the constructor of one of an evaluation's classes, apart from the game as well.
---@param evaluation Evaluation
---@param cls table
---@return table|nil object
---@return Subscription[]|string subscriptionsOrError
---@return table writes
function Evaluate.construct(evaluation, cls)
    local result = newResult()
    local ok, object = apart(result, function() return evaluation.classes[cls].new() end, Evaluate.MODES[1], "")
    if not ok then return nil, object, {} end
    return object, result.subscriptions, result.writes
end

return Evaluate

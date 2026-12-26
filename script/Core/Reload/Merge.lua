-- Puts a script's edit into the running game: a three-way merge of the live objects with what the script's old
-- text and its new text make (`Core/Reload/Evaluate.lua`). The three are walked side by side from the module's
-- value, its global assignments and its writes to other modules:
--
--   * a value the two texts agree on keeps its live state (a cache, a counter, a table filled since);
--   * a value they differ on takes the new text's;
--   * a function of the script is replaced by the new one, everywhere it is held (`HolderWalk`); the new
--     one gets the live values of the file's locals by the same two rules;
--   * a closure the running game has made (a view's `render`) is replaced by one of the new function that
--     shares its variables (`Prototypes`);
--   * tables, classes and systems stay the tables they are: what refers to them needs no change.
--
-- `Merge.plan` only looks and decides; `Merge.apply` writes. So an edit that can't be compared leaves the game
-- as it was.

local Evaluate   = require("Core.Reload.Evaluate")
local Prototypes = require("Core.Reload.Prototypes")

local rawtype = rawtype or type
local getupvalue, setupvalue, upvalueid = debug.getupvalue, debug.setupvalue, debug.upvalueid
local REMOVED = Evaluate.REMOVED

-- Methods a constructor sets its object up with: an edit of one is an edit of the constructor.
local SETUP_METHODS = { "^register", "^init", "^setup", "^__init" }

-- Where the reloader's own files are.
local RELOADER = "script/Core/Reload/"

local Merge = {}

---@param f function
---@return string path "" for a function that isn't a script's
---@return integer line
local function whereIs(f)
    local info = debug.getinfo(f, "S")
    return info.source:sub(1, 1) == "@" and info.source:sub(2) or "", info.linedefined
end

local codeOf = Prototypes.codeOf

---Whether two values of FFI types are the same, as far as a run can tell: plain values and structs by what
---they hold. Two engine objects (pointers) count as the same: each run makes its own.
local function sameCdata(a, b)
    local ta, tb = tostring(ffi.typeof(a)), tostring(ffi.typeof(b))
    if ta ~= tb then return false end
    if ta:find("%(") then return ffi.cast("void *", a) == ffi.cast("void *", b) end
    if ta:find("[%*&]") then return true end
    local size = ffi.sizeof(a)
    if not size or size == 0 or size ~= ffi.sizeof(b) then return size == ffi.sizeof(b) end
    if tonumber(a) then return a == b end
    return ffi.string(ffi.cast("const void *", a), size) == ffi.string(ffi.cast("const void *", b), size)
end

---Whether the old and the new text made the same value.
---@param a any
---@param b any
---@param visiting table|nil
---@return boolean
local function same(a, b, visiting)
    if rawequal(a, b) then return true end
    local kind = rawtype(a)
    if kind ~= rawtype(b) then return false end
    if kind == "number" then return a ~= a and b ~= b end
    if kind == "function" then
        local code = codeOf(a)
        return code ~= nil and code == codeOf(b)
    end
    if kind == "cdata" then
        local ok, equal = pcall(sameCdata, a, b)
        return ok and equal
    end
    if kind ~= "table" then return kind == "userdata" or kind == "thread" end

    visiting = visiting or {}
    if visiting[a] == b then return true end
    visiting[a] = b
    for k, v in next, a do
        if rawtype(k) ~= "table" and rawtype(k) ~= "function" and not same(v, rawget(b, k), visiting) then
            return false
        end
    end
    for k in next, b do
        if rawtype(k) ~= "table" and rawtype(k) ~= "function" and rawget(a, k) == nil then return false end
    end
    return true
end

---@class MergePlan
---@field path string
---@field changed string[] What takes the new text's value, for the log
---@field functions string[] The functions whose code changed
---@field notes string[] What can't be swapped
---@field makers Maker[] The changed functions whose objects exist and stay as they were made
---@field live table<table, table> A table the new text made -> the live one it stands for

---@class Maker A function whose own code changed after it made something the game still has
---@field name string
---@field f function

---Compares and decides.
---@param source ScriptSource
---@param old Evaluation Of the text the live code was made from
---@param new Evaluation Of the text to put in
---@param walk HolderWalkResult
---@return MergePlan
function Merge.plan(source, old, new, walk)
    local plan = {
        path = source.path, changed = {}, functions = {}, notes = {}, makers = {}, old = old, new = new, walk = walk,
        live = {}, -- new table -> live table
        liveFn = {}, -- new function of another file's code (a class's `new`) -> the live one, which stays
        newOf = {}, -- live function -> new function
        nameOf = {}, -- new function -> what the log calls it
        oldOf = {}, -- new object -> the old text's
        cells = {}, -- new local (upvalue id) -> { f, i, value }
        cellOf = {}, -- live local (upvalue id) -> { f, i } of the new one
        sets = {}, -- writes to live tables: { t, k, v }
        liveCells = {}, -- writes to live functions' upvalues: { f, i, v }
        metatables = {}, -- { t, mt }
        newTables = {}, newFns = {}, -- what the new text adds
        fresh = {}, -- placeholders without a live object
        registrations = {}, -- { registry, id, definition }
        additions = {}, removals = {}, -- { list, entry }
        subscriptions = {}, -- { object, old, new }
    }
    local queue, head, tail = {}, 1, 0
    local function enqueue(...)
        tail = tail + 1
        queue[tail] = { ... }
    end
    local keyed = {}
    -- What the old and the new text add to the end of other files' lists, by list.
    local appended = {}
    -- The new text's values that go into the game.
    local picked = {}
    local choose

    local function own(f) return whereIs(f) == source.path end

    local function note(...) plan.notes[#plan.notes + 1] = format(...) end

    local function change(label, old, new)
        local function show(v)
            local kind = rawtype(v)
            if kind == "string" then return format("%q", #v > 40 and v:sub(1, 37) .. "..." or v) end
            if kind == "number" or kind == "boolean" or kind == "nil" then return tostring(v) end
            return kind
        end
        plan.changed[#plan.changed + 1] = format("%s: %s -> %s", label, show(old), show(new))
    end

    local function pairTables(l, b, n, label)
        if plan.live[n] or rawequal(l, n) then return end
        plan.live[n], plan.oldOf[n] = l, b
        enqueue("table", l, b, n, label)
    end

    local function pairFunctions(l, b, n, label)
        plan.oldOf[n] = b
        if own(n) then
            if plan.newOf[l] then return n end
            plan.newOf[l], plan.nameOf[n] = n, label
            if codeOf(b) ~= codeOf(n) then plan.functions[#plan.functions + 1] = label end
            enqueue("function", l, b, n, label)
            return n
        end
        if not plan.liveFn[n] then
            plan.liveFn[n] = l
            enqueue("closure", l, b, n, label)
        end
        return l
    end

    ---The value a place is to have, of the live one and the two texts'.
    choose = function(l, b, n, label)
        if rawequal(b, n) then return l end
        -- A table of the configuration, merged with the config file itself.
        if new.follows and new.copies[n] then return new.copies[n] end
        local kl, kb, kn = rawtype(l), rawtype(b), rawtype(n)
        if kl == "table" and kb == "table" and kn == "table" then
            pairTables(l, b, n, label)
            return l
        end
        if kl == "function" and kb == "function" and kn == "function" then
            local pathL, lineL = whereIs(l)
            local pathB, lineB = whereIs(b)
            local pathN, lineN = whereIs(n)
            if pathN == source.path and pathB == source.path and pathL == source.path then
                return pairFunctions(l, b, n, label)
            end
            if pathL == pathB and lineL == lineB and pathB == pathN and lineB == lineN then
                return pairFunctions(l, b, n, label)
            end
            if pathB == source.path and pathL ~= source.path then
                if not same(b, n) then note("%s was replaced while running; the replacement stays", label) end
                return l
            end
        end
        if same(b, n) then return l end
        change(label, b, n)
        picked[#picked + 1] = n
        return n
    end

    local function set(t, k, l, v)
        if not rawequal(l, v) then plan.sets[#plan.sets + 1] = { t, k, v } end
    end

    local function mergeTables(l, b, n, label)
        local ml, mb, mn = debug.getmetatable(l), debug.getmetatable(b), debug.getmetatable(n)
        if mn and not rawequal(mb, mn) then
            if ml and mb then
                choose(ml, mb, mn, label)
            elseif not mb then
                plan.metatables[#plan.metatables + 1] = { l, mn }
            end
        end
        if new.placeholders[n] and not new.mode.construct then return end
        for k, v in next, n do
            local kind = rawtype(k)
            if (kind == "table" or kind == "function") and rawget(b, k) == nil then
                keyed[#keyed + 1] = { l, b, k, v, label }
            else
                local lv = rawget(l, k)
                local name = kind == "number" and label .. "[" .. k .. "]" or label .. "." .. tostring(k)
                set(l, k, lv, choose(lv, rawget(b, k), v, name))
            end
        end
        for k, v in next, b do
            local kind = rawtype(k)
            if rawget(n, k) == nil and kind ~= "table" and kind ~= "function" and rawget(l, k) ~= nil then
                change(label .. "." .. tostring(k), v, nil)
                plan.sets[#plan.sets + 1] = { l, k, nil }
            end
        end
    end

    ---A function's upvalue by name; `nth` tells two of one name apart.
    local function findUpvalue(f, name, nth)
        local i, met = 1, 0
        while true do
            local n, v = getupvalue(f, i)
            if not n then return nil end
            if n == name then
                met = met + 1
                if met == nth then return i, v end
            end
            i = i + 1
        end
    end

    local function takeCell(n, i, value, l, li)
        plan.cells[upvalueid(n, i)] = { n, i, value }
        if l then plan.cellOf[upvalueid(l, li)] = { n, i } end
    end

    local function mergeFunctions(l, b, n)
        local met, i = {}, 1
        while true do
            local name, v = getupvalue(n, i)
            if not name then return end
            met[name] = (met[name] or 0) + 1
            if not plan.cells[upvalueid(n, i)] then
                local li, lv = findUpvalue(l, name, met[name])
                local bi, bv = findUpvalue(b, name, met[name])
                if li and bi then takeCell(n, i, choose(lv, bv, v, name), l, li) end
            end
            i = i + 1
        end
    end

    -- A closure of another file's code (`Class`'s constructor, a view's `addContent`): the live one stays and
    -- gets the changed upvalues.
    local function mergeClosures(l, b, n, label)
        local i = 1
        while true do
            local name, v = getupvalue(n, i)
            if not name then return end
            local _, lv = getupvalue(l, i)
            local _, bv = getupvalue(b, i)
            local chosen = choose(lv, bv, v, name == "ctor" and label:gsub("%.new$", "") .. " constructor" or name)
            if not rawequal(chosen, lv) then plan.liveCells[#plan.liveCells + 1] = { l, i, chosen } end
            i = i + 1
        end
    end

    local function drain()
        while queue[head] do
            local kind, l, b, n, label = unpack(queue[head], 1, 5)
            queue[head] = nil
            head = head + 1
            if kind == "table" then
                mergeTables(l, b, n, label)
            elseif kind == "function" then
                mergeFunctions(l, b, n)
            else
                mergeClosures(l, b, n, label)
            end
            if not queue[head] then
                -- Entries whose key is an object the text makes (a class): found once the key's live one is known.
                local rest = keyed
                keyed = {}
                for _, entry in ipairs(rest) do
                    local t, tb, k, v, name = unpack(entry, 1, 5)
                    local lk, bk = plan.live[k] or plan.liveFn[k] or k, plan.oldOf[k]
                    local lv = rawget(t, lk)
                    if lv == nil and rawtype(k) == "function" then
                        for liveKey, newKey in next, plan.newOf do
                            if newKey == k then lv = rawget(t, liveKey) end
                        end
                    end
                    -- What a run has only kept in a cache by its own object is of no use to the game.
                    local mt = debug.getmetatable(t)
                    local mode = rawequal(lk, k) and mt and rawget(mt, "__mode")
                    if not (rawtype(mode) == "string" and mode:find("k", 1, true)) then
                        local chosen = choose(lv, bk ~= nil and rawget(tb, bk) or nil, v,
                            name .. "[" .. tostring(k) .. "]")
                        set(t, lk, rawget(t, lk), chosen)
                    end
                end
            end
        end
    end

    -- The places the walk starts at.
    local roots = {}
    for name in next, source.modules do
        local l = package.loaded[name]
        if l ~= nil then
            local b, n = old.value, new.value
            if b == nil then b = true end
            if n == nil then n = true end
            roots[#roots + 1] = n
            set(package.loaded, name, l, choose(l, b, n, name:match("([^%.]+)$")))
        end
    end
    if new.config and not new.follows then
        for _, name in ipairs({ "Config", "Enums" }) do
            local key = name:lower()
            pairTables(_G[name], old[key], new[key], name)
            roots[#roots + 1] = new[key]
        end
    end
    local function mergeKey(t, k, b, n, label)
        local l = rawget(t, k)
        roots[#roots + 1] = n
        set(t, k, l, choose(l, b, n, label))
    end
    for name, v in next, new.globals do mergeKey(_G, name, old.globals[name], v, name) end
    for name in next, old.globals do
        if new.globals[name] == nil then note("the global '%s' the file no longer sets stays until a restart", name) end
    end
    local function written(writes, t, k)
        local v = writes[t] and writes[t][k]
        if v == nil then return rawget(t, k) end
        if v == REMOVED then return nil end
        return v
    end
    local function mergeWrites(oldWrites, newWrites, label)
        for t, keys in next, newWrites do
            for k in next, keys do
                local b, n = written(oldWrites, t, k), written(newWrites, t, k)
                if rawtype(k) == "number" and rawget(t, k) == nil then
                    -- An addition to the end of another module's list: the live one is somewhere in it.
                    roots[#roots + 1] = n
                    appended[t] = appended[t] or { old = oldWrites[t] or {}, new = newWrites[t] }
                elseif (rawtype(k) == "table" or rawtype(k) == "function") and not walk.seen[k] then
                    -- An entry by an object the text makes: found once the object's live one is known.
                    keyed[#keyed + 1] = { t, oldWrites[t] or {}, k, n, label .. "entry" }
                    roots[#roots + 1] = n
                else
                    mergeKey(t, k, b, n, label .. tostring(k))
                end
            end
        end
        for t, keys in next, oldWrites do
            for k, v in next, keys do
                if not (newWrites[t] and newWrites[t][k] ~= nil) and v ~= REMOVED and rawget(t, k) ~= nil
                    and (not walk.upvalueTables[t] or old.hidden[t] and old.hidden[t][k]) then
                    -- The old text wrote it and the new one doesn't: gone, unless the module has it anyway.
                    change(label .. tostring(k), v, nil)
                    plan.sets[#plan.sets + 1] = { t, k, nil }
                end
            end
        end
    end
    mergeWrites(old.writes, new.writes, "")
    for registry, definitions in next, new.definitions do
        local before = old.definitions[registry] or {}
        for id, definition in next, definitions do
            local l = registry._definitions[id]
            roots[#roots + 1] = definition
            if l ~= nil and before[id] ~= nil then
                choose(l, before[id], definition, "definition " .. tostring(id))
            elseif l == nil then
                plan.registrations[#plan.registrations + 1] = { registry, id, definition }
            end
        end
        for id in next, before do
            if definitions[id] == nil then note("definition %s is still registered until a restart", tostring(id)) end
        end
    end
    for _, s in ipairs(new.subscriptions) do roots[#roots + 1] = s.callback end
    drain()

    -- What only the new text has: tables and functions no live one stands for. Their insides may refer to
    -- objects that have a live one, and a new function may use a local that only another live function knows.
    local liveByName, oldByName
    local function index(functions)
        local byName = {}
        for f in next, functions do
            local i = 1
            while true do
                local name, v = getupvalue(f, i)
                if not name then break end
                local id = upvalueid(f, i)
                local entry = byName[name]
                if entry == nil then
                    byName[name] = { id = id, f = f, i = i, value = v }
                elseif entry and entry.id ~= id then
                    byName[name] = false -- two locals of one name: can't tell which is meant
                end
                i = i + 1
            end
        end
        return byName
    end

    ---Every table and function a run has made that `from` reaches.
    ---@param visitCell fun(f: function, i: integer, name: string, v: any)|nil
    local function reach(from, visit, visited)
        local stack = {}
        local function push(v)
            local kind = rawtype(v)
            if (kind == "table" or kind == "function") and not visited[v] and not walk.seen[v] then
                visited[v] = true
                -- Not into the reloader's own objects, which a stand-in leads to.
                if Evaluate.standIns[v] ~= nil or kind == "function" and whereIs(v):find(RELOADER, 1, true) then
                    return
                end
                stack[#stack + 1] = v
            end
        end
        for _, v in ipairs(from) do push(v) end
        while #stack > 0 do
            local v = table.remove(stack)
            visit(v)
            if rawtype(v) == "table" then
                for k, inner in next, v do
                    push(k)
                    push(inner)
                end
                push(debug.getmetatable(v))
            else
                local i = 1
                while true do
                    local name, inner = getupvalue(v, i)
                    if not name then break end
                    push(inner)
                    i = i + 1
                end
            end
        end
    end

    local function ownFunctionsOf(evaluation)
        local functions, from = {}, { evaluation.value, evaluation.globals }
        for _, keys in next, evaluation.writes do from[#from + 1] = keys end
        for _, definitions in next, evaluation.definitions do from[#from + 1] = definitions end
        for _, s in ipairs(evaluation.subscriptions) do from[#from + 1] = s.callback end
        reach(from, function(v)
            if rawtype(v) == "function" and own(v) then functions[v] = true end
        end, { [evaluation.env] = true })
        return functions
    end

    local adding = true
    local visited = { [new.env] = true }
    while adding do
        adding = false
        reach(roots, function(v)
            if rawtype(v) == "table" then
                if not plan.live[v] then plan.newTables[#plan.newTables + 1] = v end
                return
            end
            plan.newFns[#plan.newFns + 1] = v
            if not own(v) then return end
            local i = 1
            while true do
                local name, value = getupvalue(v, i)
                if not name then break end
                if not plan.cells[upvalueid(v, i)] then
                    if not liveByName then
                        local live = {}
                        for _, f in ipairs(walk.ownOf[source.path] or {}) do live[f] = true end
                        liveByName, oldByName = index(live), index(ownFunctionsOf(old))
                    end
                    local l, b = liveByName[name], oldByName[name]
                    if l and b then
                        takeCell(v, i, choose(l.value, b.value, value, name), l.f, l.i)
                        adding = true
                    end
                end
                i = i + 1
            end
        end, visited)
        drain()
    end

    ---What the file adds to the end of another file's list: the live list has the old text's, at any place.
    ---@param t table
    ---@param writes { old: table<any, any>, new: table<any, any> }
    local function mergeAdditions(t, writes)
        local function additions(of)
            local keys, list = {}, {}
            for k in next, of do
                if rawtype(k) == "number" and rawget(t, k) == nil then keys[#keys + 1] = k end
            end
            table.sort(keys)
            for i, k in ipairs(keys) do list[i] = of[k] end
            return list
        end
        local gone, added = additions(writes.old), {}
        for _, n in ipairs(additions(writes.new)) do
            local match
            for i, b in ipairs(gone) do
                if not match and (plan.oldOf[n] == b or same(b, n)) then match = i end
            end
            if match then table.remove(gone, match) else added[#added + 1] = n end
        end
        local left = {}
        for _, b in ipairs(gone) do
            local at
            for i, l in ipairs(t) do
                if rawequal(l, b) then at = at == nil and i end
            end
            if at then
                plan.removals[#plan.removals + 1] = { t, b }
                change("a list", b, nil)
            else
                left[#left + 1] = b
            end
        end
        if #left > 0 then
            note("%d of its entries in another file's list changed or went; they need a restart", #left)
            return
        end
        for _, n in ipairs(added) do
            plan.additions[#plan.additions + 1] = { t, n }
            picked[#picked + 1] = n
            change("a list", nil, n)
        end
    end

    -- Systems made at load, and classes, whose constructor changed.
    local function setupCode(cls, info)
        local parts = { info.ctor and codeOf(info.ctor) or "" }
        local names = {}
        for name, f in next, cls do
            if rawtype(name) == "string" and rawtype(f) == "function" then
                for _, pattern in ipairs(SETUP_METHODS) do
                    if name:find(pattern) then
                        names[#names + 1] = name
                        break
                    end
                end
            end
        end
        table.sort(names)
        for _, name in ipairs(names) do
            local f = cls[name]
            parts[#parts + 1] = name .. (own(f) and codeOf(f) or "")
        end
        return table.concat(parts, "\0")
    end
    local single = {}
    for object, cls in next, new.placeholders do
        if plan.live[object] then single[cls] = object end
    end
    for cls, info in next, new.classes do
        local before = plan.oldOf[cls]
        if before and old.classes[before] and setupCode(before, old.classes[before]) ~= setupCode(cls, info) then
            if single[cls] then
                local was, wasSubscriptions, wasWrites = Evaluate.construct(old, before)
                local now, subscriptions, writes = Evaluate.construct(new, cls)
                if was and now then
                    local l = plan.live[single[cls]]
                    plan.live[now], plan.oldOf[now] = l, was
                    enqueue("table", l, was, now, info.name)
                    roots[#roots + 1] = now
                    plan.subscriptions[#plan.subscriptions + 1] =
                        { object = l, made = now, wasMade = was, old = wasSubscriptions, new = subscriptions }
                    mergeWrites(wasWrites, writes, "")
                    drain()
                    visited[now] = nil
                    reach({ now }, function(v)
                        if plan.live[v] or plan.liveFn[v] then return end
                        local list = rawtype(v) == "table" and plan.newTables or plan.newFns
                        list[#list + 1] = v
                    end, visited)
                else
                    local why = tostring(not was and wasSubscriptions or subscriptions):match("[^\n]*")
                    note("%s: its constructor changed and doesn't run on its own; the live system keeps what it was"
                        .. " made with (%s)", info.name, why)
                end
            else
                note("%s: its constructor changed; objects that exist keep the fields they were made with", info.name)
            end
        end
    end

    for t, writes in next, appended do mergeAdditions(t, writes) end
    -- A placeholder that goes into the game is a system the new text adds.
    local met = {}
    while #picked > 0 do
        local v = table.remove(picked)
        local kind = rawtype(v)
        if (kind == "table" or kind == "function") and not met[v] and not plan.live[v] and not walk.seen[v] then
            met[v] = true
            if new.placeholders[v] then
                plan.fresh[#plan.fresh + 1] = v
            elseif kind == "table" then
                for _, inner in next, v do picked[#picked + 1] = inner end
            else
                local i = 1
                while true do
                    local name, inner = getupvalue(v, i)
                    if not name then break end
                    local cell = plan.cells[upvalueid(v, i)]
                    picked[#picked + 1] = cell and cell[3] or inner
                    i = i + 1
                end
            end
        end
    end

    if table.concat(old.types, "\n") ~= table.concat(new.types, "\n") then
        note("its C types changed; they need a restart")
    end
    if #old.subscriptions ~= #new.subscriptions then
        note("subscriptions the file makes outside a system changed; they need a restart")
    end
    return plan
end

---The subscriptions of an object: the `EventBus` keeps a closure over it for each.
---@param object table
---@return integer[] tunnelIds In ascending order
function Merge.tunnelsOf(object)
    local ids = {}
    for id, tunnel in next, EventTunnels do
        local i = 1
        while true do
            local name, v = getupvalue(tunnel, i)
            if not name then break end
            if rawequal(v, object) then
                ids[#ids + 1] = id
                break
            end
            i = i + 1
        end
    end
    table.sort(ids)
    return ids
end

---Puts a function in the place of another everywhere it is held.
---@param walk HolderWalkResult
---@param old function
---@param f function
local function replaceHeld(walk, old, f)
    for _, holder in ipairs(walk.holders[old] or {}) do
        if holder.index then
            local _, v = getupvalue(holder.owner, holder.index)
            if rawequal(v, old) then setupvalue(holder.owner, holder.index, f) end
        elseif holder.isKey then
            local v = rawget(holder.owner, old)
            if v ~= nil then
                rawset(holder.owner, old, nil)
                rawset(holder.owner, f, v)
            end
        elseif rawequal(rawget(holder.owner, holder.key), old) then
            rawset(holder.owner, holder.key, f)
        end
    end
end

---Whether something other than the file's old functions still holds a function.
---@param plan MergePlan
---@param f function
---@return boolean
local function isHeld(plan, f)
    local walk = plan.walk
    for _, holder in ipairs(walk.holders[f] or {}) do
        local held
        if holder.index then
            held = plan.newOf[holder.owner] == nil
                and rawequal(select(2, getupvalue(holder.owner, holder.index)), f)
        elseif holder.isKey then
            held = rawget(holder.owner, f) ~= nil
        else
            held = rawequal(rawget(holder.owner, holder.key), f)
        end
        if held then return true end
    end
    return false
end

---Gives the closures the running game has made the new text's code, with the variables they have. One whose
---function is gone, or needs a variable the closure doesn't have, keeps the old code and is told of.
---@param plan MergePlan
---@param closures function[]
local function swapClosures(plan, closures)
    local old, new = Prototypes.read(plan.old.chunk), Prototypes.read(plan.new.chunk)
    -- The functions known by their names.
    local known, named = {}, {}
    for made, was in next, plan.oldOf do
        if rawtype(made) == "function" and rawtype(was) == "function" and whereIs(made) == plan.path
            and whereIs(was) == plan.path then
            local p, q = Prototypes.find(old, was), Prototypes.find(new, made)
            if p and q then known[p], named[p] = q, made end
        end
    end
    local newOf = Prototypes.pair(old, new, known)

    ---A local of the file by its name, from the new functions; false when two have the name.
    local fileLocals
    local function fileLocal(name)
        if not fileLocals then
            fileLocals = {}
            local function add(f)
                local i = 1
                while true do
                    local n = getupvalue(f, i)
                    if not n then return end
                    local met = fileLocals[n]
                    if met == nil then
                        fileLocals[n] = { f, i }
                    elseif met and upvalueid(met[1], met[2]) ~= upvalueid(f, i) then
                        fileLocals[n] = false
                    end
                    i = i + 1
                end
            end
            for _, f in next, plan.newOf do add(f) end
            for _, f in ipairs(plan.newFns) do
                if whereIs(f) == plan.path then add(f) end
            end
        end
        return fileLocals[name]
    end

    ---@return function|nil
    local function remake(f, p)
        local made = Prototypes.closure(new, p)
        local met, i = {}, 1
        while true do
            local name = getupvalue(made, i)
            if not name then break end
            met[name] = (met[name] or 0) + 1
            local nth, at, from = 0, nil, 1
            while not at do
                local n = getupvalue(f, from)
                if not n then break end
                if n == name then nth = nth + 1 end
                if n == name and nth == met[name] then at = from end
                from = from + 1
            end
            if at then
                debug.upvaluejoin(made, i, f, at)
            else
                local cell = Prototypes.isFileLocal(new, p, i) and fileLocal(name)
                if not cell then return nil end
                debug.upvaluejoin(made, i, cell[1], cell[2])
            end
            i = i + 1
        end
        return setfenv(made, getfenv(f))
    end

    local swapped, kept, lines, told = 0, 0, {}, {}
    for _, f in ipairs(closures) do
        local p = Prototypes.find(old, f)
        local q = p and newOf[p]
        -- The functions round it ran when it was made: what else they did then is done.
        local maker = p and p.parent
        while maker do
            local made = named[maker]
            if made and plan.nameOf[made] and not told[made] and newOf[maker].own ~= maker.own then
                told[made] = true
                plan.makers[#plan.makers + 1] = { name = plan.nameOf[made], f = made }
            end
            maker = maker.parent
        end
        if not q or q.code ~= p.code then
            local made = q and remake(f, q)
            if made then
                replaceHeld(plan.walk, f, made)
                swapped = swapped + 1
            else
                kept = kept + 1
                lines[select(2, whereIs(f))] = true
            end
        end
    end
    if swapped > 0 then plan.functions[#plan.functions + 1] = format("%d closures made while running", swapped) end
    if kept > 0 then
        local list = {}
        for line in next, lines do list[#list + 1] = line end
        table.sort(list)
        plan.notes[#plan.notes + 1] = format("%d closure%s made while running keep%s the old code until made again"
            .. " (old line%s %s)", kept, kept == 1 and "" or "s", kept == 1 and "s" or "", #list == 1 and "" or "s",
            table.concat(list, ", ", 1, math.min(#list, 8)))
    end
end

---Writes a plan's changes into the game.
---@param plan MergePlan
function Merge.apply(plan)
    local new, walk = plan.new, plan.walk
    local copies, live, liveFn = new.copies, plan.live, plan.liveFn

    ---What stands for a value in the live game.
    local function resolve(v)
        local kind = rawtype(v)
        if kind == "table" then return live[v] or copies[v] or Evaluate.standIns[v] or v end
        if kind == "function" then return liveFn[v] or Evaluate.standIns[v] or v end
        return v
    end

    -- New objects first: they refer to live ones from here on.
    local function resolveTable(t)
        local keys
        for k, v in next, t do
            local r = resolve(v)
            if not rawequal(r, v) then rawset(t, k, r) end
            if not rawequal(resolve(k), k) then
                keys = keys or {}
                keys[#keys + 1] = k
            end
        end
        for _, k in ipairs(keys or {}) do
            local v = rawget(t, k)
            rawset(t, k, nil)
            rawset(t, resolve(k), v)
        end
        local mt = debug.getmetatable(t)
        if mt and not rawequal(resolve(mt), mt) then debug.setmetatable(t, resolve(mt)) end
    end
    for _, t in ipairs(plan.newTables) do resolveTable(t) end
    local done = {}
    for _, f in ipairs(plan.newFns) do
        if getfenv(f) == new.env then setfenv(f, _G) end
        local i = 1
        while true do
            local name, v = getupvalue(f, i)
            if not name then break end
            local id = upvalueid(f, i)
            if not done[id] then
                done[id] = true
                local cell = plan.cells[id]
                if cell then v = cell[3] end
                setupvalue(f, i, resolve(v))
            end
            i = i + 1
        end
    end

    -- The live tables and closures.
    for _, s in ipairs(plan.sets) do rawset(s[1], s[2], resolve(s[3])) end
    for _, m in ipairs(plan.metatables) do debug.setmetatable(m[1], resolve(m[2])) end
    for _, c in ipairs(plan.liveCells) do setupvalue(c[1], c[2], resolve(c[3])) end

    for _, r in ipairs(plan.removals) do
        for i = #r[1], 1, -1 do
            if rawequal(r[1][i], r[2]) then table.remove(r[1], i) end
        end
    end
    for _, a in ipairs(plan.additions) do a[1][#a[1] + 1] = resolve(a[2]) end

    -- Everyone who holds an old function.
    for old, f in next, plan.newOf do replaceHeld(walk, old, f) end

    -- What the new objects hold of other files reloaded with this one.
    local function hold(f, holder)
        if rawtype(f) == "function" and walk.own[f] and walk.own[f] ~= plan.path then
            walk.holders[f] = walk.holders[f] or {}
            table.insert(walk.holders[f], holder)
        end
    end
    for _, s in ipairs(plan.sets) do hold(rawget(s[1], s[2]), { owner = s[1], key = s[2] }) end
    for _, t in ipairs(plan.newTables) do
        for k, v in next, t do hold(v, { owner = t, key = k }) end
    end
    for _, f in ipairs(plan.newFns) do
        local i = 1
        while true do
            local name, v = getupvalue(f, i)
            if not name then break end
            hold(v, { owner = f, index = i })
            i = i + 1
        end
    end

    -- The closures the game has made share the file's locals with the new functions, and get the new code.
    local closures = {}
    for _, f in ipairs(walk.ownOf[plan.path] or {}) do
        local i = 1
        while getupvalue(f, i) do
            local cell = plan.cellOf[upvalueid(f, i)]
            if cell then debug.upvaluejoin(f, i, cell[1], cell[2]) end
            i = i + 1
        end
        if not plan.newOf[f] and isHeld(plan, f) then closures[#closures + 1] = f end
    end
    if #closures > 0 then swapClosures(plan, closures) end
    if walk.running[plan.path] then
        plan.notes[#plan.notes + 1] = format("%d coroutine(s) inside this file finish on the old code",
            walk.running[plan.path])
    end

    for _, r in ipairs(plan.registrations) do
        r[1]:new(r[2], resolve(r[3]))
        plan.changed[#plan.changed + 1] = "definition " .. tostring(r[2]) .. " added"
    end

    -- A system the new text adds is made now, by its constructor.
    for _, object in ipairs(plan.fresh) do
        local info = new.classes[new.placeholders[object]]
        if info.base then
            for k, v in next, info.base() do rawset(object, k, v) end
        end
        if info.ctor then info.ctor(object) end
        plan.changed[#plan.changed + 1] = info.name .. " made"
    end

    -- A system whose constructor subscribes otherwise now.
    for _, s in ipairs(plan.subscriptions) do
        local function list(subscriptions, made)
            local names = {}
            for i, entry in ipairs(subscriptions) do
                local method = "?"
                for name, f in next, debug.getmetatable(made) do
                    if f == entry.callback then method = tostring(name) end
                end
                names[i] = tostring(entry.event) .. ":" .. method
            end
            return table.concat(names, " ")
        end
        if list(s.old, s.wasMade) ~= list(s.new, s.made) then
            local events = {}
            for _, entry in ipairs(s.old) do events[tostring(entry.event)] = true end
            local ids = {}
            for _, id in ipairs(Merge.tunnelsOf(s.object)) do
                local event = (EventTunnelNames[id] or ""):match(":([^:]*)$")
                if events[event] then ids[#ids + 1] = id end
            end
            for _, id in ipairs(ids) do EventBus:unsubscribe(id) end
            for _, entry in ipairs(s.new) do
                EventBus:subscribe(entry.event, resolve(entry.context), resolve(entry.callback))
            end
            plan.changed[#plan.changed + 1] = "subscriptions renewed"
        end
    end
end

return Merge

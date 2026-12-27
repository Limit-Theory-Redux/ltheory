-- Lua hot reloading: a script saved while the game runs takes effect in the running game, with the world as
-- it was. On with LTHEORY_RELOAD=1 (or LTHEORY_DEV_DIR, see `Core/Reload/DevHost.lua`); a normal run loads
-- none of this. How it is used, what it can't do: doc/script/hot-reload.md
--
-- `update` looks for saved files, a slice of them each frame and those saved before in every frame. A file
-- whose text differs from the one its live code was made from is merged into the game: `HolderWalk` finds
-- who holds its functions, `Evaluate` runs the old and the new text apart from the game, and `Merge` puts
-- in what differs. A worker's Lua state has a reloader of its own, asked before each task
-- (`Core/Util/WorkerFunction.lua`).

local SourceRecord = require("Core.Reload.SourceRecord")
local HolderWalk   = require("Core.Reload.HolderWalk")
local Evaluate     = require("Core.Reload.Evaluate")
local Merge        = require("Core.Reload.Merge")

local rawtype = rawtype or type

-- Milliseconds of a frame spent looking for saved files.
local SCAN_MS = 0.3
-- Files saved together (a branch checked out, an editor's "save all") go in as one batch: it waits until no
-- text has changed for this many seconds. An editor's half-written file has passed by then as well.
local SETTLE_S = 0.06
-- The collector stands still during a batch, up to this much garbage: a branch checked out can be a large one.
local GARBAGE_KB = 256 * 1024
-- A file saved within the last seconds is compared by its text: its time only counts whole seconds.
local RECENT_S = 2

-- Takes values of `Config` when it loads.
local GAME_STATE = "./script/Types/GameState.lua"

-- Files that make the ground the others stand on, or that register what can't be registered twice.
local NEEDS_RESTART = {
    ["^%./script/Main%.lua$"] = "it starts the game",
    ["^%./script/Init%.lua$"] = "it starts the Lua state",
    ["^%./script/Globals%.lua$"] = "it starts the Lua state",
    ["^%./script/Config/Aliases%.lua$"] = "it starts the Lua state",
    ["^%./script/Core/CFFI/"] = "it defines engine types",
    ["^%./script/Core/LuaExtensions/"] = "it extends Lua itself",
    ["^%./script/Core/Structures/Class%.lua$"] = "every class is made by it",
    ["^%./script/Core/Util/RequireAll%.lua$"] = "it loads the scripts",
    ["^%./script/Core/Util/Namespace%.lua$"] = "it loads the scripts",
    ["^%./script/Core/Reload/"] = "it is the reloader",
    ["^%./script/Shared/Definitions/ItemDefs%.lua$"] = "items get their numbers when they are registered",
    ["^%./script/Shared/Definitions/MaterialDefs%.lua$"] = "material types are registered once",
    ["^%./engine/"] = "it binds the engine",
}

---@class ReloadReport
---@field path string
---@field ok boolean
---@field error string|nil
---@field changed string[]
---@field functions string[]
---@field notes string[]
---@field kept { line: integer, makers: table<function, boolean> }[] The closures that keep the old code, with their old
---line and the functions they were made in
---@field remade table<function, boolean> The makers whose objects a listener made again
---@field makers table<function, string> The changed functions whose objects exist and stay as made, with their names

---@class LuaReload
local LuaReload = {
    active = false,
    ---@type table<string, string> The files that don't load, with their error
    errors = {},
    -- The last batch, for the overlay.
    lastAt = nil,
    lastLine = nil,
    batches = 0,
    ---@type table<string, fun(reports: table<string, ReloadReport>)> Called after each batch with the reports of the
    ---files that went in, by path. One that makes objects again takes their maker out of the report's `makers`
    ---and puts it into `remade`.
    listeners = {},
    seconds = {},
}

local times = {}    -- path -> when it was saved, as last looked at
local pending = {}  -- path -> { text, since }
local rejected = {} -- path -> the text that didn't load
local recent = {}   -- the files saved before, looked at in every frame
local cursor = 0

---Seconds, for measuring; the engine's clock where there is one.
local function now()
    local engine = rawget(_G, "Engine")
    if rawtype(engine) == "cdata" then return engine:getTime() end
    return os.clock()
end

---@param source ScriptSource
---@return string|nil why
local function needsRestart(source)
    for pattern, why in next, NEEDS_RESTART do
        if source.path:find(pattern) then return why end
    end
    return source.text:find("CType%.Struct") and "a C type can't be declared again" or nil
end

---Turns reloading on: the scripts' texts must have been recorded from the start (`SourceRecord.install`).
function LuaReload:start()
    self.active = SourceRecord.installed
    return self.active
end

---Compares a file with the text its live code was made from.
---@param source ScriptSource
---@param at number
local function look(source, at)
    local path = source.path
    local time = lfs.attributes(path, "modification")
    if not time then return end -- taken away: the live code stays
    local last = times[path]
    if last == time and time < os.time() - RECENT_S and not pending[path] then return end
    times[path] = time
    if not last and time < SourceRecord.since - RECENT_S then return end
    local text = SourceRecord.read(path)
    if not text or text == "" then return end
    if text == source.text then
        pending[path], rejected[path] = nil, nil
        if LuaReload.errors[path] then
            LuaReload.errors[path] = nil
            Log.Info("RELOAD back file=%s: the file is as the running code again", path)
        end
        return
    end
    if rejected[path] == text then return end
    local waiting = pending[path]
    if not waiting or waiting.text ~= text then pending[path] = { text = text, since = at } end
    if not recent[path] then recent[path] = source end
end

---@param plan MergePlan
---@param extra string[]
local function describe(plan, extra)
    local parts = {}
    local function add(what, list)
        if #list > 0 then
            parts[#parts + 1] = format("%s=%d (%s%s)", what, #list, table.concat(list, ", ", 1, math.min(#list, 4)),
                #list > 4 and ", ..." or "")
        end
    end
    add("functions", plan.functions)
    add("values", plan.changed)
    for _, text in ipairs(extra) do parts[#parts + 1] = text end
    return #parts > 0 and table.concat(parts, " ") or "nothing the running code uses changed"
end

---@param source ScriptSource
---@return string|nil
local function moduleNameOf(source)
    for name in next, source.modules do
        if package.loaded[name] ~= nil then return name end
    end
    return nil
end

local function isShared(path)
    return path:find("script/Config/", 1, true) or path:find("script/Enums/", 1, true)
        or path:find("script/Types/", 1, true)
end

---The files that take plain values out of `Config` when they load: they are compared again when it changes.
---@param plan MergePlan
---@return ScriptSource[]
local function takersOf(plan)
    local takers = {}
    local paths = {}
    for _, label in ipairs(plan.changed) do
        local path = label:match("^(Config%.[%w_%.]+): ")
        if path then paths[#paths + 1] = path end
    end
    if #paths == 0 then return takers end
    for _, source in ipairs(SourceRecord.list) do
        if source.path ~= plan.path and not needsRestart(source) then
            for _, path in ipairs(paths) do
                local atLoad = "\nlocal [^\n]*" .. path:gsub("%.", "%%.") .. "%f[^%w_]"
                if source.text:find(path, 1, true)
                    and (source.path == GAME_STATE or ("\n" .. source.text):find(atLoad)) then
                    takers[#takers + 1] = source
                    break
                end
            end
        end
    end
    return takers
end

---Merges one file.
---@param source ScriptSource
---@param text string
---@param walk HolderWalkResult
---@param follow { old: Evaluation, new: Evaluation }|nil The config file it is compared again for
---@return MergePlan|nil plan
---@return string|nil err
---@return Evaluation|nil old
---@return Evaluation|nil new
local function mergeFile(source, text, walk, follow)
    local moduleName = moduleNameOf(source)
    local isolate = isShared(source.path) and true or false
    local ok, err = pcall(Evaluate.loadRequired, text)
    if not ok then return nil, tostring(err) end
    -- The running text first: how it runs apart from the game is how the new one is run, and what goes wrong
    -- then is the new text's fault.
    local old, oldErr
    for _, mode in ipairs(Evaluate.MODES) do
        local err_
        old, err_ = Evaluate.run(source.path, source.text, moduleName, follow and follow.old or isolate, mode)
        if old then break end
        oldErr = oldErr or err_
    end
    if not old then
        return nil, "the running text can't be run again to compare with, restart to take the edit: "
            .. tostring(oldErr)
    end
    local new, newErr = Evaluate.run(source.path, text, moduleName, follow and follow.new or isolate, old.mode)
    if not new then return nil, newErr end
    new.follows = follow ~= nil
    local planned, plan = xpcall(Merge.plan, debug.traceback, source, old, new, walk)
    if not planned then return nil, "can't be compared with the running code: " .. tostring(plan) end
    local applied, applyErr = xpcall(Merge.apply, debug.traceback, plan)
    Evaluate.refresh()
    source.text = text
    if not applied then return nil, "went in only in part, restart: " .. tostring(applyErr) end
    return plan, nil, old, new
end

---What a report says of the closures that keep the old code, but those whose objects were made again: nil when none
---is left.
---@param r ReloadReport
---@return string|nil
local function keptNote(r)
    local count, met, lines = 0, {}, {}
    for _, kept in ipairs(r.kept) do
        local gone = false
        for maker in next, kept.makers do gone = gone or r.remade[maker] == true end
        if not gone then
            count = count + 1
            if not met[kept.line] then met[kept.line], lines[#lines + 1] = true, kept.line end
        end
    end
    if count == 0 then return nil end
    table.sort(lines)
    return format("%d closure%s made while running keep%s the old code until made again (old line%s %s)", count,
        count == 1 and "" or "s", count == 1 and "s" or "", #lines == 1 and "" or "s",
        table.concat(lines, ", ", 1, math.min(#lines, 8)))
end

---Puts changed texts into the game.
---@param batch { source: ScriptSource, text: string }[]
---@return ReloadReport[]
function LuaReload:apply(batch)
    local began = now()
    local reports, byPath = {}, {}
    local work = {}
    local function report(path, ok, err)
        local r = { path = path, ok = ok, error = err, changed = {}, functions = {}, notes = {}, makers = {}, kept = {},
            remade = {} }
        reports[#reports + 1] = r
        return r
    end

    for _, item in ipairs(batch) do
        local source, text = item.source, item.text
        local chunk, err = SourceRecord.compile(text, source.path)
        local why = needsRestart(source)
        if not chunk then
            rejected[source.path], self.errors[source.path] = text, err
            report(source.path, false, err)
        elseif why then
            source.text = text
            self.errors[source.path] = nil
            local r = report(source.path, true)
            r.notes[1] = "needs a restart: " .. why
        elseif not source.ran and not moduleNameOf(source) then
            source.text = text -- not in use: the next `require` reads it
        else
            work[#work + 1] = item
            byPath[source.path] = source
        end
    end

    if #work > 0 then
        for _, source in ipairs(SourceRecord.list) do
            if source.path == GAME_STATE or ("\n" .. source.text):find("\nlocal [^\n]*Config%.%l") then
                byPath[source.path] = source
            end
        end
        -- Files load after those they need; one that needs a later one of the batch gets a second try.
        table.sort(work, function(a, b) return a.source.order > b.source.order end)
        collectgarbage("stop")
        local walk = HolderWalk.run(byPath, { SourceRecord.byPath, SourceRecord.list, SourceRecord, times, pending })
        self.seconds.walk = now() - began
        Evaluate.walk, Evaluate.watched = walk, nil
        local tries, heldKb = 0, collectgarbage("count")
        while #work > 0 and tries < 2 do
            tries = tries + 1
            local again = {}
            for _, item in ipairs(work) do
                local source = item.source
                local path = source.path
                if collectgarbage("count") - heldKb > GARBAGE_KB then
                    collectgarbage()
                    collectgarbage("stop")
                    heldKb = collectgarbage("count")
                end
                local plan, err, old, new = mergeFile(source, item.text, walk)
                if plan then
                    rejected[path], self.errors[path] = nil, nil
                    local r = report(path, true)
                    r.changed, r.functions, r.notes, r.kept = plan.changed, plan.functions, plan.notes, plan.kept
                    for _, maker in ipairs(plan.makers) do r.makers[maker.f] = maker.name end
                    local followed = {}
                    if new.config then
                        for made, live in next, plan.live do new.copies[made] = live end
                        for _, taker in ipairs(takersOf(plan)) do
                            local tookPlan, tookErr = mergeFile(taker, taker.text, walk, { old = old, new = new })
                            if tookPlan then
                                for _, c in ipairs(tookPlan.changed) do followed[#followed + 1] = c end
                            else
                                r.notes[#r.notes + 1] = taker.path .. " takes values of it: " .. tostring(tookErr)
                            end
                        end
                    end
                    r.line = describe(plan, #followed > 0 and { "taken=" .. table.concat(followed, ", ") } or {})
                elseif tries == 1 and #work > 1 then
                    again[#again + 1] = item
                else
                    rejected[path], self.errors[path] = item.text, err
                    report(path, false, err)
                end
            end
            work = again
        end
        for k in next, Evaluate.standIns do Evaluate.standIns[k] = nil end
        Evaluate.walk, Evaluate.watched = nil, nil
        collectgarbage("restart")
        -- The compiled code has the old functions and constants in it.
        jit.flush()
        -- The collector is stepped by hand in an app (`GcPacer`): it goes on as it was.
        if rawget(_G, "GC") and rawtype(rawget(_G, "Engine")) == "cdata" then GC.Stop() end
    end

    local taken = {}
    for _, r in ipairs(reports) do
        if r.ok then taken[r.path] = r end
    end
    for name, listener in next, self.listeners do
        local ok, err = xpcall(listener, debug.traceback, taken)
        if not ok then Log.Warn("RELOAD listener %s failed: %s", name, tostring(err)) end
    end
    for _, r in ipairs(reports) do
        r.notes[#r.notes + 1] = keptNote(r)
        for _, name in next, r.makers do
            r.notes[#r.notes + 1] = format("%s changed; what it made before keeps the values it was made with", name)
        end
    end

    local ms, failed = (now() - began) * 1000, 0
    for _, r in ipairs(reports) do
        if r.ok then
            Log.Info("RELOAD ok file=%s %s", r.path, r.line or "")
        else
            failed = failed + 1
            Log.Warn("RELOAD failed file=%s (the old code keeps running) error=%s", r.path, tostring(r.error))
        end
        for _, text in ipairs(r.notes) do Log.Warn("RELOAD note file=%s %s", r.path, text) end
    end
    if #reports > 0 then
        self.batches = self.batches + 1
        self.lastAt = now()
        local good = #reports - failed
        self.lastLine = format("Reloaded %d file%s in %.0f ms", good, good == 1 and "" or "s", ms)
        Log.Info("RELOAD done batch=%d files=%d failed=%d ms=%.1f walk_ms=%.1f", self.batches, #reports, failed, ms,
            (self.seconds.walk or 0) * 1000)
    end
    return reports
end

---Puts in the files that wait, once they have settled.
---@param at number
---@param settle number seconds
---@return ReloadReport[]|nil
local function applyPending(at, settle)
    local batch = {}
    for path, item in next, pending do
        if at - item.since < settle then return nil end
        batch[#batch + 1] = { source = SourceRecord.byPath[path], text = item.text }
    end
    if #batch == 0 then return nil end
    pending = {}
    return LuaReload:apply(batch)
end

---Looks for saved files and puts them in; once a frame.
function LuaReload:update()
    if not self.active then return end
    local at = now()
    for _, source in next, recent do look(source, at) end
    local list = SourceRecord.list
    for n = 1, #list do
        cursor = cursor % #list + 1
        look(list[cursor], at)
        if n % 8 == 0 and (now() - at) * 1000 > SCAN_MS then break end
    end
    applyPending(at, SETTLE_S)
end

---Looks at every file and puts in what has changed, now. For a caller that has just written the files.
---@return ReloadReport[]
function LuaReload:check()
    if not self.active then return {} end
    local at = now()
    for i = 1, #SourceRecord.list do look(SourceRecord.list[i], at) end
    return applyPending(at, 0) or {}
end

---Forgets the files that are no longer loaded, after an app's modules were dropped.
function LuaReload:forgetUnloaded()
    local kept = {}
    for _, source in ipairs(SourceRecord.list) do
        if moduleNameOf(source) then
            kept[#kept + 1] = source
            source.order = #kept
        else
            SourceRecord.byPath[source.path] = nil
        end
    end
    SourceRecord.list = kept
    pending, rejected, recent, cursor = {}, {}, {}, 0
    self.errors, self.listeners = {}, {}
end

return LuaReload

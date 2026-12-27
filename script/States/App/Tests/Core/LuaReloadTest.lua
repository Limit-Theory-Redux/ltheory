-- Checks Lua hot reloading (doc/script/hot-reload.md) with scratch scripts it writes, loads and edits on disk, in
-- a folder of its own outside the scripts: the cases of `LuaReloadCases`, a worker's script edited between two
-- tasks, and the watcher, which finds a saved file by itself. The time from saving to the new code running goes
-- to the log. Needs LTHEORY_RELOAD=1. Ends with a failure exit code when a check fails.
local Application = require("States.Application")

---@class LuaReloadTest: Application
local LuaReloadTest = Subclass("LuaReloadTest", Application)

-- Saves the watcher is timed with, and how long it may take for one.
local SAVES, SAVE_TIMEOUT_S = 6, 5

local WORKER = [[
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;%s?.lua;' .. package.path
require('Init')
local Lib = require("ReloadScratch.WorkerLib")
Run = require("Core.Util.WorkerFunction").Create(function(payload)
    return Lib.answer(payload) .. " run1"
end)
]]
local WORKER_LIB = 'return { answer = function(payload) return payload .. " lib1" end }\n'
local WATCHED = "local Watched = {}\nfunction Watched.version() return %d end\nreturn Watched\n"

function LuaReloadTest:onInit()
    self.reload = package.loaded["Core.Reload.LuaReload"]
    if not self.reload then
        Log.Warn("LuaReloadTest: needs LTHEORY_RELOAD=1")
        self:quit(1)
        return
    end
    self.cases = require("States.App.Tests.Core.LuaReloadCases")
    self.dir = Directory.GetPrefPath(Config.org, "LuaReloadTest") .. "script/"
    for _, name in ipairs({ "", "ReloadScratch", "Config" }) do lfs.mkdir(self.dir .. name) end
    -- What a run before left.
    for _, path in ipairs(io.listdir(self.dir, true)) do os.remove(path) end

    local passed = self.cases:run(self.dir)
    self:testWorker()
    Log.Info("LuaReloadTest: %d cases and the worker passed", passed)

    package.path = self.dir .. "?.lua;" .. package.path
    self.cases:write("ReloadScratch/Watched.lua", string.format(WATCHED, 0))
    self.watched = require("ReloadScratch.Watched")
    self.saves, self.times = 0, {}
end

---A task before and after an edit of the worker's own script and of a module it uses.
function LuaReloadTest:testWorker()
    local cases = self.cases
    cases:write("ReloadScratch/WorkerLib.lua", WORKER_LIB)
    local worker = string.format(WORKER, self.dir)
    cases:write("ReloadScratch/Worker.lua", worker)
    local id = TaskQueue:startWorker("LuaReloadTest", self.dir .. "ReloadScratch/Worker.lua", 1)
    local function ask(expected)
        TaskQueue:sendTask(id, "task")
        local _, answer = TaskQueue:waitTaskResult(id, 10000)
        assert(answer == expected, string.format("worker: got %s, expected %s", tostring(answer), expected))
    end
    ask("task lib1 run1")
    cases:write("ReloadScratch/WorkerLib.lua", (WORKER_LIB:gsub("lib1", "lib2")))
    ask("task lib2 run1")
    cases:write("ReloadScratch/Worker.lua", (worker:gsub("run1", "run2")))
    ask("task lib2 run2")
    cases:write("ReloadScratch/Worker.lua", "Run = ")
    ask("task lib2 run2")
    Log.Info("LuaReloadTest: ok   a worker's scripts")
end

-- The watcher finds a save without being asked: one save after the other, each timed.
function LuaReloadTest:onPreRender()
    if not self.watched then return end
    local now = Engine:getTime()
    if self.savedAt then
        if self.watched.version() ~= self.saves then
            assert(now - self.savedAt < SAVE_TIMEOUT_S, "the watcher didn't take a saved file")
            return
        end
        self.times[self.saves] = (now - self.savedAt) * 1000
        self.savedAt = nil
        if self.saves == SAVES then
            Log.Info("LuaReloadTest: save to new code, ms: first %.0f, then %s", self.times[1],
                table.concat(self:rounded(2), " "))
            Log.Info("LuaReloadTest: passed")
            self:quit(0)
        end
        return
    end
    self.saves = self.saves + 1
    self.cases:write("ReloadScratch/Watched.lua", string.format(WATCHED, self.saves))
    self.savedAt = now
end

---@param from integer
---@return string[]
function LuaReloadTest:rounded(from)
    local list = {}
    for i = from, #self.times do list[#list + 1] = string.format("%.0f", self.times[i]) end
    return list
end

return LuaReloadTest

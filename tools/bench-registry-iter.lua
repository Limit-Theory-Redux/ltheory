--[[----------------------------------------------------------------------------
  bench-registry-iter.lua: Benchmark Registry:iterEntities on 10,000 entities.

  Measures wall-clock iteration time and Lua GC allocation rate (KB/scan) for:
    - 1-component query (10,000 matches)
    - 2-component query (2,000 matches, 10,000 vs 2,000 storage sizes)
    - 3-component query (1,000 matches, 10,000 vs 5,000 vs 1,000 storage sizes)

  Usage:
      luajit tools/bench-registry-iter.lua
------------------------------------------------------------------------------]]

local ffi = require("ffi")

local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]bench%-registry%-iter%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

-- Minimal standalone bootstrap matching the game runtime globals used by Registry.
local HeadlessEnv = dofile(repoRoot .. "/tools/lib/headless_env.lua")
rawset(table, "unpack", table.unpack or unpack)
HeadlessEnv.setGlobal("insert", table.insert)
HeadlessEnv.setGlobal("remove", table.remove)
HeadlessEnv.setGlobal("format", string.format)

HeadlessEnv.setGlobal("Log", {
    Warn = function() end,
    Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
    Info = function() end,
    Debug = function() end,
})

local nextGuid = 0
HeadlessEnv.setGlobal("Guid", {
    Create = function()
        nextGuid = nextGuid + 1
        return ffi.new("uint64_t", nextGuid)
    end,
})

dofile(repoRoot .. "/script/Core/LuaExtensions/TypeEx.lua")
dofile(repoRoot .. "/script/Core/Structures/Class.lua")
dofile(repoRoot .. "/script/Core/Util/Iterator.lua")
dofile(repoRoot .. "/script/Core/Util/TableLengthMetamethod.lua")

local Registry  = require("Core.ECS.Registry")
local Component = require("Core.ECS.Component")

local CompA = Subclass("BenchCompA", Component, function(self, v)
    self:setComponentName("BenchCompA")
    self.v = v or 1
end)

local CompB = Subclass("BenchCompB", Component, function(self, v)
    self:setComponentName("BenchCompB")
    self.v = v or 2
end)

local CompC = Subclass("BenchCompC", Component, function(self, v)
    self:setComponentName("BenchCompC")
    self.v = v or 3
end)

local ENTITY_COUNT = 10000
local WARMUP_RUNS  = 20
local BENCH_RUNS   = 200

-- Keep entity handles alive (matches real simulation where systems/scenes hold handles).
local entities = {}
for i = 1, ENTITY_COUNT do
    local e = Registry:createEntity()
    entities[i] = e
    Registry:add(e, CompA(i))
    if i % 2 == 0 then
        Registry:add(e, CompB(i * 2))
    end
    if i % 10 == 0 then
        Registry:add(e, CompC(i * 3))
    end
end
assert(#entities == ENTITY_COUNT)

local function benchCase(name, fn)
    -- Warm up JIT
    local checkSum = 0
    for _ = 1, WARMUP_RUNS do
        checkSum = checkSum + fn()
    end

    -- Measure allocation rate with GC stopped over a single scan
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local scanSum, scanMatches = fn()
    local memAfter = collectgarbage("count")
    collectgarbage("restart")
    local allocKB = memAfter - memBefore

    -- Measure wall-clock time across BENCH_RUNS scans
    collectgarbage("collect")
    local t0 = os.clock()
    local total = 0
    for _ = 1, BENCH_RUNS do
        local s = fn()
        total = total + s
    end
    local elapsedMs = (os.clock() - t0) * 1000.0
    local perScanMs = elapsedMs / BENCH_RUNS

    print(string.format(
        "%-36s | matches=%5d | %7.4f ms/scan | %8.2f KB/scan | checksum=%d",
        name, scanMatches, perScanMs, allocKB, total + checkSum + scanSum
    ))
end

print(string.format("Benchmarking Registry:iterEntities on %d entities (%d runs each):", ENTITY_COUNT, BENCH_RUNS))

benchCase("1-comp (CompA)", function()
    local acc, n = 0, 0
    for _, a in Registry:iterEntities(CompA) do
        acc = acc + a.v
        n = n + 1
    end
    return acc, n
end)

benchCase("2-comp (CompA, CompB)", function()
    local acc, n = 0, 0
    for _, a, b in Registry:iterEntities(CompA, CompB) do
        acc = acc + a.v + b.v
        n = n + 1
    end
    return acc, n
end)

benchCase("2-comp reversed (CompA, CompC)", function()
    local acc, n = 0, 0
    for _, a, c in Registry:iterEntities(CompA, CompC) do
        acc = acc + a.v + c.v
        n = n + 1
    end
    return acc, n
end)

benchCase("3-comp (CompA, CompB, CompC)", function()
    local acc, n = 0, 0
    for _, a, b, c in Registry:iterEntities(CompA, CompB, CompC) do
        acc = acc + a.v + b.v + c.v
        n = n + 1
    end
    return acc, n
end)

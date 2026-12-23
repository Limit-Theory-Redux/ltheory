--[[----------------------------------------------------------------------------
  test-registry-iter.lua: Unit and LuaJIT regression tests for Registry:iterEntities.

  Verifies:
    1. Single-component iteration, empty storage, and missing storage.
    2. Multi-component intersection (arities 2, 3, 4, 5, and 6+), including
       smallest-storage driver selection and preserved return order.
    3. Missing/empty storage in any position returns a no-op iterator.
    4. Swap-remove safety during single- and multi-component iteration
       (removing current entity's component, destroying entities, shrinking/emptying).
    5. Entity(id) handle identity preservation.
    6. Regression: Registry:iterEntities does NOT use coroutines and compiles
       under LuaJIT with zero trace aborts inside Registry.lua (verified via jit.v).

  Usage:
      luajit tools/tests/test-registry-iter.lua
------------------------------------------------------------------------------]]

local ffi  = require("ffi")
---@type { on: fun(file?: string), off: fun() }
local jitv = require("jit.v")

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-registry%-iter%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Minimal standalone bootstrap matching the game runtime globals used by Registry.
local HeadlessEnv = require("lib.headless_env")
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

---@class (exact) TestTagComponent : Component
---@field tag integer|string

---@param name string
local function makeCompClass(name)
    return Subclass(name, Component, function(self, tag)
        self:setComponentName(name)
        self.tag = tag
    end)
end

local CompA = makeCompClass("TestCompA")
local CompB = makeCompClass("TestCompB")
local CompC = makeCompClass("TestCompC")
local CompD = makeCompClass("TestCompD")
local CompE = makeCompClass("TestCompE")
local CompF = makeCompClass("TestCompF")
local CompUnused = makeCompClass("TestCompUnused")

local passed = 0
---@param name string
---@param fn fun()
local function runTest(name, fn)
    Registry:clear()
    fn()
    passed = passed + 1
    print("PASS: " .. name)
end

--------------------------------------------------------------------------------
-- 1. Zero-component and missing/empty storage handling
--------------------------------------------------------------------------------
runTest("zero-component query returns no-op iterator", function()
    local e = Registry:createEntity()
    Registry:add(e, CompA("a1"))
    local count = 0
    for _ in Registry:iterEntities() do
        count = count + 1
    end
    assert(count == 0, "expected 0 iterations for 0-component query")
end)

runTest("missing storage returns no-op iterator (single and multi)", function()
    local e = Registry:createEntity()
    Registry:add(e, CompA("a1"))
    Registry:add(e, CompB("b1"))

    local c1 = 0
    for _ in Registry:iterEntities(CompUnused) do c1 = c1 + 1 end
    assert(c1 == 0, "expected 0 for missing single storage")

    local c2 = 0
    for _ in Registry:iterEntities(CompA, CompUnused) do c2 = c2 + 1 end
    assert(c2 == 0, "expected 0 for missing second storage")

    local c3 = 0
    for _ in Registry:iterEntities(CompUnused, CompA) do c3 = c3 + 1 end
    assert(c3 == 0, "expected 0 for missing first storage")

    local c4 = 0
    for _ in Registry:iterEntities(CompA, CompB, CompUnused) do c4 = c4 + 1 end
    assert(c4 == 0, "expected 0 for missing third storage")
end)

runTest("emptied storage returns no-op iterator", function()
    local e = Registry:createEntity()
    Registry:add(e, CompA("a1"))
    Registry:add(e, CompB("b1"))
    Registry:remove(e, CompB)

    local countSingle = 0
    for _ in Registry:iterEntities(CompB) do countSingle = countSingle + 1 end
    assert(countSingle == 0, "expected 0 for emptied single storage")

    local countMulti = 0
    for _ in Registry:iterEntities(CompA, CompB) do countMulti = countMulti + 1 end
    assert(countMulti == 0, "expected 0 for emptied multi storage")
end)

--------------------------------------------------------------------------------
-- 2. Single-component iteration and Entity(id) handle identity
--------------------------------------------------------------------------------
runTest("single-component iteration visits all entities and preserves Entity handles", function()
    ---@type table<Entity, Component>
    local expected = {}
    ---@type Entity[]
    local handles = {}
    for i = 1, 25 do
        local e = Registry:createEntity()
        handles[i] = e
        local comp = Registry:add(e, CompA("a" .. i))
        expected[e] = comp
    end

    ---@type table<Entity, boolean>
    local seen = {}
    local count = 0
    for entity, comp in Registry:iterEntities(CompA) do
        assert(expected[entity] == comp, "entity handle identity or component mismatch")
        assert(not seen[entity], "duplicate entity visited")
        seen[entity] = true
        count = count + 1
    end
    assert(count == 25, "expected 25 entities, got " .. count)
    assert(#handles == 25)
end)

--------------------------------------------------------------------------------
-- 3. Multi-component intersection (arities 2, 3, 4, 5, and 6)
--------------------------------------------------------------------------------
runTest("2-component intersection preserves return order regardless of storage sizes", function()
    ---@type Entity[]
    local handles = {}
    ---@type table<Entity, Component[]>
    local expected = {}
    -- 20 entities with CompA, only 4 with CompB (CompB is smaller driver)
    for i = 1, 20 do
        local e = Registry:createEntity()
        handles[i] = e
        local ca = Registry:add(e, CompA("a" .. i))
        if i % 5 == 0 then
            local cb = Registry:add(e, CompB("b" .. i))
            expected[e] = { ca, cb }
        end
    end

    -- CompA first (larger), CompB second (smaller): must still return (e, ca, cb)
    local count = 0
    for e, a, b in Registry:iterEntities(CompA, CompB) do
        assert(expected[e], "unexpected entity in 2-comp intersection")
        assert(a == expected[e][1], "first component should be CompA")
        assert(b == expected[e][2], "second component should be CompB")
        count = count + 1
    end
    assert(count == 4, "expected 4 matches, got " .. count)

    -- CompB first (smaller), CompA second (larger): must return (e, cb, ca)
    local countRev = 0
    for e, b, a in Registry:iterEntities(CompB, CompA) do
        assert(expected[e], "unexpected entity in reversed 2-comp intersection")
        assert(b == expected[e][2], "first component should be CompB")
        assert(a == expected[e][1], "second component should be CompA")
        countRev = countRev + 1
    end
    assert(countRev == 4, "expected 4 matches reversed, got " .. countRev)
    assert(#handles == 20)
end)

runTest("3-, 4-, 5-, and 6-component intersections return exact components in order", function()
    ---@type Entity[]
    local handles = {}
    ---@type table<Entity, (Component|nil)[]>
    local full = {}
    for i = 1, 30 do
        local e = Registry:createEntity()
        handles[i] = e
        local a = Registry:add(e, CompA("a" .. i))
        local b = (i <= 20) and Registry:add(e, CompB("b" .. i)) or nil
        local c = (i <= 12) and Registry:add(e, CompC("c" .. i)) or nil
        local d = (i <= 7)  and Registry:add(e, CompD("d" .. i)) or nil
        local ev = (i <= 4) and Registry:add(e, CompE("e" .. i)) or nil
        local f = (i <= 2)  and Registry:add(e, CompF("f" .. i)) or nil
        full[e] = { a, b, c, d, ev, f }
    end

    local c3 = 0
    for e, a, b, c in Registry:iterEntities(CompA, CompB, CompC) do
        assert(a == full[e][1] and b == full[e][2] and c == full[e][3], "3-comp order mismatch")
        c3 = c3 + 1
    end
    assert(c3 == 12, "expected 12 for 3-comp, got " .. c3)

    local c4 = 0
    for e, a, b, c, d in Registry:iterEntities(CompA, CompB, CompC, CompD) do
        assert(a == full[e][1] and b == full[e][2] and c == full[e][3] and d == full[e][4], "4-comp order mismatch")
        c4 = c4 + 1
    end
    assert(c4 == 7, "expected 7 for 4-comp, got " .. c4)

    local c5 = 0
    for e, a, b, c, d, ev in Registry:iterEntities(CompA, CompB, CompC, CompD, CompE) do
        assert(
            a == full[e][1] and b == full[e][2] and c == full[e][3]
            and d == full[e][4] and ev == full[e][5],
            "5-comp order mismatch"
        )
        c5 = c5 + 1
    end
    assert(c5 == 4, "expected 4 for 5-comp, got " .. c5)

    local c6 = 0
    ---@type fun(): Entity|nil, Component, Component, Component, Component, Component, Component
    local iter6 = Registry:iterEntities(CompA, CompB, CompC, CompD, CompE, CompF)
    for e, a, b, c, d, ev, f in iter6 do
        assert(
            a == full[e][1] and b == full[e][2] and c == full[e][3]
            and d == full[e][4] and ev == full[e][5] and f == full[e][6],
            "6-comp order mismatch"
        )
        c6 = c6 + 1
    end
    assert(c6 == 2, "expected 2 for 6-comp, got " .. c6)
    assert(#handles == 30)
end)

--------------------------------------------------------------------------------
-- 4. Swap-remove safety during iteration
--------------------------------------------------------------------------------
runTest("swap-remove safety during single-component iteration", function()
    ---@type Entity[]
    local handles = {}
    for i = 1, 20 do
        local e = Registry:createEntity()
        handles[i] = e
        Registry:add(e, CompA(i))
    end

    ---@type table<integer, boolean>
    local visited = {}
    for e, a in Registry:iterEntities(CompA) do
        local aTag = (a --[[@as TestTagComponent]]).tag --[[@as integer]]
        assert(not visited[aTag], "visited entity twice during swap-remove: " .. tostring(aTag))
        visited[aTag] = true
        if aTag % 2 == 0 then
            Registry:remove(e, CompA)
        end
    end

    for i = 1, 20 do
        assert(visited[i], "missed entity " .. i .. " during single-component swap-remove")
    end

    local remaining = 0
    for _, a in Registry:iterEntities(CompA) do
        assert(((a --[[@as TestTagComponent]]).tag --[[@as integer]]) % 2 == 1, "even component should have been removed")
        remaining = remaining + 1
    end
    assert(remaining == 10, "expected 10 remaining, got " .. remaining)
    assert(#handles == 20)
end)

runTest("swap-remove safety during multi-component iteration and full drain", function()
    ---@type Entity[]
    local handles = {}
    for i = 1, 15 do
        local e = Registry:createEntity()
        handles[i] = e
        Registry:add(e, CompA(i))
        if i <= 10 then
            Registry:add(e, CompB(i))
        end
    end

    -- Destroy every matched entity during multi-component iteration (drains driver to 0)
    ---@type table<integer, boolean>
    local visited = {}
    local count = 0
    for e, a, b in Registry:iterEntities(CompA, CompB) do
        local aTag = (a --[[@as TestTagComponent]]).tag --[[@as integer]]
        local bTag = (b --[[@as TestTagComponent]]).tag --[[@as integer]]
        assert(aTag == bTag, "mismatched components on entity")
        assert(not visited[aTag], "duplicate visit during multi-comp destroy")
        visited[aTag] = true
        count = count + 1
        Registry:destroyEntity(e)
    end
    assert(count == 10, "expected 10 destroyed, got " .. count)
    for i = 1, 10 do
        assert(visited[i], "missed entity " .. i .. " during multi-component destroy")
    end

    local afterMulti = 0
    for _ in Registry:iterEntities(CompA, CompB) do afterMulti = afterMulti + 1 end
    assert(afterMulti == 0, "expected 0 after draining CompB")

    local afterA = 0
    for _ in Registry:iterEntities(CompA) do afterA = afterA + 1 end
    assert(afterA == 5, "expected 5 CompA-only entities left, got " .. afterA)
    assert(#handles == 15)
end)

runTest("index clamping when multiple elements are removed per step", function()
    ---@type Entity[]
    local handles = {}
    for i = 1, 10 do
        local e = Registry:createEntity()
        handles[i] = e
        Registry:add(e, CompA(i))
        Registry:add(e, CompB(i))
    end

    -- On first step, remove several entities from the driver storage so #dense shrinks sharply.
    local steps = 0
    for e in Registry:iterEntities(CompA, CompB) do
        steps = steps + 1
        if steps == 1 then
            for j = 1, 6 do
                if handles[j] ~= e then
                    Registry:remove(handles[j], CompB)
                end
            end
        end
        Registry:remove(e, CompB)
    end

    local remaining = 0
    for _ in Registry:iterEntities(CompA, CompB) do remaining = remaining + 1 end
    assert(remaining == 0, "expected all CompB removed without error")
end)

--------------------------------------------------------------------------------
-- 5. Regression: no coroutine usage & zero LuaJIT trace aborts under jit.v
--------------------------------------------------------------------------------
runTest("regression: Registry:iterEntities does not use a coroutine", function()
    local e = Registry:createEntity()
    Registry:add(e, CompA(1))
    Registry:add(e, CompB(2))

    local iter1 = Registry:iterEntities(CompA)
    local info1 = debug.getinfo(iter1, "S")
    assert(info1.what == "Lua", "1-comp iterator must be a plain Lua closure, got: " .. tostring(info1.what))

    local iter2 = Registry:iterEntities(CompA, CompB)
    local info2 = debug.getinfo(iter2, "S")
    assert(info2.what == "Lua", "2-comp iterator must be a plain Lua closure, got: " .. tostring(info2.what))

    -- Also verify Registry.lua source for iterEntities has no coroutine.wrap / yield
    local f = assert(io.open(repoRoot .. "/script/Core/ECS/Registry.lua", "r"))
    local src = assert(f:read("*a")) --[[@as string]]
    f:close()
    ---@type string|nil
    local iterBody = src:match("function Registry:iterEntities%(.-%)(.-)\nend")
    assert(iterBody, "could not locate Registry:iterEntities in Registry.lua")
    assert(not iterBody:find("coroutine%.wrap"), "Registry:iterEntities must not use coroutine.wrap")
    assert(not iterBody:find("coroutine%.yield"), "Registry:iterEntities must not use coroutine.yield")
    assert(not iterBody:find("%bpairs%b()"), "Registry:iterEntities must not use pairs()")
end)

runTest("regression: storage.dense has no __len metamethod (LUA52COMPAT JIT safety)", function()
    local e = Registry:createEntity()
    Registry:add(e, CompA(1))
    Registry:add(e, CompB(2))

    for _, compType in ipairs({ CompA, CompB }) do
        local storage = Registry.components[compType]
        assert(storage and storage.dense, "expected dense storage to exist")
        local mt = getmetatable(storage.dense)
        assert(
            not (mt and mt.__len),
            "storage.dense must not have a __len metamethod (causes O(N) pairs() scans and JIT trace aborts under LUA52COMPAT)"
        )
        assert(#storage.dense == 1, "expected native #storage.dense == 1")
    end
end)

runTest("regression: zero LuaJIT trace aborts in Registry:iterEntities under jit.v", function()
    ---@type Entity[]
    local handles = {}
    for i = 1, 500 do
        local e = Registry:createEntity()
        handles[i] = e
        Registry:add(e, CompA(i))
        if i <= 400 then Registry:add(e, CompB(i)) end
        if i <= 300 then Registry:add(e, CompC(i)) end
        if i <= 250 then Registry:add(e, CompD(i)) end
        if i <= 200 then Registry:add(e, CompE(i)) end
    end

    local traceLog = os.tmpname()
    jit.flush()
    jitv.on(traceLog)

    local acc1, acc2, acc3, acc4, acc5 = 0, 0, 0, 0, 0
    for _, a in Registry:iterEntities(CompA) --[[@as fun(): Entity?, TestTagComponent?]] do
        acc1 = acc1 + a.tag
    end
    for _, a, b in Registry:iterEntities(CompA, CompB) --[[@as fun(): Entity?, TestTagComponent?, TestTagComponent?]] do
        acc2 = acc2 + a.tag + b.tag
    end
    for _, a, b, c in Registry:iterEntities(CompA, CompB, CompC) --[[@as fun(): Entity?, TestTagComponent?, TestTagComponent?, TestTagComponent?]] do
        acc3 = acc3 + a.tag + b.tag + c.tag
    end
    for _, a, b, c, d in Registry:iterEntities(CompA, CompB, CompC, CompD) --[[@as fun(): Entity?, TestTagComponent?, TestTagComponent?, TestTagComponent?, TestTagComponent?]] do
        acc4 = acc4 + a.tag + b.tag + c.tag + d.tag
    end
    for _, a, b, c, d, ev in Registry:iterEntities(CompA, CompB, CompC, CompD, CompE) --[[@as fun(): Entity?, TestTagComponent?, TestTagComponent?, TestTagComponent?, TestTagComponent?, TestTagComponent?]] do
        acc5 = acc5 + a.tag + b.tag + c.tag + d.tag + ev.tag
    end
    local acc = acc1 + acc2 + acc3 + acc4 + acc5

    jitv.off()
    assert(acc > 0)
    assert(#handles == 500)

    local f = assert(io.open(traceLog, "r"))
    local logContent = assert(f:read("*a")) --[[@as string]]
    f:close()
    os.remove(traceLog)

    -- Building an iterator makes a closure (bytecode FNEW), which LuaJIT never
    -- compiles. That runs once a query, but call counters are shared by address,
    -- so now and then it is taken for hot. Only such a trace, one that begins
    -- at a `function Registry:...` line, is let through: a closure made while
    -- iterating begins in the step function.
    ---@type table<string, boolean>
    local builders = {}
    local lineNo = 0
    for source in io.lines(repoRoot .. "/script/Core/ECS/Registry.lua") do
        lineNo = lineNo + 1
        if source:find("^function Registry:") then builders[tostring(lineNo)] = true end
    end
    local FNEW = 51

    ---@type string[]
    local aborts = {}
    local compiled = 0
    for line in logContent:gmatch("[^\r\n]+") do
        ---@cast line string
        if line:find("^%[TRACE%s+%d+") then
            compiled = compiled + 1
        elseif line:find("^%[TRACE%s+%-%-%-") and line:find("Registry%.lua")
            and not (builders[line:match("Registry%.lua:(%d+) %-%-") or ""] and line:find("NYI: bytecode " .. FNEW .. " at", 1, true)) then
            aborts[#aborts + 1] = line
        end
    end

    assert(compiled > 0, "expected LuaJIT traces to compile, got 0:\n" .. logContent)
    assert(
        #aborts == 0,
        "found LuaJIT trace aborts inside Registry.lua:\n" .. table.concat(aborts, "\n")
    )
end)

print(string.format("\nALL %d Registry:iterEntities tests PASSED.", passed))

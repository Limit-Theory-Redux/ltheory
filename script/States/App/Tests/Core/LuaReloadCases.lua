-- The cases of `LuaReloadTest`: each writes a scratch script, loads it, edits it on disk and checks what the
-- running code does then. They need the reloader and an event bus only, no scene.
local LuaReload = require("Core.Reload.LuaReload")

---@class LuaReloadCases
---@field dir string Where the scratch scripts are written, ending in "script/" (it is on `package.path`)
local LuaReloadCases = {}

---@param name string "ReloadScratch/Foo.lua"
---@param text string
function LuaReloadCases:write(name, text)
    local file = assert(io.open(self.dir .. name, "wb"))
    file:write(text)
    file:close()
end

---Saves an edit and has the reloader take it now.
---@return ReloadReport
function LuaReloadCases:save(name, text)
    self:write(name, text)
    local reports = LuaReload:check()
    assert(#reports == 1, name .. ": expected one report, got " .. #reports)
    return reports[1]
end

---@return ReloadReport
function LuaReloadCases:edit(name, text)
    local report = self:save(name, text)
    assert(report.ok, tostring(report.error))
    return report
end

local function equal(what, got, expected)
    if got ~= expected then
        error(string.format("%s: got %s, expected %s", what, tostring(got), tostring(expected)), 2)
    end
end

local function noted(report, pattern)
    for _, text in ipairs(report.notes) do
        if text:find(pattern) then return true end
    end
    return false
end

local cases = {}
LuaReloadCases.cases = cases

cases[1] = { "a method swapped, its state kept", function(self)
    local text = [[
        local STEP = 1
        local calls = 0
        local cache = {}
        local Counter = Class("Counter", function(self, n) self.n = n end)
        local function step(n) return n + STEP end
        function Counter:tick()
            calls = calls + 1
            cache[#cache + 1] = calls
            self.n = step(self.n)
            return self.n, calls, #cache
        end
        return Counter
    ]]
    self:write("ReloadScratch/Counter.lua", text)
    local Counter = require("ReloadScratch.Counter")
    local counter = Counter(10)
    local held = counter.tick
    for _ = 1, 200 do counter:tick() end -- long enough to be compiled, with STEP in the code
    equal("before", counter.n, 210)

    self:edit("ReloadScratch/Counter.lua", (text:gsub("STEP = 1", "STEP = 5")))
    equal("the class stays", require("ReloadScratch.Counter"), Counter)
    local n, calls, cached = counter:tick()
    equal("the changed constant", n, 215)
    equal("the counter kept", calls, 201)
    equal("the table kept", cached, 201)
    assert(counter.tick ~= held, "the method is a new function")
    local loop = 0
    for _ = 1, 200 do loop = counter:tick() end
    equal("compiled again with the new constant", loop, 1215)

    local report = self:edit("ReloadScratch/Counter.lua",
        (text:gsub("STEP = 1", "STEP = 5"):gsub("return self%.n, calls, #cache", "return -self.n, calls, #cache")))
    equal("one method changed", table.concat(report.functions, " "), "Counter.tick")
    equal("a second edit", (counter:tick()), -1220)
end }

cases[2] = { "a system's callback swapped", function(self)
    local text = [[
        local ReloadSystem = Class("ReloadSystem", function(self)
            self:registerVars()
            self:registerEvents()
        end)
        function ReloadSystem:registerVars()
            self.frames = 0
            self.rate = 2
        end
        function ReloadSystem:registerEvents()
            EventBus:subscribe(Event.PreSim, self, self.onPreSim)
        end
        function ReloadSystem:onPreSim() self.frames = self.frames + self.rate end
        function ReloadSystem:onSim() self.sims = (self.sims or 0) + 1 end
        return ReloadSystem()
    ]]
    self:write("ReloadScratch/System.lua", text)
    local system = require("ReloadScratch.System")
    local function tunnels()
        local list = {}
        for id, owner in pairs(EventTunnelOwners) do
            if rawequal(owner, system) then list[#list + 1] = id end
        end
        table.sort(list)
        return list
    end
    local function frame()
        for _, id in ipairs(tunnels()) do EventTunnels[id](nil) end
    end
    frame()
    equal("before", system.frames, 2)

    local edited = text:gsub("self%.frames %+ self%.rate", "self.frames + 10 * self.rate")
    self:edit("ReloadScratch/System.lua", edited)
    equal("the system stays", require("ReloadScratch.System"), system)
    equal("one subscription", #tunnels(), 1)
    frame()
    equal("the new callback on the kept state", system.frames, 22)

    -- The constructor's own values: the changed one is taken, the state isn't reset.
    edited = edited:gsub("rate = 2", "rate = 3\n self.extra = 'new'")
    self:edit("ReloadScratch/System.lua", edited)
    equal("the state kept", system.frames, 22)
    equal("the changed field", system.rate, 3)
    equal("the added field", system.extra, "new")
    equal("still one subscription", #tunnels(), 1)

    edited = edited:gsub("self%.onPreSim%)", "self.onPreSim)\nEventBus:subscribe(Event.Sim, self, self.onSim)")
    self:edit("ReloadScratch/System.lua", edited)
    equal("the added subscription", #tunnels(), 2)
    frame()
    equal("the added callback runs", system.sims, 1)
    equal("the first one runs once", system.frames, 52)
end }

cases[3] = { "functions held by other files", function(self)
    self:write("ReloadScratch/Lib.lua", "local Lib = {}\nfunction Lib.scale(x) return x * 2 end\nreturn Lib\n")
    self:write("ReloadScratch/User.lua", [[
        local scale = require("ReloadScratch.Lib").scale
        local handlers = { scale }
        local byFunction = { [scale] = "scale" }
        return { run = function(x) return scale(x), handlers[1](x), byFunction[require("ReloadScratch.Lib").scale] end }
    ]])
    local User = require("ReloadScratch.User")
    equal("before", (User.run(3)), 6)
    self:edit("ReloadScratch/Lib.lua", "local Lib = {}\nfunction Lib.scale(x) return x * 7 end\nreturn Lib\n")
    local a, b, c = User.run(3)
    equal("another file's local", a, 21)
    equal("a table of handlers", b, 21)
    equal("a table keyed by it", c, "scale")
end }

cases[4] = { "a file that doesn't load is ignored", function(self)
    local text = "local M = { n = 1 }\nfunction M.get() return M.n end\nreturn M\n"
    self:write("ReloadScratch/Broken.lua", text)
    local M = require("ReloadScratch.Broken")
    M.n = 5
    local report = self:save("ReloadScratch/Broken.lua", "local M = { n = 1 \nfunction M.get( return end\n")
    equal("a syntax error is reported", report.ok, false)
    assert(next(LuaReload.errors) ~= nil, "the error is kept for the banner")
    equal("the old code runs", M.get(), 5)
    report = self:save("ReloadScratch/Broken.lua",
        "local M = {}\nM.gone = nil + 1\nfunction M.get() return 0 end\nreturn M\n")
    equal("an error while loading is reported", report.ok, false)
    equal("the old code still runs", M.get(), 5)
    self:edit("ReloadScratch/Broken.lua", (text:gsub("return M%.n", "return M.n * 2")))
    equal("the mended file is taken", M.get(), 10)
    equal("the error is gone", next(LuaReload.errors), nil)
end }

cases[5] = { "a config file", function(self)
    local text = [[
        Config.reloadScratch = {
            speed = 10,
            limits = { low = 1, high = 9 },
            steps = { 1, 2, 3 },
        }
    ]]
    self:write("Config/ReloadScratch.lua", text)
    dofile(self.dir .. "Config/ReloadScratch.lua")
    local held, limits = Config.reloadScratch, Config.reloadScratch.limits
    self:write("ReloadScratch/Taker.lua", "local speed = " .. [[Config.reloadScratch.speed
return { speed = function() return speed end }
]])
    local Taker = require("ReloadScratch.Taker")
    limits.low = 4 -- set while running
    local other = Config.render
    self:edit("Config/ReloadScratch.lua", (text:gsub("speed = 10", "speed = 25"):gsub("high = 9", "high = 12, mid = 5")
        :gsub("1, 2, 3 ", "1, 2 ")))
    equal("the table stays", Config.reloadScratch, held)
    equal("the changed value", held.speed, 25)
    equal("a changed value further in", limits.high, 12)
    equal("an added value", limits.mid, 5)
    equal("a value set while running stays", limits.low, 4)
    equal("a shorter list", #held.steps, 2)
    equal("other configs stay", Config.render, other)
    equal("a file that took the value at load", Taker.speed(), 25)
end }

cases[6] = { "closures made while running", function(self)
    local text = [[
        local total = 0
        local M = {}
        function M.make() return function() total = total + 1 return "old", total end end
        function M.total() return total end
        return M
    ]]
    self:write("ReloadScratch/Closures.lua", text)
    local M = require("ReloadScratch.Closures")
    local made = M.make()
    made()
    LuaReloadCases.heldClosure = made
    text = text:gsub('"old"', '"new"')
    local report = self:edit("ReloadScratch/Closures.lua", text)
    equal("nothing is left out", #report.notes, 0)
    made = LuaReloadCases.heldClosure
    equal("the closure held", (made()), "new")
    equal("it shares the file's locals", M.total(), 2)
    equal("one made now", (M.make()()), "new")

    -- A closure that needs a variable of its maker that it doesn't have stays as it is.
    text = text:gsub("function M%.make%(%) ", "function M.make(step) step = step or 1 ")
        :gsub("total %+ 1", "total + step")
    report = self:edit("ReloadScratch/Closures.lua", text)
    equal("it says so", noted(report, "keeps the old code"), true)
    LuaReloadCases.heldClosure()
    equal("the old code", M.total(), 4)
    M.make(10)()
    equal("one made now takes it", M.total(), 14)
    LuaReloadCases.heldClosure = nil
end }

cases[10] = { "a view: closures over an object's own variables", function(self)
    local text = [[
        local SCALE = 1
        local function draw(self, dt) return self.name .. SCALE .. dt end
        return function(name)
            local self = { name = name, clicks = 0 }
            local hot = false
            self.render = function(dt) return draw(self, dt), hot end
            self.onClick = function() self.clicks = self.clicks + 1 hot = true end
            return self
        end
    ]]
    self:write("ReloadScratch/View.lua", text)
    local views = { require("ReloadScratch.View")("a"), require("ReloadScratch.View")("b") }
    LuaReloadCases.views = views
    views[1].onClick()
    text = text:gsub("return draw%(self, dt%), hot", 'return "<" .. draw(self, dt) .. SCALE .. ">", hot')
    local report = self:edit("ReloadScratch/View.lua", text)
    equal("nothing is left out", #report.notes, 0)
    local a, hot = views[1].render(5)
    equal("the new render, with a local of the file it didn't use before", a, "<a151>")
    equal("the view's own variable", hot, true)
    equal("the other view", (views[2].render(6)), "<b161>")
    views[2].onClick()
    equal("its other closures share the variable", select(2, views[2].render(6)), true)
    -- A closure more, and lines moved.
    text = "\n\n" .. text:gsub("self%.onClick =", "self.onOver = function() hot = 'over' end\nself.onClick =")
        :gsub("clicks %+ 1", "clicks + 10")
    self:edit("ReloadScratch/View.lua", text)
    views[1].onClick()
    equal("the closure after the added one", views[1].clicks, 11)
    LuaReloadCases.views = nil
end }

cases[11] = { "a registry that takes an id once", function(self)
    self:write("ReloadScratch/Once.lua", [[
        local Once = {}
        local kinds, order, count = {}, {}, 0
        function Once.define(kind)
            assert(not kinds[kind.id], "a repeated id")
            count = count + 1
            kind.order = count
            kinds[kind.id] = kind
            order[#order + 1] = kind.id
        end
        function Once.get(id) return kinds[id], #order, count end
        return Once
    ]])
    local text = [[
        local Once = require("ReloadScratch.Once")
        Once.define({ id = "one", size = 1, draw = function() return "one" end })
        Once.define({ id = "plain", size = 3 })
    ]]
    self:write("ReloadScratch/Kinds.lua", text)
    require("ReloadScratch.Kinds")
    local Once = require("ReloadScratch.Once")
    local one = Once.get("one")
    text = text:gsub("size = 1", "size = 2"):gsub('return "one"', 'return "uno"')
        .. 'Once.define({ id = "two", draw = function() return "two" end })\n'
    local report = self:edit("ReloadScratch/Kinds.lua", text)
    local kind, ids = Once.get("one")
    equal("the entry stays", kind, one)
    equal("its value", one.size, 2)
    equal("its function", one.draw(), "uno")
    equal("its number", one.order, 1)
    equal("one without functions", Once.get("plain").order, 2)
    equal("the added one", Once.get("two") and Once.get("two").draw(), "two")
    equal("the list of ids", ids, 3)
    equal("nothing is left out", #report.notes, 0)

    -- One taken out again.
    self:edit("ReloadScratch/Kinds.lua", (text:gsub("Once%.define%({ id = \"two\"[^\n]*\n", "")))
    kind, ids = Once.get("two")
    equal("the one taken out", kind, nil)
    equal("the list without it", ids, 2)
end }

cases[7] = { "a changed constructor", function(self)
    local text = [[
        local Thing = Class("Thing", function(self) self.size = 1 end)
        function Thing:get() return self.size end
        return Thing
    ]]
    self:write("ReloadScratch/Thing.lua", text)
    local Thing = require("ReloadScratch.Thing")
    local before = Thing()
    local report = self:edit("ReloadScratch/Thing.lua", (text:gsub("self%.size = 1", "self.size = 2")))
    equal("it says that existing objects stay", noted(report, "objects that exist"), true)
    equal("an object that exists", before:get(), 1)
    equal("an object made now", Thing():get(), 2)
end }

cases[8] = { "definitions in a registry", function(self)
    self:write("ReloadScratch/Registry.lua", [[
        local Registry = { _definitions = {}, _order = {} }
        function Registry:new(id, definition)
            if self._definitions[id] then return self._definitions[id] end
            definition.id = id
            self._definitions[id] = definition
            table.insert(self._order, id)
            return definition
        end
        function Registry:get(id) return self._definitions[id] end
        return Registry
    ]])
    local text = [[
        local Registry = require("ReloadScratch.Registry")
        Registry:new(1, { name = "one", damage = 10 })
        Registry:new(2, { name = "two", damage = 20, base = Registry:get(1) })
    ]]
    self:write("ReloadScratch/Defs.lua", text)
    local Registry = require("ReloadScratch.Registry")
    require("ReloadScratch.Defs")
    local two = Registry:get(2)
    self:edit("ReloadScratch/Defs.lua", (text:gsub("damage = 20", "damage = 33") .. [[
        Registry:new(3, { name = "three" })
    ]]))
    equal("the definition stays", Registry:get(2), two)
    equal("the changed value", two.damage, 33)
    equal("the added one", Registry:get(3) and Registry:get(3).name, "three")
    equal("the order", #Registry._order, 3)
end }

cases[9] = { "a file that writes to another module", function(self)
    self:write("ReloadScratch/Base.lua", [[
        local Base = Class("Base", function(self) end)
        function Base:draw() return "base" end
        return Base
    ]])
    local text = [[
        local App = require("ReloadScratch.Base")
        local count = 0
        function App:draw() count = count + 1 return "app", count end
        return App
    ]]
    self:write("ReloadScratch/App.lua", text)
    local App = require("ReloadScratch.App")
    local app = App()
    app:draw()
    self:edit("ReloadScratch/App.lua", (text:gsub('"app"', '"edited"')))
    local what, count = app:draw()
    equal("the method", what, "edited")
    equal("its local", count, 2)
end }

---Runs every case.
---@param dir string A folder of its own, ending in "script/"
---@return integer passed
function LuaReloadCases:run(dir)
    self.dir = dir
    local path = package.path
    package.path = dir .. "?.lua;" .. path
    local passed, failure = 0, nil
    for _, case in ipairs(cases) do
        local ok, err = xpcall(case[2], debug.traceback, self)
        Log.Info("LuaReloadTest: %s %s", ok and "ok  " or "FAIL", case[1])
        if ok then
            passed = passed + 1
        else
            failure = failure or err
        end
    end
    package.path = path
    if failure then error(failure, 0) end
    return passed
end

return LuaReloadCases

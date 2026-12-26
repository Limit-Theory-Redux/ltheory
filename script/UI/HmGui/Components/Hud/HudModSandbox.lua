-- Running a mod's HUD element code fenced in (HudMods). The fence keeps an
-- honest mod in its lane; it is no vault against a hostile one, and a mod can
-- still hang or slow the game, which is why mods are off until the player
-- turns them on.
--
-- The code (element.lua) runs as text, never compiled Lua, with only these
-- globals: Lua's own basics (pairs, ipairs, type, tostring, pcall, ...), copies
-- of `math`, `string` and `table`, `Color` and `Colors` (the HUD's colours,
-- HudModKit), and `log(format, ...)`. No files, no `require`, no `os`, `io`,
-- `ffi`, `debug` or the game's globals. It returns the element's code:
--
--   return {
--       new = function()              -- makes one element: a table with `draw`
--           local element = {}
--           function element:update(feeds, dt) end   -- each frame, before it draws (optional)
--           function element:hasNews() end            -- news of its own, for a popup (optional)
--           function element:draw(view, p) end        -- p: its painter (HudModKit)
--           return element
--       end,
--   }
--
-- An element's `state` holds its fields (`self.state.color()`), as a built-in's
-- does. Its `feeds` hold only the feeds its manifest `reads`, read-only, with
-- `feeds.time` and `feeds:since(event)` for the events its manifest has as
-- `news` (`math.huge` for any other). The first error any of its functions
-- raises is caught and reported (`failed`), and the element type does nothing
-- more until it's loaded again.

local HudModKit = require("UI.HmGui.Components.Hud.HudModKit")

local HudModSandbox = {}

local BASICS = {
    "assert", "error", "ipairs", "next", "pairs", "pcall", "rawequal", "select", "setmetatable", "tonumber",
    "tostring", "type", "unpack", "xpcall",
}

local function copyOf(lib, leave)
    local copy = {}
    for key, value in pairs(lib) do
        if not (leave and leave[key]) then copy[key] = value end
    end
    return copy
end

--- The globals of element type `id`'s code (see the top).
---@param id string
---@return table
function HudModSandbox.environment(id)
    local env = {}
    for _, name in ipairs(BASICS) do env[name] = _G[name] end
    env.math, env.table = copyOf(math), copyOf(table)
    env.string = copyOf(string, { dump = true })
    env.Color, env.Colors = Color, HudModKit.colors()
    env.log = function(fmt, ...) Log.Info("mod %s: %s", id, string.format(tostring(fmt), ...)) end
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        Log.Info("mod %s: %s", id, table.concat(parts, " "))
    end
    env._G = env
    return env
end

--- Runs the Lua text `text` fenced in `env`, named `name` in its errors
--- ("name:line: ..."): what it returns, or nil and why.
---@param text string
---@param name string
---@param env table
---@return any|nil result
---@return string|nil problem
function HudModSandbox.run(text, name, env)
    if text:byte(1) == 27 then return nil, name .. ": compiled Lua; a mod's code is text" end
    local chunk, problem = load(text, "@" .. name, "t")
    if not chunk then return nil, tostring(problem) end
    setfenv(chunk, env)
    local ok, result = pcall(chunk)
    if not ok then return nil, tostring(result) end
    return result
end

local function refuse() error("the HUD feeds are read-only", 2) end

--- `t` seen through a read-only table, its tables too; proxies are kept in
--- `cache` while they're in use.
local function readOnly(t, cache)
    if type(t) ~= "table" then return t end
    local proxy = cache[t]
    if proxy then return proxy end
    proxy = setmetatable({}, {
        __index = function(_, key) return readOnly(t[key], cache) end,
        __newindex = refuse,
        __len = function() return #t end,
        __pairs = function()
            return function(_, key)
                local k, v = next(t, key)
                return k, readOnly(v, cache)
            end, proxy, nil
        end,
        __ipairs = function()
            return function(_, i)
                local v = t[i + 1]
                if v ~= nil then return i + 1, readOnly(v, cache) end
            end, proxy, 0
        end,
    })
    cache[t] = proxy
    return proxy
end

--- A function that gives the HUD feeds `feeds` as an element type that reads
--- `reads` and has the events `news` sees them (see the top).
---@param reads string[]
---@param news string[]
---@return fun(feeds: HudFeeds): table
local function feedsFor(reads, news)
    local allowed, events, source = {}, {}, nil
    for _, name in ipairs(reads) do allowed[name] = true end
    for _, name in ipairs(news) do events[name] = true end
    local cache = setmetatable({}, { __mode = "kv" })
    local function since(_, name)
        if not events[name] then return math.huge end
        return source:since(name)
    end
    local view = setmetatable({}, {
        __index = function(_, key)
            if key == "since" then return since end
            if key == "time" then return source.time end
            if allowed[key] then return readOnly(source[key], cache) end
            return nil
        end,
        __newindex = refuse,
    })
    return function(feeds)
        source = feeds
        return view
    end
end

local function noop() end

--- The constructor (`new`) HudElement.define takes for a mod's element type:
--- each element it makes runs `code` fenced in (see the top) and draws at
--- its size (its text size when `sizedBy` is "text"). `failed(problem)` is
--- called once, with the first error; from then on its elements do nothing.
---@param code table what the element's code returned
---@param reads string[] the feeds it reads
---@param news string[] the events it has news of
---@param sizedBy string
---@param failed fun(problem: string)
---@return fun(): table
function HudModSandbox.constructor(code, reads, news, sizedBy, failed)
    local broken = false
    local seen = feedsFor(reads, news)
    local function fail(problem)
        if broken then return end
        broken = true
        failed(tostring(problem))
    end
    return function()
        local ok, inner = pcall(code.new)
        if ok and (type(inner) ~= "table" or type(inner.draw) ~= "function") then
            ok, inner = false, "new() returned no element with a draw function"
        end
        if not ok then
            fail(inner)
            return { update = noop, draw = noop }
        end
        local painter = HudModKit.painter()
        local element = {}
        function element:update(feeds, dt)
            if broken or not inner.update then return end
            inner.state = self.state
            local done, problem = pcall(inner.update, inner, seen(feeds), dt)
            if not done then fail(problem) end
        end
        if inner.hasNews then
            function element:hasNews()
                if broken then return false end
                local done, has = pcall(inner.hasNews, inner)
                if not done then fail(has) end
                return done and has == true
            end
        end
        function element:draw(view)
            if broken or view.alpha <= 0 then return end
            inner.state = self.state
            Gui:beginStackContainer()
            Gui:setClipping(false)
            painter.beginFrame(view,view.s * (sizedBy == "text" and view.textSize or view.size))
            local done, problem = pcall(inner.draw, inner, view, painter.api)
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
            if not done then fail(problem) end
        end
        return element
    end
end

return HudModSandbox

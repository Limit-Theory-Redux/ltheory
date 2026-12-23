--[[----------------------------------------------------------------------------
  test-relief-feed: relief appeals go onto the market news feed (and the
  Relief tab), not into the player's log, which they used to flood:
    1. A new appeal is on the feed and not logged
    2. An appeal met by others is on the feed and not logged
    3. Other market news is still logged

  Usage:
      luajit tools/tests/test-relief-feed.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-relief%-feed%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

local passed = 0
local failed = 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.write("FAIL: " .. msg .. "\n")
    end
end

local Relief = require("Modules.Economy.Managers.Relief")
local MarketNews = require("Modules.Economy.Managers.MarketNews")
local Polities = require("Modules.NPC.Polities")
Polities.ownerOf = function(_, _) return { id = 7, isPlayer = false } end

---@type string[]
local logged = {}
local gameRaw = {
    simTime = 100,
    galaxy = { systems = { [3] = { name = "Susenace" } } },
    logMessage = function(_, text, _) logged[#logged + 1] = text end,
}
local game = gameRaw --[[@as Meridian]]

MarketNews:reset()
Relief:reset()

-- 1. A new appeal
local a = assert(Relief:post(game, { kind = "blockade", systemId = 3, label = "Vanguard Terminus", need = 4, severity = 0.5 }))
check(#MarketNews.items == 1 and MarketNews.items[1].text:find("Relief appeal from Vanguard Terminus", 1, true) ~= nil,
    "a new appeal is on the market news feed")
check(#logged == 0, "a new appeal is not logged (got " .. tostring(logged[1]) .. ")")

-- 2. Met by others: rivals filled all of it
Polities.influence = function() end
a.rivals = 1
Relief:check(game, a)
check(#Relief.appeals == 0, "the met appeal is closed")
check(#MarketNews.items == 2 and MarketNews.items[2].text:find("met by others", 1, true) ~= nil,
    "an appeal met by others is on the feed")
check(#logged == 0, "an appeal met by others is not logged")

-- 3. Other news still logs
MarketNews:post(game, 3, "Ore glut in Susenace.", nil)
check(#logged == 1 and logged[1] == "Ore glut in Susenace.", "other market news is still logged")

io.write(string.format("test-relief-feed: %d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end

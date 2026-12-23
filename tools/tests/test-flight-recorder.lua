--[[----------------------------------------------------------------------------
  test-flight-recorder: the death screen's account of the fight
  (Modules/Constructs/Systems/FlightRecorder.lua):
    1. A fight: opens fire, shields down, hull thresholds, hull breach, with
       times before the end, damage taken/dealt and the fight's length
    2. Only the last 12 s is shown, at most MAX_LINES lines
    3. A quiet spell ends a fight: an old fight is not reported
    4. No fight (a collision): no recorder

  Usage:
      luajit tools/tests/test-flight-recorder.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-flight%-recorder%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local FR = require("Modules.Constructs.Systems.FlightRecorder")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1; io.write("FAIL: " .. msg .. "\n") end
end

---@param now number
---@param shield number|nil
---@param hull number
---@param killed boolean|nil
local function hitMe(now, shield, hull, killed)
    FR:hit(now, { incoming = true, attacker = "Crooked Nettle", weapon = "Pulse Cannon", damage = 100,
        shield = shield, hull = hull, killed = killed or false })
end

-- 1. A fight
FR:reset()
FR:hit(100, { incoming = false, damage = 250, hull = 1, killed = false })
hitMe(101, 0.6, 1.0)
hitMe(103, 0.0, 1.0)
hitMe(105, 0.0, 0.7)
hitMe(107, 0.0, 0.45)
hitMe(108, 0.0, 0.45) -- no new line: still above 25%
hitMe(110, 0.0, 0.0, true)
local s = assert(FR:summary(110), "a fight is reported")
local texts = {}
for _, l in ipairs(s.lines) do texts[#texts + 1] = l.text end
local joined = table.concat(texts, " | ")
check(joined == "Crooked Nettle opens fire | Shields down | Hull 70% | Hull 45% | Hull breach",
    "lines in order (got " .. joined .. ")")
check(math.abs(s.lines[1].t - (-9)) < 1e-9 and s.lines[#s.lines].t == 0, "times count back from the end")
check(s.lines[#s.lines].final == true and s.lines[2].detail == "Pulse Cannon", "breach is final, weapon kept")
check(s.taken == 600 and s.dealt == 250, "damage taken 600, dealt 250 (got " .. s.taken .. ", " .. s.dealt .. ")")
check(s.duration == 10, "the fight lasted 10 s")

-- 2. Window and line cap
FR:reset()
hitMe(0, 0.5, 1.0)   -- opens fire at 0: outside the window at the end
for i = 1, 8 do
    FR:hit(i * 2, { incoming = true, attacker = "Raider " .. i, damage = 10, shield = 0.5, hull = 1, killed = false })
end
hitMe(17, 0.5, 0.0, true)
s = assert(FR:summary(17))
check(#s.lines == FR.MAX_LINES, "at most " .. FR.MAX_LINES .. " lines (got " .. #s.lines .. ")")
local oldest = 0
for _, l in ipairs(s.lines) do oldest = math.min(oldest, l.t) end
check(oldest >= -FR.WINDOW, "nothing older than the window")
check(s.lines[#s.lines].text == "Hull breach", "the breach stays")

-- 3. A quiet spell ends a fight
FR:reset()
hitMe(0, 0.5, 0.9)
check(FR:summary(0 + FR.FIGHT_GAP + 1) == nil, "an old fight is not reported")
hitMe(50, 0.4, 0.9)
s = assert(FR:summary(51))
check(s.taken == 100 and s.lines[1].text == "Crooked Nettle opens fire", "a new fight starts afresh")

-- 4. No fight
FR:reset()
check(FR:summary(5) == nil, "no fight, no recorder")

io.write(string.format("test-flight-recorder: %d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end

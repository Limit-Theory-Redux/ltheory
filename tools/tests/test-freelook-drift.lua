--[[----------------------------------------------------------------------------
  test-freelook-drift: the camera turning round the wreck behind the death
  screen (Modules/Cameras/FreeLook.lua):
    1. Drifting, the view turns at the drift rate and settles a little above
    2. Holding the right button takes over; letting go drifts on from there
    3. No drift (flight): the view eases back behind the ship
    4. reset() stops the drift

  Usage:
      luajit tools/tests/test-freelook-drift.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-freelook%-drift%.lua$")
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

local down = false
local dx = 0
local mouse = {
    isDown = function(_, _) return down end,
    delta = function(_) return { x = dx, y = 0 } end,
}
HeadlessEnv.setGlobal("Input", { mouse = function(_) return mouse end })
HeadlessEnv.setGlobal("Window", { isFocused = function(_) return true end })
HeadlessEnv.setGlobal("MouseControl", { Left = 1, Right = 2 })
HeadlessEnv.setGlobal("GameState", { input = { invertPitch = false } })
HeadlessEnv.setPreload("Input.UIMouse", function() return { overPanel = false, overMarker = false } end)
HeadlessEnv.setPreload("Shared.UserSettings", function() return { mouseSensitivityFactor = function() return 1 end } end)

local FreeLook = require("Modules.Cameras.FreeLook")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1; io.write("FAIL: " .. msg .. "\n") end
end

---@param seconds number
local function run(seconds)
    for _ = 1, math.floor(seconds * 60 + 0.5) do FreeLook.update(1 / 60, true) end
end

-- 1. Drifting
FreeLook.reset()
FreeLook.setDrift(0.1)
run(5)
check(math.abs(FreeLook.yaw - 0.5) < 1e-6, string.format("turned 0.5 rad in 5 s (got %.4f)", FreeLook.yaw))
run(10)
check(FreeLook.pitch > 0.25 and FreeLook.pitch <= 0.3 + 1e-9, string.format("settles a little above (got %.3f)", FreeLook.pitch))
check(FreeLook.active(), "the view is turned")
run(60)
check(FreeLook.yaw >= -math.pi and FreeLook.yaw <= math.pi, "yaw stays within a turn")

-- 2. Held, then let go
FreeLook.reset()
FreeLook.setDrift(0.1)
down, dx = true, 5 -- 0.02 rad a frame: 0.6 in half a second
run(0.5)
local heldYaw = FreeLook.yaw
check(math.abs(heldYaw - 0.6) < 1e-6, string.format("the mouse turns it while held (got %.3f)", heldYaw))
down, dx = false, 0
run(1)
check(math.abs(FreeLook.yaw - (heldYaw + 0.1)) < 1e-6, "let go, it drifts on from there")

-- 3. No drift: eases back
FreeLook.setDrift(0)
run(3)
check(FreeLook.yaw == 0 and FreeLook.pitch == 0, "without drift it eases back behind the ship")

-- 4. reset stops the drift
FreeLook.setDrift(0.1)
FreeLook.reset()
check(FreeLook.drift == 0, "reset stops the drift")

io.write(string.format("test-freelook-drift: %d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end

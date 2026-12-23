--[[----------------------------------------------------------------------------
  test-sensor-model: runs SensorModelTest
  (script/States/App/Tests/SensorModelTest.lua) without the engine: every
  hull's sensor ranges, the reference scene's readings and echoes, and what
  changes over time. A change to the model's numbers fails here until that
  test's reference values are updated with it.

  Usage:
      luajit tools/tests/test-sensor-model.lua

  Exit status 1 on any failed check.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-sensor%-model%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot })
HeadlessEnv.setGlobal("SensorField", require("lib.sensor_field"))
-- The test is a game state; all it needs of one is a class and a way out
HeadlessEnv.setPreload("States.Application", function()
    local Application = Class("Application")
    function Application:quit() end
    return Application
end)

local SensorModelTest = require("States.App.Tests.SensorModelTest")
local test = SensorModelTest()
local ok, err = pcall(test.onInit, test)
if not ok then
    io.stderr:write("FAIL: " .. tostring(err) .. "\n")
    os.exit(1)
end
print("test-sensor-model: passed")

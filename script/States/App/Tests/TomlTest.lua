--[=[
TomlTest: checks the engine's TOML (`Toml.Decode`, `Toml.Encode`), without
drawing.

- Values read back as they were written, and a file written from what was read
  is the same text: tables, arrays of tables, lists of mixed values and nested
  lists all cross between Lua and the engine.
- The layout: keys ordered first, the rest sorted, tables as sections, arrays
  of tables as `[[name]]` sections or one table to a line, numbers and strings
  as people write them.
- TOML as people write it by hand reads, a mistake is named with its line, and
  broken TOML and dates are refused.

Logs "TomlTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]=]

local Application = require('States.Application')

---@class TomlTest: Application
local TomlTest = Subclass("TomlTest", Application)

function TomlTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    -- round trips
    local value = { name = "Cockpit \"A\"\n", list = { 1, 2.5, -3, 0.1, true, false }, nested = { deep = { "x" } },
        none = {}, unicode = "é ✓", ["odd key"] = 1, grid = { { 1, 2 }, { 3 } },
        rows = { { a = 1 }, { a = 2, sub = { b = true } } } }
    local text = Toml.Encode(value)
    local back, problem = Toml.Decode(text or "")
    check(back and not problem, "TOML reads back: " .. tostring(problem))
    check(back and Toml.Encode(back) == text, "TOML writes back the same text")
    check(back and back.name == value.name and back.list[4] == 0.1 and back.list[5] == true
        and back.unicode == value.unicode and back["odd key"] == 1 and back.grid[1][2] == 2 and back.grid[2][1] == 3
        and back.rows[2].sub.b == true and next(back.none) == nil, "TOML values")
    check(Toml.Encode(Toml.Decode("a = {}\nb = []\n")) == "a = []\nb = []\n",
        "an empty table and an empty array both read as an empty table, written as []")

    -- layout
    check(Toml.Encode({ b = 1, a = 2, c = 3 }, { order = { "c" } }) == "c = 3\na = 2\nb = 1\n",
        "ordered keys first, the rest sorted")
    check(Toml.Encode({ rows = { { a = 1 }, { a = 2 } } }, { inline = { "rows" } })
        == "rows = [\n  { a = 1 },\n  { a = 2 },\n]\n", "a listed key's tables go one to a line")
    check(Toml.Encode({ rows = { { a = 1 }, { a = 2 } } }) == "[[rows]]\na = 1\n\n[[rows]]\na = 2\n",
        "an array of tables as [[name]] sections")
    check(Toml.Encode({ x = 1, modes = { fast = { n = 1 } } }) == "x = 1\n\n[modes.fast]\nn = 1\n",
        "a table of tables needs no header of its own")
    check(Toml.Encode({ a = 1920, b = 0.1, c = 1 / 3, d = -2.5, e = 1e20, f = 1e-7 })
        == "a = 1920\nb = 0.1\nc = 0.33333333333333\nd = -2.5\ne = 1e+20\nf = 1e-07\n", "numbers")
    check(Toml.Encode({ s = "tab\there \\ \1" }) == 's = "tab\\there \\\\ \\u0001"\n', "strings escaped")
    check(Toml.Encode({ mix = { 1, "a", true } }) == 'mix = [1, "a", true]\n', "a list of mixed values")

    -- reading
    local hand = Toml.Decode([=[
# a comment
title = 'C:\path'   # a literal string
[server.alpha]
ports = [ 8000, 8_001,
  0x1F42, ]
lines = """
one \
  two"""
point = { x = 1, y.z = 2 }
[[fruit]]
name = "apple"
[[fruit]]
name = "pear"
]=])
    local alpha = hand and hand.server.alpha
    check(hand and hand.title == "C:\\path" and alpha.ports[2] == 8001 and alpha.ports[3] == 8002
        and alpha.lines == "one two" and alpha.point.y.z == 2 and hand.fruit[2].name == "pear",
        "TOML as people write it")
    local _, broken = Toml.Decode("a = 1\nb = \n")
    check(broken and broken:find("line 2"), "a mistake is named with its line: " .. tostring(broken))
    check(Toml.Decode("a = [1, 2") == nil and Toml.Decode("a = 1\na = 2") == nil and Toml.Decode("[t]\n[t]") == nil
        and Toml.Decode("a = 1 x") == nil and Toml.Decode("name = Limited") == nil, "broken TOML refused")
    local _, date = Toml.Decode("when = 1979-05-27")
    check(date and date:find("date"), "a date is refused: " .. tostring(date))
    check((Toml.Decode('a = "\\u00e9"') or {}).a == "é", "\\u escapes")

    Log.Info('TomlTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("TomlTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return TomlTest

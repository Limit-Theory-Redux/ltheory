--[[----------------------------------------------------------------------------
  test-ship-names.lua: the word bank ships and pilots are named from
  (Shared/Generation/ShipNames.lua).

  Usage (from the repository root): luajit tools/tests/test-ship-names.lua
------------------------------------------------------------------------------]]

package.path = "./script/?.lua;./script/?/__init__.lua;./tools/?.lua;" .. package.path

local ShipNames = require("Shared.Generation.ShipNames")

local passed, failed = 0, 0
---@param name string
---@param ok boolean
local function check(name, ok)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. name)
    end
end

--- The words of some lists that are there more than once.
---@param lists string[][]
---@return string
local function repeats(lists)
    ---@type table<string, boolean>
    local seen = {}
    ---@type string[]
    local out = {}
    for _, list in ipairs(lists) do
        for _, word in ipairs(list) do
            if seen[word] then out[#out + 1] = word end
            seen[word] = true
        end
    end
    return table.concat(out, ", ")
end

--- Counts up, so every word is drawn in turn.
local counter = { n = 0 }
---@param lo integer
---@param hi integer
---@return integer
function counter:getInt(lo, hi)
    self.n = self.n + 1
    return lo + self.n % (hi - lo + 1)
end
local rng = counter --[[@as RNG]]

local twice = repeats({ ShipNames.outlawFirst, ShipNames.outlawLast, ShipNames.hulls })
check("no word is on two callsign lists or twice on one: " .. twice, twice == "")
twice = repeats({ ShipNames.givenNames })
check("no given name twice: " .. twice, twice == "")
twice = repeats({ ShipNames.familyNames })
check("no family name twice: " .. twice, twice == "")

---@type table<string, boolean>
local used = {}
local count = 0
for _ = 1, #ShipNames.hulls do
    ShipNames.hull(rng, used)
end
for _ in pairs(used) do count = count + 1 end
check("hull names do not repeat until all are used", count == #ShipNames.hulls)
check("then there is still a name", ShipNames.hull(rng, used) ~= "")

check("a pilot has two names", ShipNames.pilot(rng):match("^%S+ %S+$") ~= nil)
check("a role with no list keeps its label", ShipNames.trade("Station Crew", "12") == "Station Crew")
check("the same ship is always called the same",
    ShipNames.trade("Trader", "48151623") == ShipNames.trade("Trader", "48151623"))
for label, names in pairs(ShipNames.trades) do
    ---@type table<string, boolean>
    local seen = {}
    local kinds = 0
    for seed = 1, 400 do
        local name = ShipNames.trade(label, tostring(seed * 7919))
        if not seen[name] then
            seen[name] = true
            kinds = kinds + 1
        end
    end
    check(label .. ": every word comes up", kinds == #names)
end

print(string.format("test-ship-names: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

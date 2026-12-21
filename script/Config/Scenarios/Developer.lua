-- The developer scenarios (testbeds and showcases): not part of the game.
-- New Game, saves and LTR_SCENARIO know only the game's own scenarios
-- (__init__.lua); these are started by their launch states in
-- States/App/Tests, which tools/testbeds/run.sh (run.ps1 on Windows) start:
--
--   tools/testbeds/run.sh weapons | explosion | sensors | planet | moon

local Developer = {}

---The developer scenario with this id (its file name).
---@param id string
---@return Scenario
function Developer.get(id)
    local scenario = require("Config.Scenarios." .. id) --[[@as Scenario]]
    scenario.id = id
    return scenario
end

return Developer

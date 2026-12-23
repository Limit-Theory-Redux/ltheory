-- The developer scenarios (testbeds and showcases): not part of the game.
-- New Game, saves and LTR_SCENARIO know only the game's own scenarios
-- (__init__.lua); these are started by their launch states in
-- States/App/Tests, which tools/testbeds/run.sh (run.ps1 on Windows) start:
--
--   tools/testbeds/run.sh weapons | explosion | sensors | planet | moon

local Developer = {}

---@class (exact) DeveloperScenarioDef
---@field name string
---@field description string|nil
---@field ruleset Ruleset|nil
---@field orbits boolean|nil
---@field stations boolean|nil
---@field gates boolean|nil
---@field combat boolean|nil
---@field spawnShip (fun(game: Meridian): Position|nil)|nil
---@field setup fun(game: Meridian)|nil
---@field update fun(game: Meridian, dt: number)|nil
---@field postUpdate fun(game: Meridian, dt: number)|nil
---@field onInput fun(game: Meridian, dt: number)|nil
---@field overlayLines (fun(game: Meridian): string[]|nil)|nil
---@field hud UIComponent[]|nil
---@field controls { keys: string, action: string }[]|nil
---@field teardown fun(game: Meridian)|nil

---@type table<string, fun(): DeveloperScenarioDef>
local LOADERS = {
    ExplosionShowcase = function() return require("Config.Scenarios.ExplosionShowcase") end,
    MoonShowcase = function() return require("Config.Scenarios.MoonShowcase") end,
    PlanetShowcase = function() return require("Config.Scenarios.PlanetShowcase") end,
    SensorTestbed = function() return require("Config.Scenarios.SensorTestbed") end,
    WeaponTestbed = function() return require("Config.Scenarios.WeaponTestbed") end,
}

---The developer scenario with this id (its file name).
---@param id string
---@return Scenario
function Developer.get(id)
    local loader = assert(LOADERS[id], "Unknown developer scenario: " .. tostring(id))
    local def = loader()
    ---@type Scenario
    local scenario = {
        id = id,
        name = def.name,
        description = def.description,
        ruleset = def.ruleset,
        orbits = def.orbits,
        stations = def.stations,
        gates = def.gates,
        combat = def.combat,
        spawnShip = def.spawnShip,
        setup = def.setup,
        update = def.update,
        postUpdate = def.postUpdate,
        onInput = def.onInput,
        overlayLines = def.overlayLines,
        hud = def.hud,
        controls = def.controls,
        teardown = def.teardown,
    }
    return scenario
end

return Developer

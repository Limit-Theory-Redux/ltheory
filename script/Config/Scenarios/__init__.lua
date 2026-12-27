-- Scenarios: how a game starts. New Game lists them (in this order) and the
-- game state (LTheoryRedux) builds and runs the one picked: a star system from
-- a ruleset, the player's ship, the stations, and whatever the scenario adds.
-- After that it is the normal game: the player's ship and cameras, the HUD,
-- the pause menu, the maps.
--
-- The startup config loader skips this folder (like Rulesets): scenarios hold
-- code and are only loaded through this list.
--
-- A scenario is a table; every field is optional except `name`:
--
--   name         shown in the New Game list
--   description  one line under the list
--   ruleset      the star system (default: Rulesets.SinglePlanetWithBelt)
--   galaxy       a galaxy ruleset (`Rulesets.Galaxies`): the game generates the galaxy (with New
--                Game's galaxy settings) and starts in its start system, by that system's own ruleset
--                (`ruleset` is not used then). The game keeps it as game.galaxy, the system as
--                game.galaxySystem
--   orbits       planets and moons move along their orbits (default: false)
--   stations     the stations near planets (default: true)
--   spawnShip(game)        where the player's ship starts: a Position, or nil
--                          for the default (next to the belt rock nearest the
--                          first planet)
--   placeShip(game)        moves the ship there once the stations are made: a
--                          Position and a Quat, or nil to leave it where it is
--   setup(game)            spawns the scenario's own things; runs after the
--                          star system, the player's ship and the stations
--   update(game, dt)       each simulation step, before the physics step
--   postUpdate(game, dt)   each simulation step, after the physics step
--   onInput(game, dt)      the scenario's own keys (not while paused or in a map)
--   regenerate(game)       what Regenerate (B) does (default: a new seed, and
--                          everything is built again)
--   overlayLines(game)     the scenario's text (what it shows, its keys): a list
--                          of lines, shown by the HUD under its zone line;
--                          called every frame
--   hud          UI components the HUD draws with its own while the scenario
--                runs (each with its own `visible`); the scenario feeds them,
--                e.g. from `update`
--   signatures   the sensor signature table, instead of the game's: what gives
--                the star system's things their signatures (SensorSignatures)
--   picksSensorTarget  true: the scenario sets the target of the player's
--                ship's sensor itself; else it is what the player targets
--   controls     the scenario's own keys, a group of their own in Settings > Controls:
--                { { keys = "B", action = "New planet" }, ... }
--   teardown(game)         undo what setup changed outside the scene (things
--                          added with `game:addSceneEntity` are removed anyway)
--
-- `game` is the game state. What a scenario uses of it:
--   game.world, game.constructManager, game.seed, game.rng, game.universe,
--   game.planets, game.starEntity, game.playerShip, game.player (the
--   PlayerController), game.weaponCombat (runs armed ships: add a ship's
--   WeaponBattery with game.weaponCombat:addBattery(battery); it is cleared
--   with the scene), game.scenarioData (a table of the scenario's own, new
--   for every start), game:addSceneEntity(entity, options),
--   game:removeSceneEntity(entity), game:setOrbitFocus(entity, distances),
--   game:regenerate().

---@class Scenario
---@field id string the file name, set by this list
---@field name string
---@field description string|nil
---@field ruleset Ruleset|nil
---@field galaxy Ruleset|nil
---@field orbits boolean|nil
---@field stations boolean|nil
---@field spawnShip fun(game: table): Position|nil
---@field placeShip nil|fun(game: table): Position|nil, Quat|nil
---@field setup fun(game: table)|nil
---@field update fun(game: table, dt: number)|nil
---@field postUpdate fun(game: table, dt: number)|nil
---@field onInput fun(game: table, dt: number)|nil
---@field regenerate fun(game: table)|nil
---@field overlayLines fun(game: table): string[]|nil
---@field hud UIComponent[]|nil
---@field signatures SensorSignatureTable|nil
---@field picksSensorTarget boolean|nil
---@field controls { keys: string, action: string }[]|nil
---@field teardown fun(game: table)|nil

local ids = {
    "Galaxy",
    "SinglePlanetWithBelt",
    "StandardSolarSystem",
    "BinaryStarSystem",
    "TrinaryStarSystem",
    "Economy",
    "WeaponTestbed",
    "ExplosionShowcase",
    "DestructionShowcase",
    "SensorTestbed",
    "SpeedFeelTest",
    "ShipSizes",
    "ShipShowcase",
    "StationShowcase",
    "MoonShowcase",
    "PlanetShowcase",
    "PhysicsTest",
    "CameraTest",
}

---@type Scenario[]
local Scenarios = {}
for i, id in ipairs(ids) do
    local scenario = require("Config.Scenarios." .. id)
    scenario.id = id
    Scenarios[i] = scenario
end

---The scenario with this id (its file name), or nil.
---@param id string|nil
---@return Scenario|nil
function Scenarios.find(id)
    for _, scenario in ipairs(Scenarios) do
        if scenario.id == id then
            return scenario
        end
    end
    return nil
end

---The plain single-system scenario: the menu background's star system, the base the testbeds
---build on, and what a save without a known scenario loads into.
Scenarios.default = Scenarios.find("SinglePlanetWithBelt")

---The scenario New Game selects first, and LTR_AUTOSTART's when it names none.
Scenarios.newGame = Scenarios.find("Galaxy")

---The index of `scenario` in this list, or nil.
---@param scenario Scenario
---@return integer|nil
function Scenarios.indexOf(scenario)
    for i, s in ipairs(Scenarios) do
        if s == scenario then return i end
    end
    return nil
end

return Scenarios

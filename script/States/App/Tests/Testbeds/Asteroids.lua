-- Asteroids testbed: starts the game straight into the Asteroid Showcase
-- scenario (Config/Scenarios/AsteroidShowcase.lua): procedural asteroids by
-- archetype next to the legacy ones, a belt on demand.
--
-- Launch: ./bin/ltr.exe Testbeds/Asteroids
--         (or: cargo run -- Testbeds/Asteroids)
-- Keys:   B new seeds | numpad 6 4 next / previous rock | numpad 5 grid |
--         numpad Enter belt on / off | F5 reload shaders
-- Env:    LTHEORY_ASTEROIDS=legacy|procedural (the belt's pool),
--         LTHEORY_ASTEROID_VIEW / _FOCUS / _SEED / _LABELS / _ORBIT / _BENCH (see the scenario)
local Game = require('States.App.LTheoryRedux')

Game.autostartScenario = require('Config.Scenarios').find('AsteroidShowcase')
Game.autostartSeed = 1

return Game

-- SolarSystemPlayable: a shortcut into a Custom game with the Standard star
-- system at home: several planets, moons and rings, different per seed.
--
-- Starts the game (Meridian) straight into it, skipping the main menu; after
-- that it is the normal game (C cycles the cameras, Escape opens the pause
-- menu, Back to Main Menu leads to the menu).
--
-- Run: ./bin/ltr.exe SolarSystemPlayable

local Game = require('States.App.Meridian')
local Custom = require('Config.Scenarios.Custom')

-- The Standard system, a Harpy and a Secure home, as the render validation
-- baseline was recorded (tools/render_validation)
local STANDARD, HARPY, SECURE = 2, 2, 1
assert(Custom.systems[STANDARD].ruleset == "StandardSolarSystem")
assert(Custom.hulls[HARPY] == "Harpy")
Game.autostartScenario = require('Config.Scenarios').find('Custom',
    { system = STANDARD, hull = HARPY, homeLevel = SECURE })
Game.autostartSeed = 1 -- the same scene every run (B for another)

return Game

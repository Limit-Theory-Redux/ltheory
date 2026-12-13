-- MoonTest: a shortcut into the game's Moon Showcase scenario
-- (script/Config/Scenarios/MoonShowcase.lua): a generated moon next to your ship. B makes a new one.
--
-- Starts the game (Meridian) straight into the scenario, skipping the main
-- menu; after that it is the normal game (C cycles the cameras, Escape opens
-- the pause menu, Back to Main Menu leads to the menu).
--
-- Run: tools/testbeds/run.sh moon (Windows: tools\testbeds\run.ps1 moon)

local Game = require('States.App.Meridian')

Game.autostartScenario = require('Config.Scenarios.Developer').get('MoonShowcase')
Game.autostartSeed = 1 -- the same scene every run (B for another)

return Game

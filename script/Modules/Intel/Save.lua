local SaveGame = require("Core.Save.SaveGame")

-- What the Intel module saves: the pieces the player holds, plain data that names what it is about.
-- Rules: doc/script/savegame.md

SaveGame.section {
    id = "player.intel",
    version = 1,
    optional = true,
    save = function() return require("Modules.Intel.Managers.IntelStore"):data() end,
    load = function(data) require("Modules.Intel.Managers.IntelStore"):load(data) end,
}

return true

local SaveGame = require("Core.Save.SaveGame")

-- What the Diplomacy module saves: goods the player promised in a deal and has not brought yet. The agreements
-- themselves are the history's (`history`).
-- Rules: doc/script/savegame.md

SaveGame.section {
    id = "diplomacy",
    version = 1,
    optional = true,
    save = function()
        return { owed = require("Modules.Diplomacy.Managers.Diplomacy").owed }
    end,
    load = function(data)
        local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
        Diplomacy.clear()
        Diplomacy.owed = data.owed or {}
    end,
}

return true

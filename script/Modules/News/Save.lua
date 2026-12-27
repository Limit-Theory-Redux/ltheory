local SaveGame = require("Core.Save.SaveGame")

-- What the News module saves: the stories the player can hear or has heard, as facts and the wordings picked for
-- them, and which documentaries came. No text is saved.
-- Rules: doc/script/savegame.md

SaveGame.section {
    id = "news",
    version = 1,
    optional = true,
    save = function() return require("Modules.News.Managers.NewsDesk"):data() end,
    load = function(data) require("Modules.News.Managers.NewsDesk"):load(data) end,
}

return true

local SaveSchema = require("Core.Save.SaveSchema")
local Colonies = require("Modules.Colonies.Components")

-- What the Colonies module saves: a port's colony. The port's tie to its planet (`ColonyPort`) and its
-- elevator or shuttles are drawn again on load (`ColonyPortSystem`). Rules: doc/script/savegame.md

SaveSchema.component(Colonies.Colony, {
    version = 1,
    fields = { world = "number", people = "number", size = "string", founded = "number" },
})

return true

local SaveSchema = require("Core.Save.SaveSchema")
local Formations = require("Modules.Formations.Components")

-- What the Formations module saves: who flies with whom. Each member's slot is laid out again
-- (`dirty`), and its follow order given again. Rules: doc/script/savegame.md

SaveSchema.component(Formations.Formation, {
    version = 1,
    create = function() return Formations.Formation("line") end,
    fields = { shape = "any", members = { list = "entityId" }, spacingRadii = "number", paceShare = "number" },
    afterLoad = function(cmp) cmp.dirty = true end,
})

SaveSchema.component(Formations.FormationMember, {
    version = 1,
    fields = { formationId = "entityId" },
})

return true

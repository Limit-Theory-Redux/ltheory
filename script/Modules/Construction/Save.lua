local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveContent = require("Core.Save.SaveContent")
local SaveTypes = require("Core.Save.SaveTypes")
local Construction = require("Modules.Construction.Components")

-- A new station whose hull is being made is waited for: a save has it whole.
SaveGame.before(function() require("Modules.Construction.Managers.ConstructionSites").settle() end)

-- What the Construction module saves: what each site is built into and how far it is, and what each hired ship is
-- there for. A new station's hull is the spawner's archetype `spawner.site`; an extension's entity has no body and
-- is saved as it is. Rules: doc/script/savegame.md

SaveSchema.component(Construction.ConstructionSite, {
    version = 1,
    create = function() return Construction.ConstructionSite({}) end,
    fields = {
        kind = "string", size = "number", recipes = "any", extends = "entityId", recipe = "string",
        goods = SaveTypes.plainWith({}, { "item" }),
        built = "number", progressAt = "number", delivered = "number", drones = "number", projectId = "entityId",
        hires = "boolean", ship = "entityId", hireAt = "number", crewPay = "number", crewDue = "number",
        idleSince = "number",
    },
    afterLoad = function(cmp)
        if cmp.kind then cmp.kind = SaveContent.resolve("stationKind", cmp.kind) end
        if cmp.recipe then cmp.recipe = SaveContent.resolve("recipe", cmp.recipe) end
    end,
})

SaveSchema.component(Construction.Contractor, {
    version = 1,
    create = function() return Construction.Contractor({}) end,
    fields = {
        job = "string", employer = "entityId", work = "entityId", beside = "entityId", spot = "any",
        state = "string", leaveTo = "any", since = "number",
    },
})

return true

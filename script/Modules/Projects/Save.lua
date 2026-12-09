local SaveSchema = require("Core.Save.SaveSchema")
local SaveTypes = require("Core.Save.SaveTypes")
local Projects = require("Modules.Projects.Components")

-- What the Projects module saves. A project's tables (target, condition, contract, the spec of what
-- comes next) are plain data that name entities and items under known keys. Rules:
-- doc/script/savegame.md

local projectData = SaveTypes.plainWith(
    { "station", "ward", "entity", "wreck", "ownerId", "parentId", "wardId", "stationId", "projectId" },
    { "item", "itemId" })

SaveSchema.component(Projects.Project, {
    version = 1,
    create = function() return Projects.Project({}) end,
    fields = {
        kind = "string", ownerId = "entityId", parentId = "entityId", children = { list = "entityId" },
        target = projectData, condition = projectData, failIf = projectData, contract = projectData,
        nextSpec = projectData, method = "string", tried = "any", fundFromOwner = "boolean",
        escrow = "number", spent = "number", takers = "string", status = "string", createdAt = "number",
        endedAt = "number", note = "string",
    },
    -- A condition that reads the project's target (an Explore's `Seen`, a Recover's `Recovered`)
    -- holds the target itself, not the copy the save read back for it.
    afterLoad = function(cmp)
        if cmp.condition and cmp.condition.target then cmp.condition.target = cmp.target end
    end,
})

return true

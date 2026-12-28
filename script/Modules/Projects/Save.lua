local SaveSchema = require("Core.Save.SaveSchema")
local SaveTypes = require("Core.Save.SaveTypes")
local Projects = require("Modules.Projects.Components")

-- What the Projects module saves. A project's tables (target, condition, contract, the spec of what
-- comes next) are plain data that name entities and items under known keys. Rules:
-- doc/script/savegame.md

local projectData = SaveTypes.plainWith(
    { "station", "store", "ward", "entity", "wreck", "ownerId", "parentId", "wardId", "stationId",
        "projectId", "attacker", "savedBy", "takenBy", "person", "mission" },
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
        -- A Build ship order: when it started, the design it drew and what that design's parts cost, so
        -- it pays for the ship it gets.
        orderSince = "number", design = "number", partsPrice = "number",
    },
    -- A condition that reads the project's target (an Explore's `Seen`, a building's `Built`, a Rescue's `Saved`)
    -- holds the target itself, not the copy the save read back for it. A ship order from a save that
    -- didn't keep its start counts as waited out.
    afterLoad = function(cmp)
        if cmp.condition and cmp.condition.target then cmp.condition.target = cmp.target end
        if cmp.method == "OrderAtShipyard" and not cmp.orderSince then cmp.orderSince = 0 end
    end,
})

return true

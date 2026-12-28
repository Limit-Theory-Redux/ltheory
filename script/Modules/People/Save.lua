local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local People = require("Modules.People.Components")

-- What the People module saves. Rules: doc/script/savegame.md

SaveSchema.component(People.Person, {
    version = 1,
    fields = { givenName = "string", familyName = "string", traits = "any", morale = "number", born = "number",
        home = "number" },
})

SaveSchema.component(People.Assignment, {
    version = 1,
    fields = { postId = "entityId", role = "string" },
})

SaveSchema.component(People.Career, {
    version = 1,
    fields = {
        employerId = "entityId",
        history = { list = {
            save = function(h, ctx)
                return { postId = ctx:refOf(h.postId), role = h.role, employerId = ctx:refOf(h.employerId), from = h.from, to = h.to }
            end,
            load = function(d, ctx)
                return { postId = ctx:idOf(d.postId), role = d.role, employerId = ctx:idOf(d.employerId), from = d.from, to = d.to }
            end,
        } },
        experience = "any",
        earned = "number",
        hazard = "number",
        figureId = "number",
        trust = "number",
        told = "number",
        office = "string",
    },
})

SaveSchema.component(People.Crew, {
    version = 1,
    fields = { members = { idMap = "string" }, commanderId = "entityId" },
})

SaveSchema.component(People.Memory, {
    version = 1,
    fields = {
        entries = { list = {
            save = function(e, ctx) return { event = e.event, subjectId = ctx:refOf(e.subjectId), at = e.at } end,
            load = function(d, ctx) return { event = d.event, subjectId = ctx:idOf(d.subjectId), at = d.at } end,
        } },
        capacity = "number",
        opinions = { idMap = "number" },
        deeds = { list = {
            save = function(d, ctx)
                return { deed = d.deed, byId = ctx:refOf(d.byId), name = d.name, at = d.at, told = d.told }
            end,
            load = function(d, ctx)
                return { deed = d.deed, byId = ctx:idOf(d.byId), name = d.name, at = d.at, told = d.told }
            end,
        } },
    },
})

SaveSchema.component(People.Provisions, {
    version = 1,
    fields = { stores = "number", short = "boolean", hungerS = "number" },
})

-- Who dies with their ship.
SaveGame.rng("people.crew", function() return require("Modules.People.Systems.CrewSystem").rng end)

return true

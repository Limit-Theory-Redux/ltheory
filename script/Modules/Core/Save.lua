local SaveSchema = require("Core.Save.SaveSchema")
local SaveMigrations = require("Core.Save.SaveMigrations")
local Components = require("Modules.Core.Components")

-- What the Core module's components save. Rules: doc/script/savegame.md

SaveSchema.component(require("Modules.Core.Components.NameComponent"), {
    version = 2,
    -- Its own name, and the first it had when it was renamed; the kind it was made as comes back with the
    -- entity's maker.
    fields = { name = "string", first = "string" },
    incidental = true,
})

-- Version 1 kept the kind an unnamed entity was made as ("PlanetEntity") as its name: such a name is
-- none of its own.
SaveMigrations.register("NameComponent", 1, function(rec)
    if type(rec.name) == "string" and (rec.name == "" or rec.name:find("Entity$")) then rec.name = nil end
    return rec
end)

SaveSchema.component(Components.Seed, {
    version = 1,
    fields = { seed = "seed" },
    incidental = true,
})

SaveSchema.component(Components.Type, {
    version = 1,
    fields = { subtype = "any" },
    incidental = true,
})

SaveSchema.component(Components.Health, {
    version = 1,
    fields = { _maxHealth = "number", _currentHealth = "number" },
})

SaveSchema.component(Components.Empty, {
    version = 1,
    fields = {},
    incidental = true,
})

-- Tags are saved by name: a tag's bit is its registration order, which may change between builds.
SaveSchema.component(Components.Tag, {
    version = 1,
    incidental = true,
    save = function(cmp) return { names = cmp:getTags() } end,
    load = function(cmp, rec)
        cmp:init()
        for _, name in ipairs(rec.names or {}) do cmp:addTag(name) end
    end,
})

SaveSchema.component(Components.Parent, {
    version = 1,
    fields = { parent = "entity" },
    incidental = true,
})

-- A rebuilt entity (an archetype's) may already have children the save leaves out (its turrets):
-- the saved children join them.
SaveSchema.component(Components.Children, {
    version = 1,
    incidental = true,
    save = function(cmp, ctx)
        local refs = {}
        for _, child in ipairs(cmp.children) do
            local ref = ctx.indexOf[child.id] or ctx.keyOf[child.id]
            if ref ~= nil then refs[#refs + 1] = ref end
        end
        return { children = refs }
    end,
    load = function(cmp, rec, ctx)
        for _, ref in ipairs(rec.children or {}) do
            local child = ctx:entityOf(ref)
            local present = false
            for _, c in ipairs(cmp.children) do
                if child and c.id == child.id then present = true break end
            end
            if child and not present then cmp:addChild(child) end
        end
    end,
})

-- Written into the entity record by `EntitySerializer`, not as a component.
SaveSchema.transient(Components.Archetype, { reason = "saved as the entity's archetype" })

return true

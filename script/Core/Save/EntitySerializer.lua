local Entity = require("Core.ECS.Entity")
local CoreComponents = require("Modules.Core.Components")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveMigrations = require("Core.Save.SaveMigrations")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local SaveKeys = require("Core.Save.SaveKeys")

-- The ECS part of a save: which entities a save holds, and one section per component kind.
--
--   "ecs.entities"   the saved entities (count, archetype and recipe of each), and the keyed
--                    entities (`SaveKeys`: the generated world's and those systems rebuild): their
--                    names, to check the rebuilt world is the same, and which were destroyed
--   "ecs.c.<kind>"   one component kind: { refs = { ref, ... }, columns = { field = { v, ... } } },
--                    row i being the component of entity refs[i]
--
-- An entity is saved when it was made since the world began (`SaveGame.begin`), has an archetype or
-- a declared component that is not incidental, and no component that makes its entity transient. Keyed entities are not saved (the load rebuilds them),
-- but their declared components are: they overlay the rebuilt ones.
-- Rows are in reference order (saved entities by index, which is their creation order, then keyed
-- ones by key), so a world that is saved, loaded and saved again writes the same bytes.
--
-- Design: doc/script/savegame.md

local EntitySerializer = {}

local ENTITIES = "ecs.entities"
local PREFIX = "ecs.c."
EntitySerializer.ENTITIES = ENTITIES
-- The version of the entities section's own shape.
EntitySerializer.VERSION = 1
EntitySerializer.PREFIX = PREFIX

local ArchetypeComponent = CoreComponents.Archetype

---Assigns every saved entity its index and every keyed one its key. With `part` (`save`), only its
---entities are saved, and only its names are keys.
---@param ctx SaveContext
---@param registry Registry
---@param part EntitySerializerPart|nil
---@return EntityId[] saved The saved entities' ids, by index
local function index(ctx, registry, part)
    local excluded = {}
    for cls, t in pairs(SaveSchema.transients) do
        local store = t.entity and registry.components[cls]
        if store then
            for _, cmp in ipairs(store.dense) do excluded[cmp:getEntityId()] = true end
        end
    end
    if part then
        for id, key in pairs(part.names or {}) do
            if registry.entities[id] then ctx.keyOf[id] = key end
        end
    else
        for key, id in pairs(SaveKeys.byKey) do
            if registry.entities[id] then ctx.keyOf[id] = key end
        end
    end
    -- Only what the world made since it began (`SaveKeys.reset`): anything older belongs to no game
    -- (the menu's scene, a camera) or to one that ended.
    local since = part and -math.huge or SaveKeys.watermark
    local saved = {}
    for id, classes in pairs(part and {} or registry.entities) do
        if id > since and not excluded[id] and not ctx.keyOf[id] then
            for cls in pairs(classes) do
                local schema = SaveSchema.byClass[cls]
                if (schema and not schema.incidental) or cls == ArchetypeComponent then
                    saved[#saved + 1] = id
                    break
                end
            end
        end
    end
    if part then
        for id in pairs(part.only) do
            local classes = registry.entities[id]
            if classes and not excluded[id] and not ctx.keyOf[id] then
                for cls in pairs(classes) do
                    local schema = SaveSchema.byClass[cls]
                    if (schema and not schema.incidental) or cls == ArchetypeComponent then
                        saved[#saved + 1] = id
                        break
                    end
                end
            end
        end
    end
    table.sort(saved)
    for i, id in ipairs(saved) do ctx.indexOf[id] = i end
    return saved
end

---A part of a world to save on its own (`save`): its entities, and the names that stand for the
---entities outside it that it may refer to (the player, kept through whatever the part is saved for).
---A reference to any other entity outside it is not kept. Loaded with `load`, after the names are put
---in the context's `byKey`.
---@class EntitySerializerPart
---@field only table<EntityId, boolean>
---@field names table<EntityId, string>|nil

---The sections of the ECS part of a save; with `part`, of that part of the world alone.
---@param ctx SaveContext
---@param registry Registry
---@param part EntitySerializerPart|nil
---@return { id: string, version: integer, data: table }[]
function EntitySerializer.save(ctx, registry, part)
    local saved = index(ctx, registry, part)

    local archetypes, recipes, versions = {}, {}, {}
    local store = registry.components[ArchetypeComponent]
    for i, id in ipairs(saved) do
        if i % 64 == 0 then ctx:step(nil, nil) end
        local cmp = store and store.sparse[id]
        local archetype = cmp and SaveArchetypes.byName[cmp.name]
        if cmp and not archetype then
            error(format("Save: entity %d has the unknown archetype '%s'", id, tostring(cmp.name)), 0)
        end
        if archetype then
            archetypes[i] = archetype.name
            recipes[i] = archetype.save(Entity(id), ctx)
            versions[archetype.name] = archetype.version
        end
    end
    local names, destroyed = {}, {}
    for key, id in pairs(part and {} or SaveKeys.byKey) do
        if registry.entities[id] then names[key] = SaveKeys.names[key] else destroyed[#destroyed + 1] = key end
    end
    table.sort(destroyed)
    local sections = {
        { id = ENTITIES, version = EntitySerializer.VERSION, data = { count = #saved, archetypes = archetypes, recipes = recipes,
            archetypeVersions = versions, keyed = { names = names, destroyed = destroyed } } },
    }

    -- One section per declared kind, in kind order.
    local schemas = {}
    for cls, schema in pairs(SaveSchema.byClass) do
        local s = registry.components[cls]
        if s and rawlen(s.dense) > 0 then schemas[#schemas + 1] = schema end
    end
    table.sort(schemas, function(a, b) return a.id < b.id end)
    for n, schema in ipairs(schemas) do
        ctx:step(0.05 + 0.8 * (n / #schemas), "Saving the world")
        local rows = {}
        for _, cmp in ipairs(registry.components[schema.class].dense) do
            local id = cmp:getEntityId()
            -- A part's names stand for entities outside it: their components are not the part's.
            if ctx.indexOf[id] or (ctx.keyOf[id] and not part) then rows[#rows + 1] = cmp end
        end
        if #rows > 0 then
            -- By reference: saved entities by index, then keyed ones by key. Not by entity id: a
            -- load makes keyed entities at other moments than the game first did.
            local refOf = {}
            for _, cmp in ipairs(rows) do
                local id = cmp:getEntityId()
                refOf[cmp] = ctx.indexOf[id] or ctx.keyOf[id]
            end
            table.sort(rows, function(a, b)
                local ra, rb = refOf[a], refOf[b]
                if rawtype(ra) ~= rawtype(rb) then return rawtype(ra) == "number" end
                return ra < rb
            end)
            local refs, columns = {}, {}
            for i, cmp in ipairs(rows) do
                if i % 128 == 0 then ctx:step(nil, nil) end
                local id = cmp:getEntityId()
                refs[i] = refOf[cmp]
                SaveSchema.field = nil
                local ok, rec = pcall(SaveSchema.record, schema, cmp, ctx)
                if not ok then
                    error(format("Save: %s%s of entity %d: %s", schema.id, SaveSchema.field and ("." .. SaveSchema.field) or "",
                        id, tostring(rec)), 0)
                end
                if rec then
                    for field, v in pairs(rec) do
                        local col = columns[field]
                        if not col then
                            col = {}
                            columns[field] = col
                        end
                        col[i] = v
                    end
                end
            end
            -- A column holds nils where a row has no value: a map then, which the codec writes
            -- with its indices.
            sections[#sections + 1] = { id = PREFIX .. schema.id, version = schema.version,
                data = { count = #rows, refs = refs, columns = columns } }
        end
    end
    return sections
end

---Recreates the saved entities and their components. `sections` holds every section of the save
---by id ({ version, data }). The keyed entities must already be rebuilt and keyed (`SaveKeys`).
---A component section the game can't load (an unknown kind, a newer version, a gap in its
---migrations) is skipped and reported. An entity whose archetype is unknown or fails to build is
---dropped (counted in the report) before any component loads: an entity without the engine side
---its archetype makes would break the systems that run it, and a reference to it loads as nil.
---@param ctx SaveContext
---@param registry Registry
---@param sections table<string, { version: integer, data: table }>
---@return Entity[] entities By index
function EntitySerializer.load(ctx, registry, sections)
    local head = sections[ENTITIES]
    if not head or rawtype(head.data) ~= "table" then
        ctx:skip(ENTITIES, "missing or unreadable: no entities loaded")
        return {}
    end
    local meta = head.data
    -- A saved entity has an archetype or a component row, so the save's own lists bound how many
    -- there can be, whatever its count claims.
    local bound = 0
    for _ in pairs(meta.archetypes or {}) do bound = bound + 1 end
    for id, section in pairs(sections) do
        if id:sub(1, #PREFIX) == PREFIX and rawtype(section.data) == "table" and rawtype(section.data.refs) == "table" then
            bound = bound + #section.data.refs
        end
    end
    local count = rawtype(meta.count) == "number" and math.min(math.floor(meta.count), bound) or 0
    ctx.entityCount = count

    -- The keyed entities: map their keys, check they are the ones the save was made with, and
    -- destroy what the save had destroyed.
    local keyed = meta.keyed or {}
    local missing, renamed = 0, 0
    for key, name in pairs(keyed.names or {}) do
        local id = SaveKeys.idOf(key)
        if not id or not registry.entities[id] then
            missing = missing + 1
        elseif SaveKeys.names[key] ~= name then
            renamed = renamed + 1
        end
    end
    for key, id in pairs(SaveKeys.byKey) do
        if registry.entities[id] then ctx.byKey[key] = id end
    end
    if missing > 0 then
        ctx:warn("%d keyed entities of the save are not in the rebuilt world: references to them are lost", missing)
    end
    if renamed > 0 then
        ctx:warn("%d keyed entities differ by name from the save's (was the generator changed?)", renamed)
    end
    for _, key in ipairs(keyed.destroyed or {}) do
        local id = SaveKeys.idOf(key)
        if id and registry.entities[id] then registry:destroyEntity(Entity(id)) end
        ctx.byKey[key] = nil
    end

    local clock = os.clock()
    local timings = ctx.report.timings
    -- Entities, in index order: an archetype's build, else a bare entity.
    local entities = {}
    local built = {}
    local drop = {}
    local archetypes = meta.archetypes or {}
    local recipes = meta.recipes or {}
    local versions = meta.archetypeVersions or {}
    for i = 1, count do
        ctx:step(0.05 + 0.65 * i / math.max(1, count), "Rebuilding ships and stations")
        local name = archetypes[i]
        local entity
        if name then
            local archetype = SaveArchetypes.byName[name]
            local recipe = recipes[i]
            if not archetype then
                ctx:skip(SaveArchetypes.kind(name), "no such archetype: its entities are dropped")
                drop[i] = true
            else
                local kind = SaveArchetypes.kind(name)
                local from = versions[name] or archetype.version
                local ok, why = SaveMigrations.canMigrate(kind, from, archetype.version)
                if not ok then
                    ctx:skip(kind, why)
                    drop[i] = true
                else
                    if from ~= archetype.version then
                        recipe = SaveMigrations.migrate(kind, from, archetype.version, recipe, ctx)
                        ctx:migrated(kind, from, archetype.version)
                    end
                    local okBuild, result = pcall(archetype.build, recipe, ctx)
                    if okBuild and result then
                        entity = result
                        built[i] = { archetype = archetype, recipe = recipe }
                        SaveArchetypes.mark(entity, name)
                    else
                        ctx:warn("archetype %s failed to build entity %d (%s): dropped", name, i, tostring(result))
                        drop[i] = true
                    end
                end
            end
        end
        if drop[i] then
            -- Nothing is made for it, so no reference to it resolves: what names it loads as if
            -- it were destroyed.
            ctx.report.dropped = ctx.report.dropped + 1
        else
            entity = entity or registry:createEntity()
            entities[i] = entity
            ctx.ids[i] = entity.id
        end
    end
    if ctx.report.dropped > 0 then
        ctx:warn("%d entities could not be rebuilt and were dropped", ctx.report.dropped)
    end

    timings.entities = os.clock() - clock
    clock = os.clock()
    -- Components, kind by kind (lower `order` first).
    local kinds = {}
    for id, section in pairs(sections) do
        if id:sub(1, #PREFIX) == PREFIX then
            local saved = id:sub(#PREFIX + 1)
            local schema = SaveSchema.byId[saved]
            if not schema then
                ctx:skip(id, "no component of this kind in this game")
            else
                local ok, why = SaveMigrations.canMigrate(saved, section.version, schema.version)
                if not ok then
                    ctx:skip(id, why)
                elseif rawtype(section.data) ~= "table" then
                    ctx:skip(id, "unreadable section")
                else
                    kinds[#kinds + 1] = { schema = schema, section = section, id = id }
                end
            end
        end
    end
    table.sort(kinds, function(a, b)
        if a.schema.order ~= b.schema.order then return a.schema.order < b.schema.order end
        return a.schema.id < b.schema.id
    end)

    local loaded = {}
    for n, k in ipairs(kinds) do
        ctx:step(0.7 + 0.2 * (n / #kinds), "Loading cargo, crews and markets")
        local kindClock = os.clock()
        local schema, data = k.schema, k.section.data
        local refs, columns = data.refs or {}, data.columns or {}
        local fields = {}
        for field in pairs(columns) do fields[#fields + 1] = field end
        local migrate = k.section.version ~= schema.version
        for row = 1, math.min(data.count or #refs, #refs) do
            if row % 64 == 0 then ctx:step(nil, nil) end
            local id = ctx:idOf(refs[row])
            if id and registry.entities[id] then
                local rec = {}
                for _, field in ipairs(fields) do rec[field] = columns[field][row] end
                if migrate then
                    rec = SaveMigrations.migrate(schema.id, k.section.version, schema.version, rec, ctx)
                    ctx:migrated(schema.id, k.section.version, schema.version)
                end
                if rec then
                    local entity = Entity(id)
                    local cmp = registry:get(entity, schema.class)
                    local fresh = cmp == nil
                    if fresh then cmp = schema.create() end
                    local ok, err = pcall(SaveSchema.apply, schema, cmp, rec, ctx)
                    if ok then
                        if fresh then registry:add(entity, cmp) else registry:noteChange(schema.class) end
                        if schema.afterLoad then loaded[#loaded + 1] = { schema = schema, cmp = cmp, entity = entity } end
                    else
                        ctx:warn("%s of entity %s did not load: %s", schema.id, tostring(refs[row]), tostring(err))
                    end
                end
            elseif id == nil and refs[row] ~= nil and rawtype(refs[row]) == "string" then
                ctx:warn("%s: keyed entity %s is not in this world", schema.id, refs[row])
            end
        end
        timings["c." .. schema.id] = os.clock() - kindClock
    end
    timings.components = os.clock() - clock
    clock = os.clock()

    for _, l in ipairs(loaded) do
        ctx:step(nil, "Starting the ships and stations")
        local ok, err = true, nil
        if registry.entities[l.entity.id] then ok, err = pcall(l.schema.afterLoad, l.cmp, l.entity, ctx) end
        if not ok then ctx:warn("%s afterLoad failed: %s", l.schema.id, tostring(err)) end
    end
    for i = 1, count do
        if i % 16 == 0 then ctx:step(0.9 + 0.07 * i / math.max(1, count), "Starting the ships and stations") end
        local b = built[i]
        if b and b.archetype.finish then
            local ok, err = pcall(b.archetype.finish, entities[i], b.recipe, ctx)
            if not ok then ctx:warn("archetype %s finish failed for entity %d: %s", b.archetype.name, i, tostring(err)) end
        end
    end
    timings.finish = os.clock() - clock
    return entities
end

return EntitySerializer

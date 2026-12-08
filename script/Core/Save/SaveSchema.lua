local SaveTypes = require("Core.Save.SaveTypes")

-- What each component class saves: its kind id, its schema version and its fields (with their
-- types and defaults), or its own save/load functions. A component class with no declaration is
-- not saved; one declared `transient` is deliberately not saved (rebuilt on load, or of no
-- lasting value), and may make its whole entity transient (effects, projectiles).
--
-- Declare next to the component (at the end of its file):
--
--   SaveSchema.component(DefenseComponent, {
--       version = 1,
--       fields = {
--           _currentHealth = "number",
--           _maxShield = { type = "number", default = 0 },
--           _target = "entity",
--       },
--   })
--
-- An entity is saved when it has a declared component that is not `incidental` (a name, a seed or
-- a parent link alone do not make an entity worth saving), or an archetype.
--
-- Fields are the component's own table fields. On load the component comes from `create` (by
-- default the class's constructor with no arguments), or is the one an archetype rebuilt, and each
-- saved field is set on it. A field the save lacks (added after the save was made) takes its
-- `default` when it declares one, else keeps what `create` gave it. A saved field the schema no
-- longer has is dropped and reported. Anything else (renames, retypes, moves) is a migration
-- (`SaveMigrations`), keyed by the kind id and the schema version.
--
-- Design: doc/script/savegame.md

---@class SaveComponentSchema
---@field id string Kind id: stable across class renames (default: the class name)
---@field class table The component class
---@field version integer
---@field fields table<string, { type: SaveType, default: any }>|nil
---@field fieldNames string[] Sorted
---@field create fun(): Component
---@field save fun(cmp: Component, ctx: SaveContext): table|nil Custom record (replaces `fields`)
---@field load fun(cmp: Component, record: table, ctx: SaveContext)|nil Custom (replaces `fields`)
---@field afterLoad fun(cmp: Component, entity: Entity, ctx: SaveContext)|nil After every entity and component is in place
---@field order integer Load order: lower first (default 0)
---@field incidental boolean Does not by itself make its entity saved (a name, a parent link)
---@field required boolean A game that can't read this kind (an older one) refuses the save; else it
---loads the save without it, and keeps it to write back (default false)

---@class SaveSchema
local SaveSchema = {
    ---@type table<table, SaveComponentSchema>
    byClass = {},
    ---@type table<string, SaveComponentSchema>
    byId = {},
    ---@type table<table, { entity: boolean, reason: string|nil }>
    transients = {},
}

local function className(cls)
    return tostring(cls)
end

---Declares what a component class saves.
---@param cls table The component class
---@param spec table See the file's header
---@return SaveComponentSchema
function SaveSchema.component(cls, spec)
    local id = spec.id or className(cls)
    assert(not SaveSchema.byId[id], "SaveSchema: two components with kind id " .. id)
    assert(not SaveSchema.byClass[cls], "SaveSchema: component declared twice: " .. id)
    assert(rawtype(spec.version) == "number" and spec.version >= 1, "SaveSchema: " .. id .. " needs a version >= 1")
    assert(spec.fields or (spec.save and spec.load), "SaveSchema: " .. id .. " needs fields, or save and load")
    local fields, names = nil, {}
    if spec.fields then
        fields = {}
        for name, f in pairs(spec.fields) do
            local typeSpec, default = f, nil
            if rawtype(f) == "table" and f.type then typeSpec, default = f.type, f.default end
            fields[name] = { type = SaveTypes.resolve(typeSpec), default = default }
            names[#names + 1] = name
        end
        table.sort(names)
    end
    local schema = {
        id = id,
        class = cls,
        version = spec.version,
        fields = fields,
        fieldNames = names,
        create = spec.create or function() return cls() end,
        save = spec.save,
        load = spec.load,
        afterLoad = spec.afterLoad,
        order = spec.order or 0,
        incidental = spec.incidental or false,
        required = spec.required or false,
    }
    SaveSchema.byClass[cls] = schema
    SaveSchema.byId[id] = schema
    return schema
end

---Declares that a component class is not saved. With `entity`, an entity that has it is not saved
---at all (it is an effect, a projectile, or a part an archetype rebuilds).
---@param cls table
---@param options { entity: boolean|nil, reason: string|nil }|nil
function SaveSchema.transient(cls, options)
    SaveSchema.transients[cls] = { entity = options and options.entity or false, reason = options and options.reason }
end

---Declares every component class of a module's components table (`Components/__init__.lua`,
---nested tables included) transient, but those already declared.
---@param components table
---@param options { entity: boolean|nil, reason: string|nil }|nil
function SaveSchema.transientAll(components, options)
    for _, v in pairs(components) do
        if rawtype(v) == "table" then
            if rawget(v, "__type") == v then
                if not SaveSchema.byClass[v] and not SaveSchema.transients[v] then SaveSchema.transient(v, options) end
            else
                SaveSchema.transientAll(v, options)
            end
        end
    end
end

---@param cls table
---@return SaveComponentSchema|nil
function SaveSchema.of(cls)
    return SaveSchema.byClass[cls]
end

---Whether an entity with this component class is left out of saves.
---@param cls table
---@return boolean
function SaveSchema.excludesEntity(cls)
    local t = SaveSchema.transients[cls]
    return t ~= nil and t.entity
end

---A component's record: its fields as plain data.
---@param schema SaveComponentSchema
---@param cmp Component
---@param ctx SaveContext
---@return table|nil
function SaveSchema.record(schema, cmp, ctx)
    if schema.save then return schema.save(cmp, ctx) end
    local rec = {}
    local fields = schema.fields
    for _, name in ipairs(schema.fieldNames) do
        -- Kept for the error message of a field whose value its type refuses (`fieldOf`).
        SaveSchema.field = name
        rec[name] = fields[name].type.save(cmp[name], ctx)
    end
    SaveSchema.field = nil
    return rec
end

---Sets a record's fields on a component.
---@param schema SaveComponentSchema
---@param cmp Component
---@param rec table
---@param ctx SaveContext
function SaveSchema.apply(schema, cmp, rec, ctx)
    if schema.load then return schema.load(cmp, rec, ctx) end
    for _, name in ipairs(schema.fieldNames) do
        local field = schema.fields[name]
        local v = rec[name]
        if v ~= nil then
            cmp[name] = field.type.load(v, ctx, cmp[name])
        elseif field.default ~= nil then
            local d = field.default
            if rawtype(d) == "function" then d = d(cmp) end
            cmp[name] = d
        end
    end
    for name in pairs(rec) do
        if not schema.fields[name] then ctx:dropField(schema.id, name) end
    end
end

---The classes of the components that are neither declared nor transient (for audits).
---@param registry Registry
---@return table<string, integer> Class name -> instance count
function SaveSchema.undeclared(registry)
    local out = {}
    for cls, store in pairs(registry.components) do
        if not SaveSchema.byClass[cls] and not SaveSchema.transients[cls] and rawlen(store.dense) > 0 then
            out[className(cls)] = rawlen(store.dense)
        end
    end
    return out
end

return SaveSchema

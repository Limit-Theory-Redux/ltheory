-- The field types a save schema (`SaveSchema`) declares: how a live value becomes plain data
-- (nil, booleans, numbers, strings, tables of them) for the save, and back on load.
--
-- A type is named by a string ("number", "entity", "position", ...) or built from others:
--   { list = T }               an array of T
--   { map = T }                a table whose keys are kept as they are and whose values are T
--   { idMap = T }              a table keyed by entity ids, values T: the keys are remapped
--   { set = true }             a set of entity ids, id -> true: saved as a list of references
--   { set = "id" }             the same, id -> id
--   { itemMap = T }            a table keyed by item ids, values T: the keys saved as item names
-- Entity references ("entity", "entityId" and the id keys) are written as save references
-- (`SaveContext`): a saved entity's index, a regenerated entity's stable key, or nil when the
-- entity is not in the save (a dangling reference, which the save counts).
--
-- Design: doc/script/savegame.md

local SaveTypes = {}

local rawtype = rawtype

---@class SaveType
---@field save fun(value: any, ctx: SaveContext): any
---@field load fun(data: any, ctx: SaveContext, old: any): any `old` is the live value the field held, if any

local function identity(v) return v end

local function checked(kind)
    return {
        save = function(v)
            if v ~= nil and rawtype(v) ~= kind then
                error(format("expected a %s, got a %s", kind, rawtype(v)), 0)
            end
            return v
        end,
        load = function(v)
            if v ~= nil and rawtype(v) ~= kind then return nil end
            return v
        end,
    }
end

---@type table<string, SaveType>
local named = {}

named.number = checked("number")
named.string = checked("string")
named.boolean = checked("boolean")

-- A seed: a number, or a uint64 cdata (a 64-bit seed no Lua number holds exactly), saved as its
-- decimal digits and loaded back as a uint64.
named.seed = {
    save = function(v)
        if v == nil or rawtype(v) == "number" then return v end
        return (tostring(v):gsub("U?LL$", ""))
    end,
    load = function(d)
        if rawtype(d) ~= "string" then return d end
        local v = ffi.new("uint64_t", 0)
        for digit in d:gmatch("%d") do v = v * 10 + tonumber(digit) end
        return v
    end,
}

-- Plain data saved as it is (an error names any value that is not plain). Use for tables of
-- numbers, strings and booleans that hold no entity references and no cdata.
named.any = { save = identity, load = identity }

-- An `Entity` handle.
named.entity = {
    save = function(e, ctx) return e ~= nil and ctx:refOf(e.id) or nil end,
    load = function(ref, ctx) return ref ~= nil and ctx:entityOf(ref) or nil end,
}

-- A raw entity id (a number).
named.entityId = {
    save = function(id, ctx) return id ~= nil and ctx:refOf(id) or nil end,
    load = function(ref, ctx) return ref ~= nil and ctx:idOf(ref) or nil end,
}

local function xyz(ctor)
    return {
        save = function(v) return v ~= nil and { v.x, v.y, v.z } or nil end,
        load = function(d) return rawtype(d) == "table" and ctor(d[1] or 0, d[2] or 0, d[3] or 0) or nil end,
    }
end

named.position = xyz(function(x, y, z) return Position(x, y, z) end)
named.vec3d = xyz(function(x, y, z) return Vec3d(x, y, z) end)
named.vec3f = xyz(function(x, y, z) return Vec3f(x, y, z) end)

named.quat = {
    save = function(q) return q ~= nil and { q.x, q.y, q.z, q.w } or nil end,
    load = function(d)
        if rawtype(d) ~= "table" then return nil end
        return Quat.Create(d[1] or 0, d[2] or 0, d[3] or 0, d[4] or 1)
    end,
}

named.color = {
    save = function(c) return c ~= nil and { c.r, c.g, c.b, c.a } or nil end,
    load = function(d) return rawtype(d) == "table" and Color(d[1] or 0, d[2] or 0, d[3] or 0, d[4] or 1) or nil end,
}

named.vec4f = {
    save = function(v) return v ~= nil and { v.x, v.y, v.z, v.w } or nil end,
    load = function(d) return rawtype(d) == "table" and Vec4f(d[1] or 0, d[2] or 0, d[3] or 0, d[4] or 0) or nil end,
}

-- A weapons team: "faction:<faction entity id>" names a faction by its entity, saved as a reference;
-- any other team ("independent", "neutral") is saved as it is.
named.team = {
    save = function(team, ctx)
        if team == nil then return nil end
        local id = tonumber(team:match("^faction:(%d+)$"))
        if not id then return team end
        local ref = ctx:refOf(id)
        return ref ~= nil and { faction = ref } or "neutral"
    end,
    load = function(data, ctx)
        if rawtype(data) == "table" then
            local id = ctx:idOf(data.faction)
            return id and ("faction:" .. id) or "neutral"
        end
        return data
    end,
}

-- A table with x, y, z numbers (game-side vectors that are not cdata).
named.xyzTable = {
    save = function(v) return v ~= nil and { v.x, v.y, v.z } or nil end,
    load = function(d) return rawtype(d) == "table" and { x = d[1], y = d[2], z = d[3] } or nil end,
}

-- An item id (`Shared/Registries/Items`): ids are numbered in registration order, which changes as
-- items are added, so an item is saved as "<group>.<name>".
local Items
local function itemKey(id)
    Items = Items or require("Shared.Registries.Items")
    local def = id ~= nil and Items:getDefinition(id)
    if not def then return nil end
    return (def.group or ""):gsub(" ", "") .. "." .. def.name
end
---The id an item's saved name has now (following `SaveContent` aliases); nil, reported in `ctx`'s
---load report, for an item the game no longer has.
local function itemId(key, ctx)
    Items = Items or require("Shared.Registries.Items")
    if rawtype(key) ~= "string" then return nil end
    local resolved = require("Core.Save.SaveContent").resolve("item", key)
    local group, name = resolved:match("^([^.]*)%.(.*)$")
    local defs = group and rawget(Items, group)
    local def = defs and defs[name]
    if not def and ctx then ctx:missingContent("item", key) end
    return def and def.id or nil
end
SaveTypes.itemKey, SaveTypes.itemId = itemKey, itemId

named.item = {
    save = function(id) return itemKey(id) end,
    load = function(key, ctx) return itemId(key, ctx) end,
}

local resolve

-- A container type loads into the table the field already holds, when it holds one: that keeps
-- what its constructor gave it (a length metamethod, say).
local function target(old)
    local mt = rawtype(old) == "table" and getmetatable(old)
    if rawtype(old) == "table" and not (mt and mt.__type) then
        for k in pairs(old) do old[k] = nil end
        return old
    end
    return {}
end

local function listOf(inner)
    return {
        save = function(list, ctx)
            if list == nil then return nil end
            -- An element that does not save (a reference to an entity the save lacks) leaves no
            -- hole: the codec would write the list as a map and the load would stop at the hole.
            local out = {}
            for i = 1, #list do
                local v = inner.save(list[i], ctx)
                if v ~= nil then out[#out + 1] = v end
            end
            return out
        end,
        load = function(data, ctx, old)
            if rawtype(data) ~= "table" then return nil end
            local out = target(old)
            -- References to entities missing from the save come back nil: keep the list dense.
            for i = 1, #data do
                local v = inner.load(data[i], ctx)
                if v ~= nil then out[#out + 1] = v end
            end
            return out
        end,
    }
end

local function mapOf(inner)
    return {
        save = function(map, ctx)
            if map == nil then return nil end
            local out = {}
            for k, v in pairs(map) do out[k] = inner.save(v, ctx) end
            return out
        end,
        load = function(data, ctx, old)
            if rawtype(data) ~= "table" then return nil end
            local out = target(old)
            for k, v in pairs(data) do out[k] = inner.load(v, ctx) end
            return out
        end,
    }
end

local function itemMapOf(inner)
    return {
        save = function(map, ctx)
            if map == nil then return nil end
            local out = {}
            for id, v in pairs(map) do
                local key = itemKey(id)
                if key then out[key] = inner.save(v, ctx) end
            end
            return out
        end,
        load = function(data, ctx, old)
            if rawtype(data) ~= "table" then return nil end
            local out = target(old)
            for key, v in pairs(data) do
                local id = itemId(key, ctx)
                if id then out[id] = inner.load(v, ctx) end
            end
            return out
        end,
    }
end

-- A set of entity ids: saved as a list of references; loaded as id -> true, or id -> id.
local function setOf(valueIsId)
    return {
        save = function(set, ctx)
            if set == nil then return nil end
            local refs = {}
            for id in pairs(set) do
                local ref = ctx:refOf(id)
                if ref ~= nil then refs[#refs + 1] = ref end
            end
            -- Sorted, so equal sets save equal bytes (numbers before keys).
            table.sort(refs, function(a, b)
                if rawtype(a) ~= rawtype(b) then return rawtype(a) == "number" end
                return a < b
            end)
            return refs
        end,
        load = function(refs, ctx, old)
            if rawtype(refs) ~= "table" then return nil end
            local out = target(old)
            for _, ref in ipairs(refs) do
                local id = ctx:idOf(ref)
                if id then out[id] = valueIsId and id or true end
            end
            return out
        end,
    }
end

local function idMapOf(inner)
    return {
        save = function(map, ctx)
            if map == nil then return nil end
            local out = {}
            for id, v in pairs(map) do
                local ref = ctx:refOf(id)
                if ref ~= nil then out[ref] = inner.save(v, ctx) end
            end
            return out
        end,
        load = function(data, ctx, old)
            if rawtype(data) ~= "table" then return nil end
            local out = target(old)
            for ref, v in pairs(data) do
                local id = ctx:idOf(ref)
                if id ~= nil then out[id] = inner.load(v, ctx) end
            end
            return out
        end,
    }
end

---The `SaveType` a schema names.
---@param spec string|table
---@return SaveType
function resolve(spec)
    if rawtype(spec) == "string" then
        local t = named[spec]
        if not t then error(format("SaveTypes: unknown type '%s'", spec), 2) end
        return t
    end
    if rawtype(spec) == "table" then
        if spec.save and spec.load then return spec end
        if spec.list then return listOf(resolve(spec.list)) end
        if spec.map then return mapOf(resolve(spec.map)) end
        if spec.idMap then return idMapOf(resolve(spec.idMap)) end
        if spec.itemMap then return itemMapOf(resolve(spec.itemMap)) end
        if spec.set then return setOf(spec.set == "id") end
    end
    error("SaveTypes: bad type spec", 2)
end

SaveTypes.resolve = resolve
SaveTypes.named = named

---Plain data with entity ids and item ids inside, under known keys: a table walked to any depth,
---whose values under an `ids` key are entity ids (remapped as references) and under an `items` key
---item ids (saved as item names); everything else is saved as it is.
---@param ids string[] Keys whose values are entity ids
---@param items string[]|nil Keys whose values are item ids
---@return SaveType
function SaveTypes.plainWith(ids, items)
    local idKey, itemKeySet = {}, {}
    for _, k in ipairs(ids) do idKey[k] = true end
    for _, k in ipairs(items or {}) do itemKeySet[k] = true end
    local function walk(v, ctx, saving)
        if rawtype(v) ~= "table" then return v end
        local out = {}
        for k, x in pairs(v) do
            if idKey[k] and rawtype(x) ~= "table" then
                if saving then out[k] = ctx:refOf(x) else out[k] = ctx:idOf(x) end
            elseif itemKeySet[k] and rawtype(x) ~= "table" then
                if saving then out[k] = itemKey(x) else out[k] = itemId(x, ctx) end
            else
                out[k] = walk(x, ctx, saving)
            end
        end
        return out
    end
    return {
        save = function(v, ctx) return walk(v, ctx, true) end,
        load = function(d, ctx) return walk(d, ctx, false) end,
    }
end

---Adds a named type.
---@param name string
---@param t SaveType
function SaveTypes.define(name, t)
    assert(not named[name], "SaveTypes: type already defined: " .. name)
    named[name] = t
end

return SaveTypes

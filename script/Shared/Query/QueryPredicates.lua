-- The tests a selector's clause puts to a property's value (`Query`): `op(value, expected, ctx)`, with
-- `expected` already resolved (a role reference replaced by what it names). A clause may name several
-- ops; all must hold. Ops are registered here.

local Registry = require("Core.ECS.Registry")

---@class QueryPredicates
local QueryPredicates = {}

---@type table<string, fun(value: any, expected: any, ctx: QueryContext): boolean>
local ops = {}

---@param name string
---@param fn fun(value: any, expected: any, ctx: QueryContext): boolean
function QueryPredicates.register(name, fn)
    assert(not ops[name], "QueryPredicates: " .. name .. " is registered already")
    ops[name] = fn
end

---@param name string
---@return (fun(value: any, expected: any, ctx: QueryContext): boolean)|nil
function QueryPredicates.get(name)
    return ops[name]
end

---Two values the same: entities by id, everything else by value.
---@return boolean
function QueryPredicates.same(a, b)
    if rawtype(a) == "table" and rawtype(b) == "table" and a.id ~= nil and b.id ~= nil then return a.id == b.id end
    return a == b
end

local same = QueryPredicates.same

local function factionManager() return require("Modules.Factions.Managers.FactionManager") end

local function liveEntity(e)
    return rawtype(e) == "table" and e.id ~= nil and Registry:hasEntity(e)
end

QueryPredicates.register("is", function(value, expected) return same(value, expected) end)
QueryPredicates.register("isNot", function(value, expected) return not same(value, expected) end)
QueryPredicates.register("atLeast", function(value, expected)
    return rawtype(value) == "number" and value >= expected
end)
QueryPredicates.register("atMost", function(value, expected)
    return rawtype(value) == "number" and value <= expected
end)
QueryPredicates.register("oneOf", function(value, expected)
    for _, option in ipairs(expected) do
        if same(value, option) then return true end
    end
    return false
end)
-- An item map (`items`) holding some of `expected` (an item id), or a list holding it.
QueryPredicates.register("has", function(value, expected)
    if rawtype(value) ~= "table" then return false end
    if rawtype(value[expected]) == "number" then return value[expected] > 0 end
    for _, v in ipairs(value) do
        if same(v, expected) then return true end
    end
    return false
end)
-- A faction hostile to the faction `expected` (nil: the independents, hostile only to marauders).
QueryPredicates.register("hostileTo", function(value, expected)
    if value ~= nil and not liveEntity(value) then return false end
    return factionManager():isHostile(value, expected)
end)
-- A faction not hostile to `expected`.
QueryPredicates.register("friendlyTo", function(value, expected)
    if value ~= nil and not liveEntity(value) then return false end
    return not factionManager():isHostile(value, expected)
end)
-- Whether the value is there at all (`exists = true`) or not (`exists = false`).
QueryPredicates.register("exists", function(value, expected) return (value ~= nil) == expected end)

return QueryPredicates

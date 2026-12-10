-- How a selector ranks the candidates that passed (`Query`): `order(list, info, ctx)` sorts `list`
-- in place. `info` has, per candidate, its key and (when the selector has `near`) its distance; a
-- property order reads the property through `info.value(candidate)`. Every order breaks ties by the
-- candidates' keys, so the same world gives the same order; `random` shuffles with the selector's
-- own seeded generator. Orders are registered here.

---@class QueryOrders
local QueryOrders = {}

---@class QueryOrderInfo
---@field key table<any, integer>
---@field distance table<any, number>|nil
---@field value (fun(candidate: any): any)|nil The `by` property's value
---@field desc boolean|nil
---@field rng RNG

---@type table<string, fun(list: any[], info: QueryOrderInfo, ctx: QueryContext)>
local orders = {}

---@param name string
---@param fn fun(list: any[], info: QueryOrderInfo, ctx: QueryContext)
function QueryOrders.register(name, fn)
    assert(not orders[name], "QueryOrders: " .. name .. " is registered already")
    orders[name] = fn
end

---@param name string
function QueryOrders.get(name)
    return orders[name]
end

local function byKey(list, info)
    table.sort(list, function(a, b) return info.key[a] < info.key[b] end)
end

QueryOrders.register("key", byKey)

QueryOrders.register("nearest", function(list, info)
    assert(info.distance, "QueryOrders: nearest needs a selector with near")
    table.sort(list, function(a, b)
        local da, db = info.distance[a], info.distance[b]
        if da ~= db then return da < db end
        return info.key[a] < info.key[b]
    end)
end)

QueryOrders.register("farthest", function(list, info)
    assert(info.distance, "QueryOrders: farthest needs a selector with near")
    table.sort(list, function(a, b)
        local da, db = info.distance[a], info.distance[b]
        if da ~= db then return da > db end
        return info.key[a] < info.key[b]
    end)
end)

-- By a property (`by`), the least first, or the most with `desc`; a candidate without a value last.
QueryOrders.register("by", function(list, info)
    assert(info.value, "QueryOrders: by needs a property")
    local values = {}
    for _, c in ipairs(list) do values[c] = info.value(c) end
    table.sort(list, function(a, b)
        local va, vb = values[a], values[b]
        if va ~= vb then
            if va == nil then return false end
            if vb == nil then return true end
            if info.desc then return va > vb end
            return va < vb
        end
        return info.key[a] < info.key[b]
    end)
end)

-- A seeded shuffle of the candidates in key order: the same seed, the same order.
QueryOrders.register("random", function(list, info)
    byKey(list, info)
    for i = #list, 2, -1 do
        local j = info.rng:getInt(1, i)
        list[i], list[j] = list[j], list[i]
    end
end)

return QueryOrders

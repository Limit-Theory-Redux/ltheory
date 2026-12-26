-- The world query: finds the things a mission (or anything else) needs by their properties, in
-- whatever world the game generated. A selector is data:
--
--   { kind = "station",                                -- a `QueryKinds` kind
--     where = { { "buys", item = { role = "wreck", prop = "cargoTop" }, atLeast = 1 },
--               { "hostileToPlayer", is = false } },   -- clauses, all must hold
--     near = { role = "wreck" }, within = 200e3,        -- metres from another role (or "player")
--     order = "nearest",                                -- a `QueryOrders` order, or { by = prop, desc = true }
--     known = "detected",                               -- only what the player knows this well (`Knowledge`)
--     pick = 1 }
--
-- A clause names a property and tests it with `QueryPredicates` ops (`is`, `atLeast`, ...); a
-- property that takes arguments reads them from the clause (`buys` its `item`); a clause without an
-- op holds when the value is there and not false. `{ all = {...} }`, `{ any = {...} }` and
-- `{ ["not"] = clause }` combine clauses. A value `{ role = name, prop = p }` is another role's
-- property, `{ role = name }` the role's thing itself; the role `player` is the player's ship.
--
-- Roles are named selectors bound together (`bind`): in the order their references need, each from
-- the world as it is, a required role that finds nothing failing the binding and an optional one
-- leaving its dependents unbound. `recheck` tells which bound roles are gone or no longer match
-- (only gone, for a role that keeps its thing), and binds again the ones that may be (`rebind`). The same world, seed and roles bind the same.

local QueryKinds = require("Shared.Query.QueryKinds")
local QueryPredicates = require("Shared.Query.QueryPredicates")
local QueryOrders = require("Shared.Query.QueryOrders")

---@class QueryContext
---@field seed integer What seeded orders start from
---@field player Entity|nil The player's ship (the role `player`)
---@field roles table<string, any> The bound roles' things
---@field kinds table<string, QueryKind> The bound roles' kinds

---@class QueryRole
---@field name string
---@field select table A selector
---@field optional boolean|nil Binds to nothing without failing the binding
---@field rebind boolean|nil `recheck` may bind it again when its thing is gone or no longer matches
---@field keep boolean|nil Once bound, kept while its thing exists: `recheck` does not test it again
---@field tells boolean|nil A mission offered with it tells the player of its thing (`QueryKinds.tell`)

---@class Query
local Query = {}

Query.Kinds, Query.Predicates, Query.Orders = QueryKinds, QueryPredicates, QueryOrders

-- Every kind's thing itself, for comparing it with another role (`{ "it", isNot = { role = "victim" } }`),
-- and what the player knows of it (`{ "known", atLeast = 2 }`, a `DiscoveryDefs.Level`).
local function addIt(kind)
    if not kind.props.it then kind.props.it = { type = "entity", cost = 1, get = function(c) return c end } end
    if not kind.props.known then
        kind.props.known = { type = "number", cost = 1, get = function(c) return QueryKinds.knownLevel(kind.name, c) end }
    end
end

---The least the player must know of a selector's thing (its `known`, a level or its name), or nil.
local function knownGate(sel)
    if sel.known == nil then return nil end
    return require("Shared.Definitions.DiscoveryDefs").levelOf(sel.known)
end

---@param opts { seed: integer|nil, player: Entity|nil }|nil
---@return QueryContext
function Query.context(opts)
    opts = opts or {}
    local ctx = { seed = opts.seed or 0, player = opts.player, roles = {}, kinds = {} }
    if opts.player then ctx.roles.player, ctx.kinds.player = opts.player, QueryKinds.get("ship") end
    return ctx
end

local function isRef(v)
    return rawtype(v) == "table" and v.role ~= nil
end

---The value a clause field names: a role's thing or property, a list of values, or the value itself.
---Nil when it names a role that isn't bound.
---@param v any
---@param ctx QueryContext
function Query.resolve(v, ctx)
    if isRef(v) then
        local thing = ctx.roles[v.role]
        if thing == nil or not v.prop then return thing end
        local kind = ctx.kinds[v.role]
        local prop = kind and kind.props[v.prop]
        assert(prop, "Query: role " .. v.role .. " has no property " .. tostring(v.prop))
        return prop.get(thing, ctx, v.args)
    end
    if rawtype(v) == "table" and v[1] ~= nil and rawtype(v[1]) == "table" and isRef(v[1]) then
        local out = {}
        for i, item in ipairs(v) do out[i] = Query.resolve(item, ctx) end
        return out
    end
    return v
end

local function isParam(prop, field)
    if not prop.params then return false end
    for _, p in ipairs(prop.params) do
        if p == field then return true end
    end
    return false
end

---Whether `candidate` (of `kind`) passes `clause`.
---@return boolean
function Query.holds(clause, candidate, kind, ctx)
    if clause.all then
        for _, sub in ipairs(clause.all) do
            if not Query.holds(sub, candidate, kind, ctx) then return false end
        end
        return true
    end
    if clause.any then
        for _, sub in ipairs(clause.any) do
            if Query.holds(sub, candidate, kind, ctx) then return true end
        end
        return false
    end
    if clause["not"] then return not Query.holds(clause["not"], candidate, kind, ctx) end
    addIt(kind)
    local prop = assert(kind.props[clause[1]], "Query: " .. kind.name .. " has no property " .. tostring(clause[1]))
    local args
    if prop.params then
        args = {}
        for _, p in ipairs(prop.params) do args[p] = Query.resolve(clause[p], ctx) end
    end
    local value = prop.get(candidate, ctx, args)
    local tested = false
    for field, expected in pairs(clause) do
        if field ~= 1 and not isParam(prop, field) then
            local op = assert(QueryPredicates.get(field), "Query: no test " .. tostring(field))
            tested = true
            if not op(value, Query.resolve(expected, ctx), ctx) then return false end
        end
    end
    if not tested then return value ~= nil and value ~= false end
    return true
end

---A clause's cost: its property's, the most of its parts for a combination.
local function costOf(clause, kind)
    local parts = clause.all or clause.any or (clause["not"] and { clause["not"] })
    if parts then
        local most = 1
        for _, sub in ipairs(parts) do most = math.max(most, costOf(sub, kind)) end
        return most
    end
    local prop = kind.props[clause[1]]
    return prop and prop.cost or 1
end

---The clauses of a selector, cheapest first (in their order among equals).
local function ordered(where, kind)
    local list = {}
    for i, clause in ipairs(where or {}) do list[i] = { clause = clause, cost = costOf(clause, kind), index = i } end
    table.sort(list, function(a, b)
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.index < b.index
    end)
    return list
end

local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---Where a role reference (or "player") is, nil when it isn't bound.
local function placeOf(ref, ctx)
    if ref == "player" then ref = { role = "player" } end
    if rawtype(ref) == "table" and ref.position then return ref.position end
    local thing = ctx.roles[ref.role]
    local kind = ctx.kinds[ref.role]
    if thing == nil or not kind then return nil end
    return kind.props.position and kind.props.position.get(thing, ctx) or nil
end

---A selector's range in game units, nil for none.
local function rangeOf(sel)
    if not sel.within then return nil end
    return require("Config.Gen.UniverseScaleConfig"):toGameUnits(sel.within, "starSystem")
end

local function hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 2147483647 end
    return h
end

---Whether one candidate passes a selector's place and clauses.
---@return boolean, number|nil distance
local function passes(sel, kind, candidate, clauses, near, range, ctx)
    local gate = knownGate(sel)
    if gate and QueryKinds.knownLevel(kind.name, candidate) < gate then return false end
    local d
    if near then
        local pos = kind.props.position and kind.props.position.get(candidate, ctx)
        if not pos then return false end
        d = distance(pos, near)
        if range and d > range then return false end
    end
    for _, entry in ipairs(clauses) do
        if not Query.holds(entry.clause, candidate, kind, ctx) then return false end
    end
    return true, d
end

---Whether `candidate` still passes `sel` with the roles bound now.
---@return boolean
function Query.matches(sel, candidate, ctx)
    local kind = assert(QueryKinds.get(sel.kind), "Query: no kind " .. tostring(sel.kind))
    local near = sel.near and placeOf(sel.near, ctx)
    if sel.near and not near then return false end
    return (passes(sel, kind, candidate, ordered(sel.where, kind), near, rangeOf(sel), ctx))
end

---The things that pass `sel`, ranked, at most `sel.pick` (1 by default).
---@param sel table
---@param ctx QueryContext
---@param salt string|nil Mixed into the seed of a `random` order (a role's name)
---@return any[]
function Query.select(sel, ctx, salt)
    local kind = assert(QueryKinds.get(sel.kind), "Query: no kind " .. tostring(sel.kind))
    local near = sel.near and placeOf(sel.near, ctx)
    if sel.near and not near then return {} end
    local range, clauses = rangeOf(sel), ordered(sel.where, kind)
    local info = { key = {}, distance = near and {} or nil }
    local passed = {}
    for _, candidate in ipairs(kind.list(ctx)) do
        local ok, d = passes(sel, kind, candidate, clauses, near, range, ctx)
        if ok then
            passed[#passed + 1] = candidate
            info.key[candidate] = kind.key(candidate)
            if info.distance then info.distance[candidate] = d end
        end
    end
    local order, name = sel.order, nil
    if rawtype(order) == "table" then
        name = "by"
        addIt(kind)
        local prop = assert(kind.props[order.by], "Query: " .. kind.name .. " has no property " .. tostring(order.by))
        info.value, info.desc = function(c) return prop.get(c, ctx, nil) end, order.desc
    else
        name = order or (near and "nearest" or "key")
    end
    info.rng = RNG.Create(ctx.seed + hash(salt or sel.kind))
    assert(QueryOrders.get(name), "Query: no order " .. tostring(name))(passed, info, ctx)
    local pick, out = sel.pick or 1, {}
    for i = 1, math.min(pick, #passed) do out[i] = passed[i] end
    return out
end

---The roles a selector refers to.
local function refsOf(sel, out)
    out = out or {}
    local function walk(v)
        if rawtype(v) ~= "table" then return end
        if v.role then out[v.role] = true end
        for _, inner in pairs(v) do walk(inner) end
    end
    walk(sel.where)
    if sel.near == "player" then out.player = true else walk(sel.near) end
    return out
end

---The roles in the order their references need: a role after every role it refers to, else in the
---order given. Fails on a reference to an unknown role or a cycle.
---@param roles QueryRole[]
---@return QueryRole[]
function Query.order(roles)
    local byName, state, out = {}, {}, {}
    for _, role in ipairs(roles) do byName[role.name] = role end
    local function visit(role, path)
        if state[role.name] == "done" then return end
        assert(state[role.name] ~= "visiting", "Query: roles refer to each other in a cycle: " .. path)
        state[role.name] = "visiting"
        local needs = {}
        for name in pairs(refsOf(role.select)) do needs[#needs + 1] = name end
        table.sort(needs)
        for _, name in ipairs(needs) do
            if name ~= "player" then
                local other = assert(byName[name], "Query: role " .. role.name .. " refers to an unknown role " .. name)
                visit(other, path .. " -> " .. name)
            end
        end
        state[role.name] = "done"
        out[#out + 1] = role
    end
    for _, role in ipairs(roles) do visit(role, role.name) end
    return out
end

---What is wrong with a list of roles (kinds, properties, tests and orders that don't exist, unknown
---roles, cycles), nil when nothing is.
---@param roles QueryRole[]
---@return string|nil
function Query.check(roles)
    local ok, err = pcall(Query.order, roles)
    if not ok then return tostring(err) end
    local function checkClause(clause, kind)
        local parts = clause.all or clause.any or (clause["not"] and { clause["not"] })
        if parts then
            for _, sub in ipairs(parts) do
                local problem = checkClause(sub, kind)
                if problem then return problem end
            end
            return nil
        end
        addIt(kind)
        local prop = kind.props[clause[1]]
        if not prop then return kind.name .. " has no property " .. tostring(clause[1]) end
        for field in pairs(clause) do
            if field ~= 1 and not isParam(prop, field) and not QueryPredicates.get(field) then
                return "no test " .. tostring(field)
            end
        end
        return nil
    end
    for _, role in ipairs(roles) do
        local sel = role.select
        local kind = QueryKinds.get(sel.kind)
        if not kind then return role.name .. ": no kind " .. tostring(sel.kind) end
        -- A role is one thing: a list could be neither referred to, re-checked nor saved.
        if (sel.pick or 1) ~= 1 then return role.name .. ": a role picks one thing (pick " .. tostring(sel.pick) .. ")" end
        if sel.known ~= nil and not knownGate(sel) then return role.name .. ": no level " .. tostring(sel.known) end
        for _, clause in ipairs(sel.where or {}) do
            local problem = checkClause(clause, kind)
            if problem then return role.name .. ": " .. problem end
        end
        local order = sel.order
        if rawtype(order) == "table" then
            addIt(kind)
            if not kind.props[order.by] then return role.name .. ": " .. kind.name .. " has no property " .. tostring(order.by) end
        elseif order and not QueryOrders.get(order) then
            return role.name .. ": no order " .. tostring(order)
        end
    end
    return nil
end

local function unboundDependency(role, ctx)
    for name in pairs(refsOf(role.select)) do
        if ctx.roles[name] == nil then return name end
    end
    return nil
end

---Binds `roles` in `ctx`. A role `ctx` holds already (a thing given by the caller) is kept.
---@param roles QueryRole[]
---@param ctx QueryContext
---@return boolean ok, string|nil missing The first required role that found nothing
function Query.bind(roles, ctx)
    for _, role in ipairs(Query.order(roles)) do
        local found = ctx.roles[role.name] == nil and not unboundDependency(role, ctx)
            and Query.select(role.select, ctx, role.name) or {}
        if ctx.roles[role.name] ~= nil then
            ctx.kinds[role.name] = QueryKinds.get(role.select.kind)
        elseif #found > 0 then
            ctx.roles[role.name] = found[1]
            ctx.kinds[role.name] = QueryKinds.get(role.select.kind)
        elseif not role.optional then
            return false, role.name
        end
    end
    return true, nil
end

---@class QueryChange
---@field role string
---@field why "gone"|"changed"
---@field rebound boolean Whether it was bound to another thing

---The bound roles whose thing is gone or no longer matches, each bound again when its role may be
---(or left unbound). With `only`, just the roles it names are looked at.
---@param roles QueryRole[]
---@param ctx QueryContext
---@param only table<string, boolean>|nil
---@return QueryChange[]
function Query.recheck(roles, ctx, only)
    local changes = {}
    for _, role in ipairs(Query.order(roles)) do
        local thing, kind = ctx.roles[role.name], ctx.kinds[role.name]
        if thing ~= nil and (not only or only[role.name]) then
            local why
            if not kind.exists(thing) then
                why = "gone"
            elseif not role.keep and not Query.matches(role.select, thing, ctx) then
                why = "changed"
            end
            if why then
                local rebound = false
                ctx.roles[role.name] = nil
                if role.rebind then
                    local found = Query.select(role.select, ctx, role.name)
                    if found[1] then ctx.roles[role.name], rebound = found[1], true end
                end
                changes[#changes + 1] = { role = role.name, why = why, rebound = rebound }
            end
        end
    end
    return changes
end

return Query

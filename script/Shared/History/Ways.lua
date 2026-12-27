-- The ways between a history's systems: one record for each of the galaxy's links (`GalaxyGraph.links`, by its
-- index), kept by the history and saved with it, so what was built stays built whoever holds the systems later.
-- `GalaxyGates` shows them as gates.
--
-- Under the open rule (`CivModel.spread` nil) every link can be crossed while the history runs, and `record` works out
-- which have gates once, when the game first asks: those between two civilized systems. A system settled after that
-- joins its neighbours (`join`).
--
-- Design: doc/script/history.md ("Ways")

---@class CivWay
---@field a integer System ids, as the galaxy's link has them
---@field b integer
---@field state GateState
---@field size integer|nil 1 to 3, a gate's size as it was built (`GalaxyGate.size`)
---@field by { [1]: integer|nil, [2]: integer|nil }|nil The factions that built the ends, the `a` end first
---@field built number|nil The year it was opened; nil when the history doesn't tell
local Ways = {}

---Whether a way in `state` can be crossed.
---@param state GateState|nil
---@return boolean
function Ways.works(state)
    return state == "active" or state == "damaged"
end

---The systems that can be reached from `system` in one crossing: over the ways that work, or under the open rule
---over every link.
---@param system CivSystem
---@return integer[]
function Ways.from(system)
    return system.open or system.links
end

---Whether a system is civilized: a faction controls it or holds stations in it.
---@param system CivSystem|nil
---@return boolean
function Ways.civilized(system)
    return system ~= nil and (system.owner ~= nil or (system.holdings ~= nil and #system.holdings > 0))
end

---The size a gate between two systems is built in: a trunk route's at a capital, a realm's own inside it.
---@param a CivSystem
---@param b CivSystem
---@return integer
function Ways.sizeFor(a, b)
    if a.capital or b.capital then return 3 end
    if a.owner and a.owner == b.owner then return 2 end
    return 1
end

---Opens a way: gates at both ends, each its system's holder's.
---@param model CivModel
---@param index integer
---@param year number|nil When they were built
function Ways.open(model, index, year)
    local way = model.ways[index]
    local a, b = model.systems[way.a], model.systems[way.b]
    way.state, way.size, way.by, way.built = "active", Ways.sizeFor(a, b), { a.owner, b.owner }, year
    model.wayVersion = (model.wayVersion or 0) + 1
end

---Works out the ways of a history that has none yet, on the galaxy it ran on: gates between two civilized systems,
---and a way out of the start system in any case, its shortest link.
---@param model CivModel
---@param graph GalaxyGraph
function Ways.record(model, graph)
    if model.ways then return end
    model.ways = {}
    local out, shortest, least = false, nil, math.huge
    for index, link in ipairs(graph.links) do
        model.ways[index] = { a = link.a, b = link.b, state = "none" }
        local gated = Ways.civilized(model.systems[link.a]) and Ways.civilized(model.systems[link.b])
        if gated then Ways.open(model, index) end
        if link.a == graph.start or link.b == graph.start then
            out = out or gated
            if link.length < least then shortest, least = index, link.length end
        end
    end
    if not out and shortest then Ways.open(model, shortest) end
end

---Joins a system just settled to its civilized neighbours, under the open rule, once the ways are recorded.
---@param model CivModel
---@param system CivSystem
function Ways.join(model, system)
    if not model.ways or model.spread then return end
    for index, way in ipairs(model.ways) do
        if way.state == "none" and (way.a == system.id or way.b == system.id)
            and Ways.civilized(model.systems[way.a]) and Ways.civilized(model.systems[way.b]) then
            Ways.open(model, index, model.year)
        end
    end
end

return Ways

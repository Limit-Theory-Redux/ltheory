-- The ways between a history's systems: one record for each of the galaxy's links (`GalaxyGraph.links`, by its
-- index), kept by the history and saved with it, so what was built stays built whoever holds the systems later.
-- `GalaxyGates` shows them as gates.
--
-- A **stable wormhole** is there from the beginning: always open, nobody's, no gate needed. Every other way needs a
-- gate at both ends.
--
-- How civilization spreads is a ruleset (`CivModel.spread`, `Config/Gen/Rulesets/History`):
-- - `StandardSpread`: gates are built one by one (`Civ/SpreadProcess`), each as hard as its way (`difficulty`); what
--   passes between systems (trade, borders, war) passes over the ways that work: `system.open`, kept here.
-- - `OpenSpread` (`spread` nil): every link can be crossed while the history runs, and `record` works out which have
--   gates once, when the game first asks: those between two civilized systems. A system settled after that joins its
--   neighbours (`join`).
--
-- Design: doc/script/history.md ("Ways")

---@class CivWay
---@field a integer System ids, as the galaxy's link has them
---@field b integer
---@field kind string|nil "stable" for a stable wormhole; nil for a way that needs gates
---@field state GateState
---@field size integer|nil 1 to 3, a gate's size as it was built (`GalaxyGate.size`)
---@field by { [1]: integer|nil, [2]: integer|nil }|nil The factions that built the ends, the `a` end first
---@field built number|nil The year it was opened; nil when the history doesn't tell
---@field brought table<string, integer>|nil What was brought to mend its derelict gates, by the goods' names
---@field isNew boolean|nil Whether that is for a new pair
---@field readyAt number|nil When the gates that goods were brought for stand (the running game's clock)
---@field mended number|nil The year somebody the history doesn't know built them: they don't fall into ruin again
---@field hard number|nil How hard the way itself is, whatever lies at its end (`StandardSpread`)
local Ways = {}

---The spreading's rules a model runs by.
---@param model CivModel
---@return table
function Ways.rules(model)
    local rulesets = require("Config.Gen.Rulesets").History.Spread
    return rulesets[model.spread or "OpenSpread"] or rulesets.OpenSpread
end

---Whether a model spreads by the open rule.
---@param model CivModel
---@return boolean
function Ways.isOpen(model)
    return model.spread == nil
end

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

---Puts a system on another's list of what it reaches, or takes it off; the lists stay in id order.
local function reach(system, id, on)
    local list = system.open
    if not list then return end
    for i, other in ipairs(list) do
        if other == id then
            if not on then table.remove(list, i) end
            return
        end
        if other > id then
            if on then table.insert(list, i, id) end
            return
        end
    end
    if on then list[#list + 1] = id end
end

---Puts a way in a state, and with it what its two systems reach.
---@param model CivModel
---@param index integer
---@param state GateState
function Ways.set(model, index, state)
    local way = model.ways[index]
    way.state = state
    local a, b, on = model.systems[way.a], model.systems[way.b], Ways.works(state)
    reach(a, way.b, on)
    reach(b, way.a, on)
    model.wayVersion = (model.wayVersion or 0) + 1
end

---Opens a way with gates at both ends, each its system's holder's (or `builder`'s, where none holds it).
---@param model CivModel
---@param index integer
---@param year number|nil When they were built
---@param builder integer|nil A faction
function Ways.open(model, index, year, builder)
    local way = model.ways[index]
    local a, b = model.systems[way.a], model.systems[way.b]
    way.size, way.by, way.built = Ways.sizeFor(a, b), { a.owner or builder, b.owner or builder }, year
    Ways.set(model, index, "active")
end

---The way between two linked systems, by its index in `ways`.
---@param model CivModel
---@param from CivSystem
---@param to integer
---@return integer|nil index
function Ways.between(model, from, to)
    if from.ways then
        for i, id in ipairs(from.links) do
            if id == to then return from.ways[i] end
        end
        return nil
    end
    for index, way in ipairs(model.ways or {}) do
        if (way.a == from.id and way.b == to) or (way.b == from.id and way.a == to) then return index end
    end
    return nil
end

---Lays out a galaxy's ways before its history begins, under a rule that builds them one by one: none has a gate, the
---stable wormholes are open, and each has its own hardness: its length against the galaxy's mean link, more through a
---nebula and across the gap between two clusters. A wormhole's is 1, however far it leads.
---@param model CivModel
---@param graph GalaxyGraph
function Ways.begin(model, graph)
    if Ways.isOpen(model) then return end
    local GalaxyNebulae = require("Shared.Galaxy.GalaxyNebulae")
    local rules = Ways.rules(model)
    local total, count = 0, 0
    for _, link in ipairs(graph.links) do
        if link.kind ~= "stable" then total, count = total + link.length, count + 1 end
    end
    local mean = count > 0 and total / count or 1
    model.ways = {}
    for _, s in ipairs(model.systems) do s.open, s.ways = {}, {} end
    for index, link in ipairs(graph.links) do
        local a, b = model.systems[link.a], model.systems[link.b]
        local stable = link.kind == "stable"
        local hard = 1
        if not stable then
            hard = link.length / math.max(mean, 1e-6) * (1 + rules.nebula * GalaxyNebulae.share(graph, link.a, link.b))
            if a.cluster ~= b.cluster then hard = hard * rules.gap end
        end
        model.ways[index] = { a = link.a, b = link.b, kind = stable and "stable" or nil, state = "none", hard = hard }
        for i, id in ipairs(a.links) do if id == link.b then a.ways[i] = index end end
        for i, id in ipairs(b.links) do if id == link.a then b.ways[i] = index end end
        if stable then
            model.ways[index].size = 2
            Ways.set(model, index, "active")
        end
    end
end

---How hard it is to settle a system by a way: the way's own hardness, by how little life the system bears and how
---dangerous and lawless it is; ruins to move into halve it.
---@param model CivModel
---@param way CivWay
---@param system CivSystem The system at its far end
---@return number
function Ways.difficulty(model, way, system)
    local rules = Ways.rules(model)
    local lawless = (system.piracy or 0) * (1 - (system.order or 1))
    local d = (way.hard or 1) * (rules.habitable - system.habitability) / rules.habitableOver
        * (1 + rules.danger * (system.danger or 0)) * (1 + (model.rates.lawlessSettle or 0) * lawless)
    if system.freeStations > 0 then d = d * rules.ruins end
    return d * model.settleDifficulty
end

---The hardest way a faction dares in its era; before it can build gates, only over ways that work.
---@param model CivModel
---@param faction CivFaction
---@return number
function Ways.reachOf(model, faction)
    local rules = Ways.rules(model)
    return rules.reach + rules.reachPerEra * math.max(0, faction.era - rules.gateEra)
end

---Works out the ways of a history that has none yet, on the galaxy it ran on: gates between two civilized systems,
---and a way out of the start system in any case, its shortest link. Stable wormholes are open; one of an older save
---keeps the gates it had, where it had any.
---@param model CivModel
---@param graph GalaxyGraph
function Ways.record(model, graph)
    if model.ways then return end
    model.ways = {}
    local out, shortest, least = false, nil, math.huge
    for index, link in ipairs(graph.links) do
        local natural = link.kind == "stable"
        local way = { a = link.a, b = link.b, kind = natural and "stable" or nil, state = "none" }
        model.ways[index] = way
        local both = Ways.civilized(model.systems[link.a]) and Ways.civilized(model.systems[link.b])
        if both and (not natural or link.gated) then
            Ways.open(model, index)
        elseif natural then
            way.size = 2
            Ways.set(model, index, "active")
        end
        if link.a == graph.start or link.b == graph.start then
            out = out or Ways.works(way.state)
            if link.length < least then shortest, least = index, link.length end
        end
    end
    if not out and shortest then Ways.open(model, shortest) end
end

---Joins a system just settled to its civilized neighbours, under the open rule, once the ways are recorded.
---@param model CivModel
---@param system CivSystem
function Ways.join(model, system)
    if not model.ways or not Ways.isOpen(model) then return end
    for index, way in ipairs(model.ways) do
        if way.state == "none" and (way.a == system.id or way.b == system.id)
            and Ways.civilized(model.systems[way.a]) and Ways.civilized(model.systems[way.b]) then
            Ways.open(model, index, model.year)
        end
    end
end

---The systems a system is connected to over working ways, itself among them, through settled ones only.
---@param model CivModel
---@param from integer
---@return integer[] ids Nearest first; none when no one holds it
function Ways.region(model, from)
    local start = model.systems[from]
    if not start or not start.owner then return {} end
    local seen, list, head = { [from] = true }, { from }, 1
    while head <= #list do
        for _, id in ipairs(Ways.from(model.systems[list[head]])) do
            if not seen[id] and model.systems[id].owner then
                seen[id] = true
                list[#list + 1] = id
            end
        end
        head = head + 1
    end
    return list
end

return Ways

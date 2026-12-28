local Config = require("Config.Economy.PirateRealmConfig")
local Order = require("Shared.History.Civ.OrderProcess")
local Ways = require("Shared.History.Ways")

-- The galaxy's gates: a gate record at each end of each link (`GalaxyGraph.links`), plain data like
-- the graph, so navigation, the AI and the map know every gate whether its system is loaded or not.
-- A link can be crossed when the gates at both its ends work and let the traveller through.
--
-- Which links have gates, and what they are like, is the history's (`Shared/History/Ways`), which saves it: the
-- records here are made from it, and made again in place when it changes (`refresh`). Without a history, every link
-- has open gates that nobody owns.
--
-- Design: ai/inter-system-travel.md, section 2

---@alias GateState "none"|"building"|"active"|"damaged"|"closed"|"derelict"
---@alias GateAccess "open"|"allies"|"owner"

---@class GalaxyGate
---@field id integer
---@field link integer The link's index in `GalaxyGraph.links`
---@field system integer The system this end is in
---@field peer integer The gate at the link's other end
---@field toward integer The system the link leads to
---@field state GateState
---@field owner integer|nil The history faction that built it, whose style it has
---@field access GateAccess
---@field size integer 1 (one small ship at a time) to 3 (a trunk route's: capitals, several abreast)
---@field capacity number Crossings a minute
---@field seed integer Its design's seed
---@field name string
---@field passing PassingWormhole|nil The one of these it is an end of, which no link has
---@field isNatural boolean|nil A wormhole nobody made: no gate stands there, it asks no toll

---@class GalaxyGates
---@field list GalaxyGate[] By id
---@field bySystem table<integer, GalaxyGate[]> The gates in each system, by the link's other end's id
---@field byLink table<integer, { [1]: GalaxyGate, [2]: GalaxyGate }> Each link's gates (its `a` end first)
---@field model CivModel|nil The history the gates are from, which says what they charge
---@field version integer|nil The history's `wayVersion` they show
---@field changes integer How often they changed
local GalaxyGates = {}
GalaxyGates.__index = GalaxyGates

-- The ids of passing wormholes' ends start here, past every link's gates.
local PASSING_IDS = 1000000
-- Crossings a minute by size.
local CAPACITY = { 6, 12, 30 }

---@param x integer
---@return integer
local function mix(x)
    x = math.floor(x) % 4294967296
    x = (x * 2654435761 + 0x9e3779b9) % 4294967296
    return x
end

---The gates of `graph`, from the history `model` (nil: open gates on every link).
---@param graph GalaxyGraph
---@param model CivModel|nil
---@return GalaxyGates
function GalaxyGates.build(graph, model)
    local self = setmetatable({ list = {}, bySystem = {}, byLink = {}, model = model, changes = 0 },
        GalaxyGates)
    for id in pairs(graph.systems) do self.bySystem[id] = {} end
    if model then Ways.record(model, graph) end
    for index, link in ipairs(graph.links) do
        local ends = { { link.a, link.b }, { link.b, link.a } }
        local pair = {}
        for e, pairOf in ipairs(ends) do
            local here, there = pairOf[1], pairOf[2]
            local gate = {
                id = #self.list + 1,
                link = index,
                system = here,
                toward = there,
                state = "active",
                access = "open",
                size = 1,
                capacity = CAPACITY[1],
                seed = mix((graph.seed or 0) + index * 2 + e),
                name = (graph.systems[there].name or ("System " .. there)) .. " Gate",
            }
            self.list[gate.id] = gate
            pair[e] = gate
            table.insert(self.bySystem[here], gate)
        end
        pair[1].peer, pair[2].peer = pair[2].id, pair[1].id
        self.byLink[index] = pair
    end
    for _, gates in pairs(self.bySystem) do
        table.sort(gates, function(a, b) return a.toward < b.toward end)
    end
    self:refresh()
    return self
end

---What a way out of a system is called.
---@param gate GalaxyGate
---@param toward string The name of the system it leads to
---@return string
function GalaxyGates.nameOf(gate, toward)
    return toward .. (gate.isNatural and " Wormhole" or " Gate")
end

---Brings the gates up to the history's ways, when those changed since the last call.
---@return boolean changed
function GalaxyGates:refresh()
    local model = self.model
    if not model or self.version == (model.wayVersion or 0) then return false end
    self.version, self.changes = model.wayVersion or 0, self.changes + 1
    for index, way in ipairs(model.ways) do
        for e, gate in ipairs(self.byLink[index] or {}) do
            gate.state, gate.owner, gate.size = way.state, way.by and way.by[e], way.size or 1
            gate.capacity = CAPACITY[gate.size]
            gate.isNatural = way.kind == "stable" and not way.by or nil
            gate.name = GalaxyGates.nameOf(gate, gate.name:gsub(" %a+$", ""))
        end
    end
    return true
end

---Adds both ends of a wormhole that opened between two systems for a while. It is no link: no route goes over it.
---@param graph GalaxyGraph
---@param passing PassingWormhole
function GalaxyGates:addPassing(graph, passing)
    local ends = { { passing.a, passing.b }, { passing.b, passing.a } }
    for e, pair in ipairs(ends) do
        local id = PASSING_IDS + passing.id * 2 + e
        local gate = { id = id, peer = PASSING_IDS + passing.id * 2 + 3 - e, system = pair[1], toward = pair[2],
            state = "active", access = "open", size = passing.size, capacity = CAPACITY[passing.size],
            seed = passing.seed, isNatural = true, passing = passing }
        gate.name = GalaxyGates.nameOf(gate, graph.systems[pair[2]].name or ("System " .. pair[2]))
        self.list[id] = gate
        table.insert(self.bySystem[pair[1]], gate)
    end
    self.changes = self.changes + 1
end

---Takes a passing wormhole's ends away again.
---@param passing PassingWormhole
function GalaxyGates:removePassing(passing)
    for _, id in ipairs({ passing.a, passing.b }) do
        local gates = self.bySystem[id]
        for i = #gates, 1, -1 do
            if gates[i].passing == passing then
                self.list[gates[i].id] = nil
                table.remove(gates, i)
            end
        end
    end
    self.changes = self.changes + 1
end

---Whether a gate works: a ship can be taken through it.
---@param gate GalaxyGate
---@return boolean
function GalaxyGates.works(gate)
    return Ways.works(gate.state)
end

---The gate in system `here` that leads to system `there`, or nil when they are not linked.
---@param here integer
---@param there integer
---@return GalaxyGate|nil
function GalaxyGates:between(here, there)
    for _, gate in ipairs(self.bySystem[here] or {}) do
        if gate.toward == there then return gate end
    end
    return nil
end

---What a gate charges and the faction it is paid to: a pirate realm holding its system asks by the gate's
---size. A realm can rise while the game runs, so the history is asked for who holds the system now.
---@param model CivModel|nil
---@param gate GalaxyGate
---@return number toll, integer|nil owner
local function chargeOf(model, gate)
    local s = model and not gate.isNatural and model.systems[gate.system]
    local owner = s and GalaxyGates.works(gate) and s.owner or nil
    if owner and Order.isFreehold(model.factions[owner]) then return Config.gateToll * gate.size, owner end
    return 0, nil
end

---What a crossing from `here` to `there` costs, and the faction it is paid to: the dearer of the link's
---two gates, so leaving a pirate realm costs what coming to it does, and once between two of its systems.
---@param here integer
---@param there integer
---@return number toll, integer|nil owner
function GalaxyGates:tollOf(here, there)
    local gate = self:between(here, there)
    if not gate then return 0, nil end
    local toll, owner = chargeOf(self.model, gate)
    local farToll, farOwner = chargeOf(self.model, self.list[gate.peer])
    if farToll > toll then return farToll, farOwner end
    return toll, owner
end

---Whether the link from `here` to `there` can be crossed: both its gates work. (Access is the gate's to
---check for each traveller, `GateSystem`.)
---@param here integer
---@param there integer
---@return boolean
function GalaxyGates:crossable(here, there)
    local gate = self:between(here, there)
    return gate ~= nil and GalaxyGates.works(gate) and GalaxyGates.works(self.list[gate.peer])
end

---How many of the galaxy's links can be crossed, and how many there are.
---@return integer crossable, integer links
function GalaxyGates:count()
    local n = 0
    for _, pair in pairs(self.byLink) do
        if GalaxyGates.works(pair[1]) and GalaxyGates.works(pair[2]) then n = n + 1 end
    end
    return n, #self.list / 2
end

return GalaxyGates

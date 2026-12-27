local Config = require("Config.Economy.PirateRealmConfig")
local Order = require("Shared.History.Civ.OrderProcess")

-- The galaxy's gates: a gate record at each end of each link (`GalaxyGraph.links`), plain data like
-- the graph, so navigation, the AI and the map know every gate whether its system is loaded or not.
-- A link can be crossed when the gates at both its ends work and let the traveller through.
--
-- Which links have gates comes from the history (`CivModel`): a link whose two systems are both
-- civilized (held by a faction) has working gates, each end run by the faction that controls its
-- system; a link into uncivilized space has none, and the frontier is where the gates stop. The game's
-- start system always has a way out: without a gated link, its shortest link gets gates. Without a
-- history, every link has open gates that nobody owns.
--
-- Derived from the graph and the history alone, the same every time: a load derives them again.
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
---@field owner integer|nil The history faction that runs it
---@field access GateAccess
---@field size integer 1 (one small ship at a time) to 3 (a trunk route's: capitals, several abreast)
---@field capacity number Crossings a minute
---@field seed integer Its design's seed
---@field name string

---@class GalaxyGates
---@field list GalaxyGate[] By id
---@field bySystem table<integer, GalaxyGate[]> The gates in each system, by the link's other end's id
---@field byLink table<integer, { [1]: GalaxyGate, [2]: GalaxyGate }> Each link's gates (its `a` end first)
---@field model CivModel|nil The history the gates are from, which says what they charge
local GalaxyGates = {}
GalaxyGates.__index = GalaxyGates

-- Crossings a minute by size.
local CAPACITY = { 6, 12, 30 }

---@param x integer
---@return integer
local function mix(x)
    x = math.floor(x) % 4294967296
    x = (x * 2654435761 + 0x9e3779b9) % 4294967296
    return x
end

---Whether the history's system `id` is civilized: a faction controls it or holds stations in it.
local function civilized(model, id)
    local s = model and model.systems[id]
    if not s then return false end
    return s.owner ~= nil or (s.holdings ~= nil and #s.holdings > 0)
end

---The gates of `graph`, from the history `model` (nil: open gates on every link).
---@param graph GalaxyGraph
---@param model CivModel|nil
---@return GalaxyGates
function GalaxyGates.build(graph, model)
    local self = setmetatable({ list = {}, bySystem = {}, byLink = {}, model = model }, GalaxyGates)
    for id in pairs(graph.systems) do self.bySystem[id] = {} end
    local gated = {}
    for index, link in ipairs(graph.links) do
        gated[index] = model == nil or (civilized(model, link.a) and civilized(model, link.b))
    end
    -- The start system always has a way out: its shortest link, when none of its links is gated.
    local start = graph.start and graph.systems[graph.start]
    if start then
        local any, shortest, shortestLength = false, nil, math.huge
        for index, link in ipairs(graph.links) do
            if link.a == graph.start or link.b == graph.start then
                any = any or gated[index]
                if link.length < shortestLength then shortest, shortestLength = index, link.length end
            end
        end
        if not any and shortest then gated[shortest] = true end
    end
    for index, link in ipairs(graph.links) do
        local ends = { { link.a, link.b }, { link.b, link.a } }
        local pair = {}
        for e, pairOf in ipairs(ends) do
            local here, there = pairOf[1], pairOf[2]
            local hs = model and model.systems[here]
            local owner = gated[index] and hs and hs.owner or nil
            local size = 1
            if gated[index] then
                local ts = model and model.systems[there]
                if (hs and hs.capital) or (ts and ts.capital) then
                    size = 3
                elseif hs and ts and hs.owner and hs.owner == ts.owner then
                    size = 2
                end
            end
            local gate = {
                id = #self.list + 1,
                link = index,
                system = here,
                toward = there,
                state = gated[index] and "active" or "none",
                owner = owner,
                access = "open",
                size = size,
                capacity = CAPACITY[size],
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
    return self
end

---Whether a gate works: a ship can be taken through it.
---@param gate GalaxyGate
---@return boolean
function GalaxyGates.works(gate)
    return gate.state == "active" or gate.state == "damaged"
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
    local s = model and model.systems[gate.system]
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

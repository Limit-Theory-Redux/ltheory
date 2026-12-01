local CivRates = require("Shared.History.CivRates")

-- Design: doc/script/history.md

---@class CivSystem
---@field id integer
---@field x number Position in the galaxy, for distance and links
---@field y number
---@field links integer[] Neighbouring systems' ids
---@field owner integer|nil Faction id; nil for an unowned system
---@field stations number Production capacity, in stations (fractional while one is being built)
---@field pop number Population, millions
---@field credits number What its stations hold
---@field habitability number 0..1, how many people its stations can support
---@field capital boolean

---@class CivFaction
---@field id integer
---@field name string
---@field treasury number
---@field fleet number Ships of all roles
---@field research number
---@field era integer
---@field aggression number 0..1
---@field alive boolean
---@field brokeYears integer Years in a row the treasury could not pay its upkeep
---@field founded integer The year it was founded
---@field wars integer The wars it is in now
---@field lastWar integer|nil The event of the last war it went into
---@field foundingEvent integer|nil The event that founded it (a founding or a schism)

---A galaxy's civilizations over centuries, coarsely (doc/script/history.md): star systems with their
---population, stations and credits, factions with their treasury, fleet, research and era, and the
---tension, wars and treaties between them, stepped a year at a time by its processes
---(`Shared/History/Civ`), each about one thing. It is plain data (no entities, no engine), so it runs
---anywhere a Lua state does (a worker), and deterministic from its seed. Its rates come from the
---detailed economy (`CivRates`); its present seeds a generated universe.
---@class CivModel
local CivModel = Class("CivModel", function(self, options)
    options = options or {}
    self.rates = options.rates or CivRates
    self.rng = options.rng or RNG.Create(options.seed or 1)
    self.year = 0
    ---@type CivSystem[]
    self.systems = {}
    ---@type CivFaction[]
    self.factions = {}
    ---@type table<number, { tension: number, war: boolean, weariness: number, treaty: integer }> By `pairKey`
    self.relations = {}
    ---@type table<number, true> The `pairKey`s of the pairs at war
    self.activeWars = {}
    ---@type CivEvent[] What happened, in order: the history's record, which `Narrator` tells
    self.events = {}
    self.processes = {}
    self.nextFactionId = 1
end)

---@param process { name: string, step: fun(self: table, model: CivModel, years: number) }
function CivModel:register(process)
    self.processes[#self.processes + 1] = process
end

---The kinds of event a history records (`CivEvent.kind`).
CivModel.Kind = {
    Founding = "founding", Colony = "colony", FirstContact = "firstContact",
    WarDeclared = "warDeclared", WarEnded = "warEnded", Treaty = "treaty", Conquest = "conquest",
    Schism = "schism", Collapse = "collapse", Extinction = "extinction",
    Discovery = "discovery", Plague = "plague",
}

---@class CivEvent
---@field id integer Its index in `events`
---@field year number
---@field kind string A `CivModel.Kind`
---@field actors integer[] Faction ids (later also figures), the main actor first
---@field place integer|nil The system it happened in
---@field outcome string|nil What came of it, by kind (a war's end: "treaty" or "gone")
---@field magnitude number How much it changed: systems, people or ships at stake, on a common scale
---@field cause integer|nil The event that led to it, so events chain into stories

---Records an event at the current year and returns its id. Data only: `Narrator` tells it when shown.
---@param kind string A `CivModel.Kind`
---@param fields { actors: integer[], place: integer|nil, outcome: string|nil, magnitude: number|nil, cause: integer|nil }
---@return integer id
function CivModel:record(kind, fields)
    local id = #self.events + 1
    self.events[id] = {
        id = id, year = self.year, kind = kind, actors = fields.actors, place = fields.place,
        outcome = fields.outcome, magnitude = fields.magnitude or 1, cause = fields.cause,
    }
    return id
end

---A galaxy of `count` systems scattered on a disc, each linked to its `links` nearest, with `founders`
---factions each holding one system (its capital) and the rest unowned, to be settled.
---@param count integer
---@param founders integer
---@param links integer|nil
function CivModel:generate(count, founders, links)
    links = links or 3
    local rng = self.rng
    local radius = math.sqrt(count) * 10
    for id = 1, count do
        local angle, r = rng:getUniform() * 2 * math.pi, math.sqrt(rng:getUniform()) * radius
        self.systems[id] = {
            id = id, x = math.cos(angle) * r, y = math.sin(angle) * r, links = {}, owner = nil,
            stations = 0, pop = 0, credits = 0, habitability = 0.3 + 0.7 * rng:getUniform(), capital = false,
        }
    end
    -- Each system's nearest neighbours, both ways. A grid of cells keeps it near linear in `count`.
    local cell = 20
    local grid = {}
    local function key(gx, gy) return gx * 100003 + gy end
    for _, s in ipairs(self.systems) do
        local k = key(math.floor(s.x / cell), math.floor(s.y / cell))
        grid[k] = grid[k] or {}
        table.insert(grid[k], s)
    end
    for _, s in ipairs(self.systems) do
        local gx, gy = math.floor(s.x / cell), math.floor(s.y / cell)
        local near = {}
        for dx = -1, 1 do
            for dy = -1, 1 do
                for _, o in ipairs(grid[key(gx + dx, gy + dy)] or {}) do
                    if o ~= s then near[#near + 1] = { o, (o.x - s.x) ^ 2 + (o.y - s.y) ^ 2 } end
                end
            end
        end
        table.sort(near, function(a, b) return a[2] < b[2] end)
        for i = 1, math.min(links, #near) do self:link(s, near[i][1]) end
    end
    for _ = 1, math.min(founders, count) do
        local s
        repeat s = self.systems[rng:getInt(1, count)] until not s.owner
        local faction = self:found(nil)
        self:settle(s, faction, 6)
        s.capital = true
    end
end

---@param a CivSystem
---@param b CivSystem
function CivModel:link(a, b)
    for _, id in ipairs(a.links) do if id == b.id then return end end
    a.links[#a.links + 1] = b.id
    b.links[#b.links + 1] = a.id
end

---A new faction, from `parent`'s era and research when it splits off one.
---@param parent CivFaction|nil
---@return CivFaction
function CivModel:found(parent)
    local id = self.nextFactionId
    self.nextFactionId = id + 1
    local faction = {
        id = id, name = "Faction " .. id, treasury = 0, fleet = 0,
        research = parent and parent.research * 0.5 or 0, era = parent and parent.era or 1,
        aggression = self.rng:getUniform(), alive = true, brokeYears = 0, founded = self.year,
        wars = 0,
    }
    self.factions[id] = faction
    if not parent then
        faction.foundingEvent = self:record(CivModel.Kind.Founding, { actors = { id }, magnitude = 1 })
    end
    return faction
end

---Gives the system to the faction with `stations` stations and the people they support.
---@param system CivSystem
---@param faction CivFaction
---@param stations number
function CivModel:settle(system, faction, stations)
    system.owner = faction.id
    system.stations = math.max(system.stations, stations)
    system.pop = math.max(system.pop, stations * self.rates.popPerStation * system.habitability * 0.5)
end

---The most stations the system can hold, from its habitability.
---@param system CivSystem
---@return number
function CivModel:maxStations(system)
    return self.rates.minStations + self.rates.extraStations * system.habitability
end

-- Faction ids stay under this; a pair's key is a number (string keys would iterate in an order that
-- changes from run to run, as LuaJIT hashes strings with a random seed).
local PAIR = 2 ^ 24

---The key of a pair of factions, the same either way round.
---@param a integer
---@param b integer
---@return number
function CivModel.pairKey(a, b)
    if a > b then a, b = b, a end
    return a * PAIR + b
end

---The two faction ids of a pair's key, the lower first.
---@param key number
---@return integer a, integer b
function CivModel.pairOf(key)
    local a = math.floor(key / PAIR)
    return a, key - a * PAIR
end

---The relation between two factions (the same table either way round).
---@param a integer Faction id
---@param b integer
function CivModel:relation(a, b)
    local r = self.relations[CivModel.pairKey(a, b)]
    if not r then
        r = { tension = 0, war = false, weariness = 0, treaty = -1e9, warEvent = nil, contact = nil,
            lastEvent = nil }
        self.relations[CivModel.pairKey(a, b)] = r
    end
    return r
end

---Runs `years` years, a step of `stepYears` at a time.
---@param years number
---@param stepYears number|nil
function CivModel:run(years, stepYears)
    stepYears = stepYears or 1
    local target = self.year + years
    while self.year < target do
        local step = math.min(stepYears, target - self.year)
        for _, process in ipairs(self.processes) do process:step(self, step) end
        self.year = self.year + step
    end
end

---The factions alive, and the systems each owns.
---@return CivFaction[] alive, table<integer, CivSystem[]> owned
function CivModel:territory()
    local owned = {}
    for _, s in ipairs(self.systems) do
        if s.owner then
            owned[s.owner] = owned[s.owner] or {}
            table.insert(owned[s.owner], s)
        end
    end
    local alive = {}
    for _, f in pairs(self.factions) do if f.alive then alive[#alive + 1] = f end end
    table.sort(alive, function(a, b) return a.id < b.id end)
    return alive, owned
end

return CivModel

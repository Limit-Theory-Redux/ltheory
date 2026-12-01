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
---@field z number|nil Height, in a galaxy with height (`fromGalaxy`)
---@field cluster integer|nil The galaxy's cluster it lies in (`fromGalaxy`)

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
    ---@type table<string, { tension: number, war: boolean, weariness: number, treaty: integer }>
    self.relations = {}
    ---@type table<string, true> The relations' keys of the pairs at war
    self.activeWars = {}
    ---@type { year: integer, text: string }[]
    self.chronicle = {}
    self.processes = {}
    self.nextFactionId = 1
end)

---@param process { name: string, step: fun(self: table, model: CivModel, years: number) }
function CivModel:register(process)
    self.processes[#self.processes + 1] = process
end

---Logs a line of the chronicle at the current year.
---@param text string
function CivModel:note(text, ...)
    if select("#", ...) > 0 then text = string.format(text, ...) end
    self.chronicle[#self.chronicle + 1] = { year = self.year, text = text }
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

---The systems and links of a generated galaxy (`Shared/Galaxy`, `GalaxyGraph`), with `founders`
---factions each holding one system (its capital) and the rest unowned, to be settled. A system's
---habitability is the galaxy's (0..1) lifted to at least `minHabitability` (default 0.2), so that no
---system is barren. Capitals go to habitable systems, each in a different cluster while there are
---clusters left.
---@param graph GalaxyGraph
---@param founders integer
---@param minHabitability number|nil
function CivModel:fromGalaxy(graph, founders, minHabitability)
    minHabitability = minHabitability or 0.2
    local rng = self.rng
    for id, g in ipairs(graph.systems) do
        self.systems[id] = {
            id = id, x = g.x, y = g.y, z = g.z, links = {}, owner = nil, stations = 0, pop = 0, credits = 0,
            habitability = minHabitability + (1 - minHabitability) * g.habitability, capital = false,
            cluster = g.cluster,
        }
    end
    for _, l in ipairs(graph.links) do self:link(self.systems[l.a], self.systems[l.b]) end
    local takenCluster = {}
    for _ = 1, math.min(founders, #self.systems) do
        -- A draw weighted by habitability, in a cluster no capital has yet if there is one.
        local total, options = 0, {}
        local spare = #graph.clusters > 0
        for _, s in ipairs(self.systems) do
            if not s.owner and not takenCluster[s.cluster] then spare = false end
        end
        for _, s in ipairs(self.systems) do
            if not s.owner and (spare or not takenCluster[s.cluster]) then
                local w = s.habitability ^ 2
                options[#options + 1], total = s, total + w
            end
        end
        local r, pick = rng:getUniform() * total, options[#options]
        for _, s in ipairs(options) do
            r = r - s.habitability ^ 2
            if r <= 0 then
                pick = s
                break
            end
        end
        takenCluster[pick.cluster] = true
        local faction = self:found(nil)
        self:settle(pick, faction, 6)
        pick.capital = true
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

---The relation between two factions (the same table either way round).
---@param a integer Faction id
---@param b integer
function CivModel:relation(a, b)
    if a > b then a, b = b, a end
    local key = a .. ":" .. b
    local r = self.relations[key]
    if not r then
        r = { tension = 0, war = false, weariness = 0, treaty = -1e9 }
        self.relations[key] = r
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

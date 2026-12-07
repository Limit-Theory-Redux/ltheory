local CivRates = require("Shared.History.CivRates")
local NameCulture = require("Shared.History.NameCulture")

-- Traits a figure may have, two or three of them, which bias what they do.
local TRAITS = { "aggressive", "cautious", "ambitious", "brilliant", "cruel", "just", "pious" }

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
---@field ended integer|nil The year it fell, once it has
---@field culture NameCulture How its people name things
---@field ruler integer|nil Its ruler's figure id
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
    ---@type CivFigure[] The notable people, made when an event needs one
    self.figures = {}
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
    Succession = "succession", Coup = "coup", Assassination = "assassination",
}

---@class CivFigure
---@field id integer
---@field given string
---@field family string
---@field faction integer
---@field role string founder, ruler, admiral, scientist, rebel
---@field traits string[]
---@field born number
---@field died number|nil The year they died, once they have
---@field diesAt number|nil For figures nobody follows: the year they will die
---@field parent integer|nil
---@field successor integer|nil
---@field rival integer|nil
---@field deeds integer[] Their events' ids
---@field fame number The magnitudes of their deeds, summed
---@field fate string|nil How they ended

---@class CivEvent
---@field id integer Its index in `events`
---@field year number
---@field kind string A `CivModel.Kind`
---@field actors integer[] Faction ids (later also figures), the main actor first
---@field place integer|nil The system it happened in
---@field outcome string|nil What came of it, by kind (a war's end: "treaty" or "gone")
---@field figures integer[] The figures who took part, the main one first
---@field magnitude number How much it changed: systems, people or ships at stake, on a common scale
---@field cause integer|nil The event that led to it, so events chain into stories

---Records an event at the current year and returns its id. Data only: `Narrator` tells it when shown.
---@param kind string A `CivModel.Kind`
---@param fields { actors: integer[], figures: integer[]|nil, place: integer|nil, outcome: string|nil, magnitude: number|nil, cause: integer|nil }
---@return integer id
function CivModel:record(kind, fields)
    local id = #self.events + 1
    local magnitude = fields.magnitude or 1
    local figures = fields.figures or {}
    self.events[id] = {
        id = id, year = self.year, kind = kind, actors = fields.actors, figures = figures, place = fields.place,
        outcome = fields.outcome, magnitude = magnitude, cause = fields.cause,
    }
    for _, figureId in ipairs(figures) do
        local figure = self.figures[figureId]
        figure.deeds[#figure.deeds + 1] = id
        figure.fame = figure.fame + magnitude
    end
    return id
end

---A new figure of the faction, an adult now, named in its culture (keeping `opts.family`'s name for an
---heir). A ruler lives until the people process ends them; anyone else is given the year they'll die.
---@param faction CivFaction
---@param role string
---@param opts { family: string|nil, parent: integer|nil }|nil
---@return CivFigure
function CivModel:newFigure(faction, role, opts)
    opts = opts or {}
    local rng = self.rng
    local given, family = faction.culture:personName(rng, opts.family)
    local traits, used = {}, {}
    for _ = 1, rng:getInt(2, 3) do
        local t = TRAITS[rng:getInt(1, #TRAITS)]
        if not used[t] then used[t], traits[#traits + 1] = true, t end
    end
    local born = self.year - rng:getInt(25, 45)
    local figure = {
        id = #self.figures + 1, given = given, family = family, faction = faction.id, role = role,
        traits = traits, born = born, died = nil, parent = opts.parent, deeds = {}, fame = 0,
        -- A ruler (a founder, or a rebel who leads a breakaway) lives until the people process ends
        -- them and names a successor; anyone else is given the year they will die.
        diesAt = (role ~= "ruler" and role ~= "founder" and role ~= "rebel") and (born + rng:getInt(55, 90)) or nil,
    }
    self.figures[figure.id] = figure
    return figure
end

---Whether the figure is alive now; one whose set year has come dies of age here.
---@param figure CivFigure
---@return boolean
function CivModel:living(figure)
    if figure.died then return false end
    if figure.diesAt and figure.diesAt <= self.year then
        figure.died, figure.fate = figure.diesAt, figure.fate or "died"
        return false
    end
    return true
end

---Ends a figure's life now.
---@param figure CivFigure
---@param fate string
function CivModel:retire(figure, fate)
    if figure.died then return end
    figure.died, figure.fate = self.year, fate
end

---A living figure of the role in the faction, or a new one: the same admiral fights a faction's wars
---until they die.
---@param faction CivFaction
---@param role string
---@return CivFigure
function CivModel:figureFor(faction, role)
    faction.byRole = faction.byRole or {}
    local current = faction.byRole[role] and self.figures[faction.byRole[role]]
    if current and self:living(current) then return current end
    local figure = self:newFigure(faction, role)
    faction.byRole[role] = figure.id
    return figure
end

---@param figure CivFigure|nil
---@param trait string
---@return boolean
function CivModel:hasTrait(figure, trait)
    if not figure then return false end
    for _, t in ipairs(figure.traits) do if t == trait then return true end end
    return false
end

---A faction's aggression, as its ruler bends it: higher under an aggressive or cruel ruler, lower under
---a cautious or just one.
---@param faction CivFaction
---@return number
function CivModel:aggressionOf(faction)
    local ruler = faction.ruler and self.figures[faction.ruler]
    local a = faction.aggression
    if self:hasTrait(ruler, "aggressive") then a = a + 0.25 end
    if self:hasTrait(ruler, "cruel") then a = a + 0.15 end
    if self:hasTrait(ruler, "cautious") then a = a - 0.25 end
    if self:hasTrait(ruler, "just") then a = a - 0.1 end
    return math.max(0, a)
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
            id = id, x = math.cos(angle) * r, y = math.sin(angle) * r, z = 0, links = {}, owner = nil,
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

---A new faction, from `parent`'s era, research and (drifting) naming culture when it splits off one,
---with its founder as its first ruler.
---@param parent CivFaction|nil
---@return CivFaction
function CivModel:found(parent)
    local id = self.nextFactionId
    self.nextFactionId = id + 1
    local culture = NameCulture(self.rng, parent and parent.culture)
    local faction = {
        id = id, culture = culture, name = culture:factionName(self.rng), treasury = 0, fleet = 0,
        research = parent and parent.research * 0.5 or 0, era = parent and parent.era or 1,
        aggression = self.rng:getUniform(), alive = true, brokeYears = 0, founded = self.year,
        wars = 0,
    }
    self.factions[id] = faction
    local founder = self:newFigure(faction, parent and "rebel" or "founder")
    faction.ruler = founder.id
    if not parent then
        faction.foundingEvent = self:record(CivModel.Kind.Founding, { actors = { id }, figures = { founder.id }, magnitude = 1 })
    end
    return faction
end

---Ends the faction: it is no longer alive, and `ended` keeps the year.
---@param faction CivFaction
function CivModel:fall(faction)
    faction.alive, faction.ended = false, self.year
end

---Gives the system to the faction with `stations` stations and the people they support.
---@param system CivSystem
---@param faction CivFaction
---@param stations number
function CivModel:settle(system, faction, stations)
    system.owner = faction.id
    system.name = system.name or faction.culture:placeName(self.rng)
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
        -- Each process sees what the ones before it changed this step (owners, fleets, treasuries),
        -- so `territory()` is asked again by each rather than kept for the step.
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

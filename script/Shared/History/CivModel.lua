local Alike = require("Shared.Names.Alike")
local CivRates = require("Shared.History.CivRates")
local NameCulture = require("Shared.History.NameCulture")
local Ways = require("Shared.History.Ways")

-- Traits a figure may have, two or three of them, which bias what they do.
local TRAITS = { "aggressive", "cautious", "ambitious", "brilliant", "cruel", "just", "pious" }

-- Design: doc/script/history.md

---A faction's part of a system: its stations and the people they support there, and the ships it
---keeps there (a garrison, or a war fleet in an enemy's system).
---@class CivHolding
---@field faction integer
---@field stations number Production capacity, in stations (fractional while one is being built)
---@field pop number Population, millions
---@field fleet number Ships present, the home fleet's among them
---@field home CivHomeFleet|nil The battle groups its faction keeps there (`CivHomeFleetProcess`)
---@field admiral integer|nil The officer who leads them (`CivStrategyProcess:homeOfficer`)

---@class CivSystem
---@field id integer
---@field name string|nil
---@field x number Position in the galaxy, for distance and links
---@field y number
---@field links integer[] Neighbouring systems' ids
---@field holdings CivHolding[] The factions present, at most `maxHolders`, the largest (by stations) first
---@field freeStations number Stations no faction holds (left by a faction that fell), taken by the next settler
---@field freePop number People of no faction
---@field owner integer|nil The faction that controls it: the one that holds the most (`ControlProcess`)
---@field contested boolean Another faction holds nearly as much as the owner, in stations or ships
---@field rival integer|nil The strongest faction present after the owner
---@field stations number All its stations, held or not (`tally`)
---@field pop number All its people, millions (`tally`)
---@field credits number What its stations hold
---@field habitability number 0..1, how many people its stations can support
---@field capital boolean Its owner's capital
---@field z number|nil Height, in a galaxy with height (`fromGalaxy`)
---@field cluster integer|nil The galaxy's cluster it lies in (`fromGalaxy`)
---@field danger number 0..1, how hostile it is to settle (the galaxy's; 0 on a stand-in disc)
---@field region string|nil The galaxy's part it lies in (`fromGalaxy`)
---@field resources table<string, number>|nil Richness by kind, 0..1 (`fromGalaxy`)
---@field worlds integer How many of its planets people can live on (`worldsFor`), the best first
---@field colonies CivColony[] The colonies on its worlds, at most one a world
---@field order number|nil 0..1, how well its holder keeps the peace (`CivOrderProcess`)
---@field piracy number|nil 0..1, how much raiding its traffic draws (`CivOrderProcess`)
---@field security number|nil Credits a year its owner pays to keep order there (`CivInvestmentProcess`)
---@field lawless number|nil The year it fell into lawlessness, while it is lawless
---@field haven number|nil The year a pirate haven rose there, while there is one

---A colony: people living on one of a system's worlds (doc/script/history.md#colonies). Its people are
---its faction's holding's there, shared among the faction's colonies and stations by what each supports
---(`colonyPop`); a colony whose faction left is free, for the next settler to take.
---@class CivColony
---@field faction integer|nil Whose it is; nil when no one's
---@field world integer Which of the system's worlds, 1 the most habitable
---@field founded number The year it was founded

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
---@field fell integer|nil The year it fell, once it has
---@field culture NameCulture How its people name things
---@field ruler integer|nil Its ruler's figure id
---@field wars integer The wars it is in now
---@field lastWar integer|nil The event of the last war it went into
---@field foundingEvent integer|nil The event that founded it (a founding or a schism)
---@field cradle integer|nil The system it rose in: a founder's first capital, a breakaway's own system
---@field origin string[] What its cradle made it (`CivModel.Origin`): traits that bend what it does
---@field liege integer|nil The faction it holds allegiance to (`pledge`), or nil while it stands alone
---@field loyalty number|nil 0..1, how loyal it is to its liege (nil without one)
---@field swornAt number|nil The year it swore to its liege
---@field levyShare number|nil The share of its station tax it pays in levies, of late (0..1)
---@field levyIn number|nil The levies it takes a year, of late
---@field player boolean|nil The player's own faction (`Shared/Diplomacy/PlayerParty`)
---@field temper number|nil -0.1..0.1, how much more (or less) loyal it is by nature than its lot makes it

-- The modulus of the subjects' random streams (`CivModel:draw`): the prime 2^31 - 1.
local STREAM_M = 2147483647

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
    -- The seed of every subject's own random streams (`draw`, `happens`), so what befalls one faction
    -- or ruler doesn't hang on how often the others drew: the history comes out alike at any step.
    self.streamSeed = self.rng:getInt(1, STREAM_M - 1)
    -- The galaxy's own chances (plagues): a subject of `happens` like a faction.
    self.galaxy = { id = 0 }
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
    -- The most factions present in a system at once.
    self.maxHolders = options.maxHolders or 4
    -- How hard a new system is to settle: 1 as calibrated, more leaves more of the galaxy
    -- uncivilized, less civilizes more (`CivInvestmentProcess:settleNeighbour`).
    self.settleDifficulty = options.settleDifficulty or 1
    -- The rule civilization spreads by (`Shared/History/Ways`): a ruleset's name, or nil for the open rule.
    ---@type string|nil
    self.spread = options.spread ~= "OpenSpread" and options.spread or nil
    ---@type CivRemnant[] What the history left behind, for the live game to place later
    self.remnants = {}
    -- Remnants by a key of kind, system, faction and cause, to add to one (lookups only), and by system.
    self.remnantIndex = {}
    self.remnantsAt = {}
    ---@type CivWay[]|nil The ways between the systems, by the galaxy's link (`Shared/History/Ways`)
    self.ways = nil
    self.wayVersion = 0
    ---@type CivLegend[]|nil What of it is remembered by name (`Shared/History/Legends`), once it has run
    self.legends = nil
    ---@type LiveFight[]|nil The running game's fights under way (`Shared/History/LiveLegends`)
    self.fights = nil
    -- With `profile`, the CPU seconds each process took, by name.
    ---@type table<string, number>|nil
    self.timings = options.profile and {} or nil
    -- Bumped when who holds or controls a system, or who is alive, changes: `territory` and
    -- `holdingsByFaction` are kept until it does.
    self.version = 0
    self.cache = {}
    -- What names its peoples give (`NameCulture`): nil in a game saved with the older tongues, which goes on so.
    ---@type integer|nil
    self.naming = 2
end)

-- A subject's random streams: Lehmer's generator (`x · 48271 mod 2^31 - 1`), exact in doubles, kept
-- as one number a stream on the subject (plain data, saved with it).
local STREAM_A = 48271

---A stream's first state, from the model's seed, the subject's id and the stream's tag.
---@param seed number
---@param id number
---@param tag number
---@return number
local function streamStart(seed, id, tag)
    local x = (seed + id * 104729 + tag * 1299709) % STREAM_M
    if x == 0 then x = 1 end
    for _ = 1, 4 do x = (x * STREAM_A) % STREAM_M end
    return x
end

-- A small number for a kind of event, for its stream's tag.
local function kindTag(kind)
    local h = 0
    for i = 1, #kind do h = (h * 31 + kind:byte(i)) % 1000003 end
    return h + 1
end

---A number in (0, 1) from `subject`'s own stream (a faction, a figure or `galaxy`): what an event
---of the subject picks at random (a name, a successor, a system).
---@param subject { id: integer, rs: number|nil, role: string|nil }
---@return number
function CivModel:draw(subject)
    local x = subject.rs or streamStart(self.streamSeed or 1, subject.id or 0, subject.role and 2 or 1)
    x = (x * STREAM_A) % STREAM_M
    subject.rs = x
    return x / STREAM_M
end

local Stream = {}
Stream.__index = Stream
function Stream:getUniform() return self.model:draw(self.subject) end
function Stream:getInt(lo, hi) return lo + math.floor(self.model:draw(self.subject) * (hi - lo + 1)) end

---`subject`'s own stream as a generator (`getUniform`, `getInt`), for code that takes one.
---@param subject table
---@return { getUniform: fun(self): number, getInt: fun(self, lo: integer, hi: integer): integer }
function CivModel:streamOf(subject)
    return setmetatable({ model = self, subject = subject }, Stream)
end

---Whether an event of `kind` befalls `subject` over `years`, at `rate` a year: a hazard. The subject
---keeps a sum of the rate over time and, for each kind, a threshold drawn from a stream of the kind's
---own; the event happens when the sum passes it, and the threshold is drawn again. Over any steps,
---the same rates give the same events at the same times (within a step), however the steps fall. At
---most one a call: what passes the threshold beyond it carries to the next call (one of `years` 0
---checks it).
---@param subject table
---@param kind string
---@param rate number
---@param years number
---@return boolean
function CivModel:happens(subject, kind, rate, years)
    local hz = subject.hz
    if not hz then
        hz = { sum = {}, at = {}, rs = {} }
        subject.hz = hz
    end
    local add = rate * years
    local sum = (hz.sum[kind] or 0) + (add > 0 and add or 0)
    local at = hz.at[kind]
    if not at then
        at = -math.log(self:drawKind(subject, kind))
        hz.at[kind] = at
    end
    if sum < at then
        hz.sum[kind] = sum
        return false
    end
    hz.sum[kind] = sum - at
    hz.at[kind] = -math.log(self:drawKind(subject, kind))
    return true
end

---A number in (0, 1) from `subject`'s stream for `kind` (its thresholds in `happens`).
---@param subject table
---@param kind string
---@return number
function CivModel:drawKind(subject, kind)
    local rs = subject.hz.rs
    local x = rs[kind] or streamStart(self.streamSeed or 1, subject.id or 0, kindTag(kind) * (subject.role and 2 or 1))
    x = (x * STREAM_A) % STREAM_M
    rs[kind] = x
    return x / STREAM_M
end

---Marks the holdings, owners or living factions changed (`territory`, `holdingsByFaction`).
function CivModel:changed()
    self.version = self.version + 1
end

---A process steps with the model's years (`run`). A `continuous` one also takes steps of a fraction of
---a year: the live game steps it on each of its ticks, and `run` passes it over when told to
---(`skipContinuous`), so it is not stepped twice.
---@param process { name: string, continuous: boolean|nil, step: fun(self: table, model: CivModel, years: number) }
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
    -- A faction founds another inside its own space, sworn to it (`pledge`); a faction's allegiance
    -- changes (`AllegianceProcess`: outcome independent, switched or absorbed).
    Charter = "charter", Allegiance = "allegiance",
    -- A system's own events: a station founded in another's system, stations raided or seized in a
    -- war, and a system coming under another faction without a war.
    Foothold = "foothold", Raid = "raid", Seizure = "seizure", Dominance = "dominance",
    -- What the live game wrote into the history (`Modules/Strategy`): a battle fought in a system, a
    -- station lost in one, and the player's deeds (outcome station: one destroyed; built, lost: one of their own).
    Battle = "battle", StationLost = "stationLost", Deed = "deed",
    -- Good done by the player (`LiveDeeds`; outcome saved, relief or trail).
    GoodDeed = "goodDeed",
    -- Order and piracy (`CivOrderProcess`): a system falling into lawlessness and cleared again, and a
    -- pirate haven rising in one, becoming a pirate realm, or falling (`outcome` rose, realm or fell).
    -- A leader or a known officer killed in war (`CivStrategyProcess`; outcome "leader" for a leader).
    Fallen = "fallen",
    -- Two agreed on something, ended it or broke it (`Shared/Diplomacy/Accords`).
    Accord = "accord",
    Lawless = "lawless", Cleared = "cleared", Haven = "haven",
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
---@field experience table<string, number>|nil What they did, by field (`Careers`)
---@field trust number|nil How the goals they were given ended (`Careers.settle`)
---@field relieved number|nil The year they lost their post
---@field rose number|nil The year an admiral became their faction's ruler
---@field player boolean|nil The player, while they serve the faction as its admiral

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
---@field why string|nil The strongest reason for it when it was decided (`Reasons.Why`)
---@field whyOf integer|nil What the reason is about: an id whose kind goes by `why`
---@field lost number[]|nil The ships each of its actors lost, for a battle of the running game
---@field times integer|nil How many times it happened, for an entry that joins several (`LiveEntries`); nil for once
---@field played number|nil Seconds of play when the running game wrote it; nil for the past before the game
---@field grew number|nil Seconds of play when it was last added to
---@field near integer|nil The system it is about, for one of the running game with no `place` of its own
---@field legend integer|nil The legend its fight became (`LiveLegends`)

---Records an event at the current year and returns its id. Data only: `Narrator` tells it when shown.
---@param kind string A `CivModel.Kind`
---@param fields { actors: integer[], figures: integer[]|nil, place: integer|nil, outcome: string|nil,
---magnitude: number|nil, cause: integer|nil, who: string|nil, lost: number[]|nil, why: string|nil, whyOf: integer|nil }
---@return integer id
function CivModel:record(kind, fields)
    local id = #self.events + 1
    local magnitude = fields.magnitude or 1
    local figures = fields.figures or {}
    self.events[id] = {
        id = id, year = self.year, kind = kind, actors = fields.actors, figures = figures, place = fields.place,
        outcome = fields.outcome, magnitude = magnitude, cause = fields.cause, who = fields.who,
        lost = fields.lost, why = fields.why, whyOf = fields.whyOf,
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
    local rng = self:streamOf(faction)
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

---Who led the faction's ships in a system: the officer whose goal it is, the one of its home fleet there, else
---its admiral.
---@param faction CivFaction
---@param systemId integer
---@return CivFigure
function CivModel:admiralAt(faction, systemId)
    for _, goal in ipairs(faction.plan and faction.plan.goals or {}) do
        local officer = goal.system == systemId and goal.officer and self.figures[goal.officer]
        if officer and self:living(officer) then return officer end
    end
    local holding = self.systems[systemId] and self:holding(self.systems[systemId], faction.id)
    local admiral = holding and holding.admiral and self.figures[holding.admiral]
    if admiral and self:living(admiral) and admiral.faction == faction.id then return admiral end
    for _, id in ipairs(faction.officers or {}) do
        if self:living(self.figures[id]) then return self.figures[id] end
    end
    return self:figureFor(faction, "admiral")
end

---@param figure CivFigure|nil
---@param trait string
---@return boolean
function CivModel:hasTrait(figure, trait)
    if not figure then return false end
    for _, t in ipairs(figure.traits) do if t == trait then return true end end
    return false
end

---A faction's aggression, as its ruler and its cradle bend it: higher under an aggressive or cruel ruler
---or from a dangerous cradle, lower under a cautious or just one or from a rich cradle.
---@param faction CivFaction
---@return number
function CivModel:aggressionOf(faction)
    local ruler = faction.ruler and self.figures[faction.ruler]
    local a = faction.aggression
    if self:hasTrait(ruler, "aggressive") then a = a + 0.25 end
    if self:hasTrait(ruler, "cruel") then a = a + 0.15 end
    if self:hasTrait(ruler, "cautious") then a = a - 0.25 end
    if self:hasTrait(ruler, "just") then a = a - 0.1 end
    if self:fromOrigin(faction, CivModel.Origin.Martial) then a = a + 0.15 end
    if self:fromOrigin(faction, CivModel.Origin.Garden) then a = a - 0.1 end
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
            id = id, x = math.cos(angle) * r, y = math.sin(angle) * r, z = 0, links = {}, owner = nil, holdings = {},
            freeStations = 0, freePop = 0, contested = false, stations = 0, pop = 0, credits = 0,
            habitability = 0.3 + 0.7 * rng:getUniform(), capital = false, danger = 0, colonies = {},
            order = 0.2, piracy = 0.1,
        }
        self.systems[id].worlds = self:worldsFor(self.systems[id])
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
        self:setCradle(faction, s)
    end
end

---The systems and links of a generated galaxy (`Shared/Galaxy`, `GalaxyGraph`), with their names, and
---`founders` factions each holding one system (its capital) and the rest unowned, to be settled. A system's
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
            id = id, name = g.name, x = g.x, y = g.y, z = g.z, links = {}, owner = nil, holdings = {},
            freeStations = 0, freePop = 0, contested = false, stations = 0, pop = 0, credits = 0,
            habitability = minHabitability + (1 - minHabitability) * g.habitability, capital = false,
            cluster = g.cluster, danger = g.danger or 0, region = g.region, resources = g.resources,
            colonies = {}, order = 0.2, piracy = 0.1,
        }
        self.systems[id].worlds = self:worldsFor(self.systems[id])
    end
    for _, l in ipairs(graph.links) do self:link(self.systems[l.a], self.systems[l.b]) end
    Ways.begin(self, graph)
    -- Where ways have to be opened, one people rises in the start system's cluster.
    local home = not Ways.isOpen(self) and graph.systems[graph.start] and graph.systems[graph.start].cluster or nil
    local takenCluster = {}
    for _ = 1, math.min(founders, #self.systems) do
        -- A draw weighted by habitability, in a cluster no capital has yet if there is one.
        local total, options = 0, {}
        local spare = true
        for _, s in ipairs(self.systems) do
            if not s.owner and not takenCluster[s.cluster] then spare = false end
        end
        for _, s in ipairs(self.systems) do
            if not s.owner and (spare or not takenCluster[s.cluster]) and (not home or s.cluster == home) then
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
        takenCluster[pick.cluster], home = true, nil
        local faction = self:found(nil)
        self:settle(pick, faction, 6)
        pick.capital = true
        self:setCradle(faction, pick)
    end
end

---The distance between two systems, against the galaxy's mean link: 1 for a usual neighbour.
---@param a CivSystem
---@param b CivSystem
---@return number
function CivModel:reach(a, b)
    if not self.meanLink then
        local total, n = 0, 0
        for _, s in ipairs(self.systems) do
            for _, id in ipairs(s.links) do
                local o = self.systems[id]
                total, n = total + math.sqrt((s.x - o.x) ^ 2 + (s.y - o.y) ^ 2 + ((s.z or 0) - (o.z or 0)) ^ 2), n + 1
            end
        end
        self.meanLink = n > 0 and total / n or 1
    end
    local d = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + ((a.z or 0) - (b.z or 0)) ^ 2)
    return d / math.max(self.meanLink, 1e-6)
end

---@param a CivSystem
---@param b CivSystem
function CivModel:link(a, b)
    for _, id in ipairs(a.links) do if id == b.id then return end end
    a.links[#a.links + 1] = b.id
    b.links[#b.links + 1] = a.id
end

---Whether a realm of this galaxy, living or gone, has a name of its own already ("Varn" of the Varn Compact), or one
---easily taken for it ("Varne").
---@return fun(stem: string): boolean
function CivModel:realmNames()
    local stems = {}
    for _, faction in pairs(self.factions) do stems[#stems + 1] = (NameCulture.parts(faction.name)) end
    return function(stem) return Alike.any(stem, stems) end
end

---A new faction, from `parent`'s era, research and (drifting) naming culture when it splits off one,
---with its founder as its first ruler: a "founder", or for one split off a "rebel" unless `role` says.
---@param parent CivFaction|nil
---@param role string|nil
---@return CivFaction
function CivModel:found(parent, role)
    local id = self.nextFactionId
    self.nextFactionId = id + 1
    -- A faction broken away draws from its parent's stream (its schism is an event of the parent's).
    local rng = parent and self:streamOf(parent) or self.rng
    local culture = NameCulture(rng, parent and parent.culture)
    local faction = {
        id = id, culture = culture, name = culture:factionName(rng, self:realmNames()), treasury = 0, fleet = 0,
        research = parent and parent.research * 0.5 or 0, era = parent and parent.era or 1,
        aggression = rng:getUniform(), alive = true, brokeYears = 0, founded = self.year,
        wars = 0,
    }
    self.factions[id] = faction
    self:changed()
    local founder = self:newFigure(faction, role or (parent and "rebel" or "founder"))
    faction.ruler = founder.id
    if not parent then
        faction.foundingEvent = self:record(CivModel.Kind.Founding, { actors = { id }, figures = { founder.id }, magnitude = 1 })
    end
    return faction
end

---Settles the faction in the system with `stations` stations (or the free stations there, if more)
---and the people they support; it controls the system when no one did.
---@param system CivSystem
---@param faction CivFaction
---@param stations number
function CivModel:settle(system, faction, stations)
    local h = self:hold(system, faction.id)
    if not h then return end
    h.stations = h.stations + math.max(stations, system.freeStations)
    h.pop = math.max(h.pop, stations * self.rates.popPerStation * system.habitability * 0.5) + system.freePop
    if system.freeStations > 0 then
        -- Its ruins are lived in again.
        for _, r in ipairs(self.remnantsAt[system.id] or {}) do
            if r.kind == CivModel.Remnant.Ruins and not r.resettled then r.resettled = self.year end
        end
    end
    system.freeStations, system.freePop = 0, 0
    if #self:coloniesOf(system, faction.id) == 0 then self:colonize(system, faction) end
    system.name = system.name or faction.culture:placeName(self:streamOf(faction))
    if not system.owner then
        system.owner = faction.id
        self:changed()
    end
    self:tally(system)
    Ways.join(self, system)
end

-- Holdings ------------------------------------------------------------------------------------------

---The faction's holding in the system, or nil.
---@param system CivSystem
---@param factionId integer
---@return CivHolding|nil
function CivModel:holding(system, factionId)
    for _, h in ipairs(system.holdings) do
        if h.faction == factionId then return h end
    end
end

---What a holding weighs in its system: its stations, and its ships at half a station's share of the
---fleet (`fleetPerStation`), so a war fleet counts but a garrison doesn't outweigh its stations.
---@param h CivHolding
---@return number
function CivModel:influence(h)
    return h.stations + h.fleet * 0.5 / self.rates.fleetPerStation
end

---The faction's holding in the system, made empty when it has none. A system with `maxHolders`
---already makes room by pushing out its least holding of ships alone (a fleet passing through); with
---stations in all of them, nil.
---@param system CivSystem
---@param factionId integer
---@return CivHolding|nil
function CivModel:hold(system, factionId)
    local h = self:holding(system, factionId)
    if h then return h end
    local holdings = system.holdings
    if #holdings >= self.maxHolders then
        local least, leastAt = nil, nil
        for i, o in ipairs(holdings) do
            if o.stations <= 0 and (not least or self:influence(o) < self:influence(least)) then least, leastAt = o, i end
        end
        if not least then return nil end
        system.freePop = system.freePop + least.pop
        table.remove(holdings, leastAt)
    end
    h = { faction = factionId, stations = 0, pop = 0, fleet = 0 }
    holdings[#holdings + 1] = h
    self:changed()
    return h
end

---Moves `share` of one faction's stations and people in the system to another (a takeover is a shift
---of holdings): `kept` of the stations (and a little more of the people) survive the change of hands.
---@param system CivSystem
---@param from CivHolding
---@param toFaction integer
---@param share number 0..1
---@param kept number 0..1
---@return number moved Stations taken from `from`
function CivModel:shift(system, from, toFaction, share, kept)
    local to = self:hold(system, toFaction)
    local stations, pop = from.stations * share, from.pop * share
    from.stations, from.pop = from.stations - stations, from.pop - pop
    -- Driven out, its colonies there pass to the taker.
    if share >= 1 and to then self:takeColonies(system, from.faction, toFaction) end
    if to then
        to.stations = to.stations + stations * kept
        to.pop = to.pop + pop * math.min(1, kept + 0.05)
    else
        system.freeStations = system.freeStations + stations * kept
        system.freePop = system.freePop + pop
    end
    return stations
end

---Takes the faction out of the system: its stations and people stay, held by no one, as ruins
---(`remnant`) when there is a station's worth.
---@param system CivSystem
---@param factionId integer
---@param cause integer|nil The event that made it leave
function CivModel:release(system, factionId, cause)
    for i, h in ipairs(system.holdings) do
        if h.faction == factionId then
            if h.stations >= 0.5 then self:remnant(CivModel.Remnant.Ruins, system, factionId, h.stations, cause) end
            system.freeStations = system.freeStations + h.stations
            system.freePop = system.freePop + h.pop
            table.remove(system.holdings, i)
            break
        end
    end
    self:freeColonies(system, factionId)
    if system.owner == factionId then
        system.owner, system.capital = nil, false
        -- No one keeps the peace now.
        system.order = (system.order or 0.5) * 0.5
    end
    self:changed()
    self:tally(system)
end

---A faction falls, recorded as `kind` (a collapse, or its end) with `fields`' outcome, magnitude and
---cause: its ruler, if living, falls with it, and it leaves every system it was in, its stations left
---as ruins (caused by its fall) to whoever comes next.
---@param faction CivFaction
---@param kind string `CivModel.Kind.Collapse` or `Extinction`
---@param fields { outcome: string|nil, magnitude: number|nil, cause: integer|nil }
---@return integer event Its fall
function CivModel:collapse(faction, kind, fields)
    local ruler = self.figures[faction.ruler]
    local event = self:record(kind, { actors = { faction.id }, figures = ruler and not ruler.died and { ruler.id } or {},
        outcome = fields.outcome, magnitude = fields.magnitude, cause = fields.cause })
    faction.alive = false
    faction.fell = self.year
    self:changed()
    for _, s in ipairs(self.systems) do
        if s.owner == faction.id or self:holding(s, faction.id) then self:release(s, faction.id, event) end
    end
    if ruler then self:retire(ruler, "fell with " .. faction.name) end
    -- Its sub-factions stand alone.
    for _, f in ipairs(self.factions) do
        if f.liege == faction.id then self:pledge(f, nil) end
    end
    return event
end

-- Allegiance ----------------------------------------------------------------------------------------

---Makes `liege` the faction's liege, `loyalty` loyal (0..1), or (no liege) frees it. Governing and
---being a sub-faction are relations a faction holds now, not kinds of faction; any faction can be either.
---@param faction CivFaction
---@param liege CivFaction|nil
---@param loyalty number|nil
function CivModel:pledge(faction, liege, loyalty)
    faction.liege = liege and liege.id or nil
    faction.loyalty = liege and math.max(0, math.min(1, loyalty or 0.5)) or nil
    faction.swornAt = liege and self.year or nil
    faction.temper = liege and (self:draw(faction) - 0.5) * 0.2 or nil
    self:changed()
end

---The faction's liege, while it has one that stands.
---@param faction CivFaction
---@return CivFaction|nil
function CivModel:liegeOf(faction)
    local liege = faction.liege and self.factions[faction.liege]
    return liege and liege.alive and liege or nil
end

---The living factions sworn to the faction (not theirs in turn).
---@param faction CivFaction
---@return CivFaction[]
function CivModel:subjectsOf(faction)
    local subjects = {}
    for _, f in ipairs(self.factions) do
        if f.alive and f.liege == faction.id then subjects[#subjects + 1] = f end
    end
    return subjects
end

---Whether one of the two factions is the other's liege.
---@param a integer
---@param b integer
---@return boolean
function CivModel:sworn(a, b)
    local fa, fb = self.factions[a], self.factions[b]
    return (fa and fa.liege == b) or (fb and fb.liege == a) or false
end

---Whether two factions share an origin (`Origin`): a trait in common, or none either. A faction founded
---in a governor's space that shares its origin starts as its sub-faction.
---@param a CivFaction
---@param b CivFaction
---@return boolean
function CivModel:sameOrigin(a, b)
    local oa, ob = a.origin or {}, b.origin or {}
    if #oa == 0 and #ob == 0 then return true end
    for _, t in ipairs(oa) do
        if self:fromOrigin(b, t) then return true end
    end
    return false
end

---The faction's realm: the systems it governs (owns) and those its sub-factions govern, theirs in turn
---too. A system's governor is its owner (`ControlProcess`); the space round a planet is the live game's
---(the history has no planets).
---@param faction CivFaction
---@return CivSystem[]
function CivModel:realm(faction)
    local _, owned = self:territory()
    local systems, seen, queue = {}, { [faction.id] = true }, { faction }
    local head = 1
    while head <= #queue do
        local f = queue[head]
        head = head + 1
        for _, s in ipairs(owned[f.id] or {}) do systems[#systems + 1] = s end
        for _, sub in ipairs(self:subjectsOf(f)) do
            if not seen[sub.id] then
                seen[sub.id] = true
                queue[#queue + 1] = sub
            end
        end
    end
    return systems
end

-- Origins and remnants ------------------------------------------------------------------------------

---What a faction's cradle can make it, and how each bends what it does:
--- - hardy (a harsh cradle, habitability under 0.45): settles harsh systems more easily;
--- - garden (a rich cradle, 0.8 or more): content, less aggressive;
--- - martial (a dangerous cradle, danger 0.5 or more): more aggressive;
--- - insular (a cradle with two links or fewer): founds fewer footholds abroad;
--- - prospector (a cradle rich in rare resources or metals, 0.75 or 0.9 and more): puts more of its tax
---   into research.
CivModel.Origin = { Hardy = "hardy", Garden = "garden", Martial = "martial", Insular = "insular", Prospector = "prospector" }

---Records the system a faction rose in and the traits it took from it (`Origin`).
---@param faction CivFaction
---@param system CivSystem
function CivModel:setCradle(faction, system)
    faction.cradle = system.id
    local origin = {}
    if system.habitability < 0.45 then origin[#origin + 1] = CivModel.Origin.Hardy end
    if system.habitability >= 0.8 then origin[#origin + 1] = CivModel.Origin.Garden end
    if (system.danger or 0) >= 0.5 then origin[#origin + 1] = CivModel.Origin.Martial end
    if #system.links <= 2 then origin[#origin + 1] = CivModel.Origin.Insular end
    local res = system.resources
    if res and ((res.Rare or 0) >= 0.75 or (res.Metals or 0) >= 0.9) then origin[#origin + 1] = CivModel.Origin.Prospector end
    faction.origin = origin
end

---Whether the faction's cradle gave it the trait.
---@param faction CivFaction
---@param trait string A `CivModel.Origin`
---@return boolean
function CivModel:fromOrigin(faction, trait)
    for _, t in ipairs(faction.origin or {}) do if t == trait then return true end end
    return false
end

---The kinds of remnant a history leaves (`CivRemnant.kind`).
CivModel.Remnant = {
    -- Stations a faction left behind: driven out, fallen or gone; lived in again once resettled.
    Ruins = "ruins",
    -- Stations wrecked in a war (raids, and what a takeover destroys).
    Wreckage = "wreckage",
    -- Ships lost in a system's battles of a war: a battlefield.
    Battlefield = "battlefield",
    -- A pirate haven's den, left when the haven fell (its faction is the one that cleared it, or the
    -- pirate realm that held it).
    Haven = "haven",
}

---@class CivRemnant
---@field id integer
---@field kind string A `CivModel.Remnant`
---@field system integer
---@field faction integer Whose stations or ships they were (a battlefield: one side)
---@field other integer|nil The enemy (a battlefield's other side, a wreck's destroyer)
---@field year number When it began
---@field last number When it last grew
---@field amount number Stations (ruins, wreckage) or ships (a battlefield)
---@field lostA number|nil A battlefield: the ships of `faction` in `amount`
---@field lostB number|nil And of `other`
---@field cause integer|nil The event that left it (a war, a collapse)
---@field resettled number|nil Ruins: the year someone settled among them

---Adds to what the history leaves in the system: one remnant per kind, system, faction and cause, which
---grows as more is left (a war's raids on a system make one wreck field). Data only, for later.
---@param kind string A `CivModel.Remnant`
---@param system CivSystem
---@param faction integer
---@param amount number
---@param cause integer|nil
---@param other integer|nil
---@return CivRemnant
function CivModel:remnant(kind, system, faction, amount, cause, other)
    local key = kind .. ":" .. system.id .. ":" .. faction .. ":" .. (cause or 0)
    local r = self.remnantIndex[key]
    if r and not r.resettled then
        r.amount, r.last = r.amount + amount, self.year
        return r
    end
    r = { id = #self.remnants + 1, kind = kind, system = system.id, faction = faction, other = other, year = self.year,
        last = self.year, amount = amount, cause = cause }
    self.remnants[r.id] = r
    self.remnantIndex[key] = r
    self.remnantsAt[system.id] = self.remnantsAt[system.id] or {}
    table.insert(self.remnantsAt[system.id], r)
    return r
end

-- Holdings this small are gone: a fraction of a station with no ships.
local MIN_STATIONS, MIN_FLEET = 0.05, 0.5

---Larger holdings first, then by faction id.
local function byStations(a, b)
    if a.stations ~= b.stations then return a.stations > b.stations end
    return a.faction < b.faction
end

---The system's totals from its holdings: frees the colonies of those without stations, drops the
---empty ones, orders the rest by stations (most first, then by faction id), and finds its rival (the
---strongest present after the owner) and whether it is contested: the rival weighs `contestShare` of
---the owner or more. The owner itself is the control process's to change.
---@param system CivSystem
function CivModel:tally(system)
    local holdings = system.holdings
    for i = #holdings, 1, -1 do
        local h = holdings[i]
        -- A colony lives by its faction's stations there: with them gone, its people are on their own.
        if h.stations < MIN_STATIONS then self:freeColonies(system, h.faction) end
        if h.stations < MIN_STATIONS and h.fleet < MIN_FLEET then
            system.freeStations = system.freeStations + h.stations
            system.freePop = system.freePop + h.pop
            table.remove(holdings, i)
            self:changed()
        end
    end
    if #holdings <= 1 then
        -- One faction or none: no rival, nothing to contest.
        local h = holdings[1]
        system.stations = system.freeStations + (h and h.stations or 0)
        system.pop = system.freePop + (h and h.pop or 0)
        system.rival, system.contested = nil, false
        return
    end
    table.sort(holdings, byStations)
    local stations, pop = system.freeStations, system.freePop
    local top, rival = 0, nil
    local own = system.owner and self:holding(system, system.owner)
    for _, h in ipairs(holdings) do
        stations, pop = stations + h.stations, pop + h.pop
        if h ~= own then
            local w = self:influence(h)
            if w > top then top, rival = w, h end
        end
    end
    system.stations, system.pop = stations, pop
    system.rival = rival and rival.faction or nil
    local lead = own and self:influence(own) or 0
    system.contested = rival ~= nil and top >= self.contestShare * lead
end

-- A system is contested when its rival weighs this share of its owner, or more.
CivModel.contestShare = 0.4

---Each faction's holdings, in system order: faction id to { system, holding } pairs. Kept until the
---holdings change (`changed`): read it, don't change it.
---@return table<integer, { [1]: CivSystem, [2]: CivHolding }[]>
function CivModel:holdingsByFaction()
    local cache = self.cache
    if cache.byFactionAt == self.version then return cache.byFaction end
    local by = {}
    for _, s in ipairs(self.systems) do
        for _, h in ipairs(s.holdings) do
            local list = by[h.faction]
            if not list then list = {} by[h.faction] = list end
            list[#list + 1] = { s, h }
        end
    end
    cache.byFaction, cache.byFactionAt = by, self.version
    return by
end

---Whether two factions fight now: at war, with no truce between them (`truces`).
---@param a integer
---@param b integer
---@return boolean
function CivModel:atWar(a, b)
    local key = CivModel.pairKey(a, b)
    return a ~= b and self.activeWars[key] == true and not (self.truces and self.truces[key])
end

-- Colonies -----------------------------------------------------------------------------------------

-- The tag of a system's worlds' stream (`worldsFor`).
local WORLDS_TAG = 7001
-- No colonies, for a system made without them.
local NONE = {}

---How many worlds a system has that people can live on: about three at the best habitability, none
---to one at the poorest, at most `maxWorlds`; drawn from the system's own stream, so no other draw
---moves.
---@param system CivSystem
---@return integer
function CivModel:worldsFor(system)
    local u = streamStart(self.streamSeed, system.id, WORLDS_TAG) / STREAM_M
    return math.max(0, math.min(self.rates.maxWorlds, math.floor(system.habitability * 3 + u)))
end

---How habitable a system's `world` is: the system's habitability for its best, less for each after.
---@param system CivSystem
---@param world integer
---@return number
function CivModel:worldHabitability(system, world)
    return system.habitability * math.max(0.25, 1 - 0.3 * (world - 1))
end

---The faction's colonies in the system.
---@param system CivSystem
---@param factionId integer
---@return CivColony[]
function CivModel:coloniesOf(system, factionId)
    local out = {}
    for _, c in ipairs(system.colonies or NONE) do
        if c.faction == factionId then out[#out + 1] = c end
    end
    return out
end

---Founds the faction a colony on the system's best world without one, or takes over the best free
---colony there, as it chooses first. Nil when every world is lived on (or the system has none).
---@param system CivSystem
---@param faction CivFaction
---@return CivColony|nil
function CivModel:colonize(system, faction)
    system.colonies = system.colonies or {}
    local taken, best = {}, nil
    for _, c in ipairs(system.colonies or NONE) do
        taken[c.world] = c
        if not c.faction and (not best or c.world < best.world) then best = c end
    end
    for world = 1, system.worlds or 0 do
        if not taken[world] and (not best or world < best.world) then
            best = { faction = nil, world = world, founded = self.year }
            system.colonies[#system.colonies + 1] = best
            break
        end
    end
    if not best then return nil end
    best.faction = faction.id
    return best
end

---Gives every system its worlds and colonies when it has none (a model saved before colonies): each
---faction holding stations there gets a colony, the largest first, as settling would have given it.
function CivModel:ensureColonies()
    for _, system in ipairs(self.systems) do
        if not system.colonies then
            system.colonies = {}
            system.worlds = self:worldsFor(system)
            for _, h in ipairs(system.holdings) do
                if h.stations > 0 then self:colonize(system, self.factions[h.faction]) end
            end
        end
    end
end

---The faction's colonies in the system are free: its people left them.
---@param system CivSystem
---@param factionId integer
function CivModel:freeColonies(system, factionId)
    for _, c in ipairs(system.colonies or NONE) do
        if c.faction == factionId then c.faction = nil end
    end
end

---The faction's colonies in the system pass to another, which holds stations there (a conquest, or a
---holding that breaks away).
---@param system CivSystem
---@param from integer
---@param to integer
function CivModel:takeColonies(system, from, to)
    for _, c in ipairs(system.colonies or NONE) do
        if c.faction == from then c.faction = to end
    end
end

---How many people a colony supports: `colonyPop` on a world of full habitability.
---@param system CivSystem
---@param colony CivColony
---@return number
function CivModel:colonyCapacity(system, colony)
    return self.rates.colonyPop * self:worldHabitability(system, colony.world)
end

---How many people a holding's stations and colonies support: its stations' crews and its colonies.
---@param system CivSystem
---@param h CivHolding
---@return number
function CivModel:supported(system, h)
    local n = h.stations * self.rates.popPerStation * system.habitability
    for _, c in ipairs(system.colonies or NONE) do
        if c.faction == h.faction then n = n + self:colonyCapacity(system, c) end
    end
    return n
end

---A colony's people: its share of its faction's people in the system, by what it supports.
---@param system CivSystem
---@param colony CivColony
---@return number Millions
function CivModel:colonyPop(system, colony)
    local h = colony.faction and self:holding(system, colony.faction)
    if not h then return 0 end
    return h.pop * self:colonyCapacity(system, colony) / math.max(self:supported(system, h), 1e-9)
end

---All the people living on the system's colonies.
---@param system CivSystem
---@return number Millions
function CivModel:colonyPeople(system)
    local n = 0
    for _, c in ipairs(system.colonies or NONE) do
        if c.faction then n = n + self:colonyPop(system, c) end
    end
    return n
end

---A colony's size by its people: "outpost", "settlement" or "city".
---@param system CivSystem
---@param colony CivColony
---@return string
function CivModel:colonySize(system, colony)
    local pop = self:colonyPop(system, colony)
    if pop >= self.rates.cityPop then return "city" end
    if pop >= self.rates.settlementPop then return "settlement" end
    return "outpost"
end

---What a holding weighs in who controls its system: its stations, and each colony of its there as
---`colonyWeight` stations.
---@param system CivSystem
---@param h CivHolding
---@return number
function CivModel:standing(system, h)
    local n = h.stations
    for _, c in ipairs(system.colonies or NONE) do
        if c.faction == h.faction then n = n + self.rates.colonyWeight end
    end
    return n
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

---The registered process of a name, or nil.
---@param name string
---@return table|nil
function CivModel:process(name)
    for _, process in ipairs(self.processes) do
        if process.name == name then return process end
    end
    return nil
end

---Runs `years` years, a step of `stepYears` at a time; with `skipContinuous`, the continuous processes
---are left to their caller (`register`).
---@param years number
---@param stepYears number|nil
---@param skipContinuous boolean|nil
function CivModel:run(years, stepYears, skipContinuous)
    -- `onStep(model)`, when set, runs after each step: a caller spreading a long history over frames
    -- yields there.
    stepYears = stepYears or 1
    local target = self.year + years
    while self.year < target do
        local step = math.min(stepYears, target - self.year)
        -- Each process sees what the ones before it changed this step (owners, fleets, treasuries),
        -- so `territory()` is kept only until something changes owners (`changed`), never for a step.
        local timings = self.timings
        if timings then
            for _, process in ipairs(self.processes) do
                if not (skipContinuous and process.continuous) then
                    local t = os.clock()
                    process:step(self, step)
                    timings[process.name] = (timings[process.name] or 0) + os.clock() - t
                end
            end
        else
            for _, process in ipairs(self.processes) do
                if not (skipContinuous and process.continuous) then process:step(self, step) end
            end
        end
        self.year = self.year + step
        if self.onStep then self.onStep(self) end
    end
end

---The factions alive, and the systems each controls. The player's (`CivFaction.player`) is in the second only: no
---process decides for it. Kept until they change (`changed`): read them,
---don't change them.
---@return CivFaction[] alive, table<integer, CivSystem[]> owned
function CivModel:territory()
    local cache = self.cache
    if cache.territoryAt == self.version then return cache.alive, cache.owned end
    local owned = {}
    for _, s in ipairs(self.systems) do
        if s.owner then
            owned[s.owner] = owned[s.owner] or {}
            table.insert(owned[s.owner], s)
        end
    end
    local alive = {}
    for _, f in ipairs(self.factions) do if f.alive and not f.player then alive[#alive + 1] = f end end
    cache.alive, cache.owned, cache.territoryAt = alive, owned, self.version
    return alive, owned
end

return CivModel

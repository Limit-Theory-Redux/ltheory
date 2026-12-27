-- Chronicle testbed: runs the coarse history model (`Shared/History`) for each galaxy size given, for
-- the years given, in the game's own Lua (as generation would), logs the real time each takes and a
-- summary (factions, events by kind, the largest factions, how many systems several factions share and
-- how many are contested) and the checks every history must pass (valid references, causes before what
-- they cause, nothing after a faction's end, holdings of living factions only, at most a few a system,
-- each system controlled by a faction that holds stations there), and quits.
--
--   LTHEORY_MUTE=1 LTHEORY_CHRONICLE_SIZES=3,100,1000 LTHEORY_CHRONICLE_YEARS=2000 ./bin/ltr Testbeds/Chronicle
--
-- Environment (all optional):
--   LTHEORY_CHRONICLE_SIZES  systems in each galaxy, comma separated (default "3,100,1000")
--   LTHEORY_CHRONICLE_YEARS  years of history (default 2000)
--   LTHEORY_CHRONICLE_SEED   the model's seed (default 1)
--   LTHEORY_CHRONICLE_LOG    a text file for the last galaxy's whole chronicle
--   LTHEORY_CHRONICLE_GALAXY a galaxy ruleset (`Config.Gen.Rulesets.Galaxies`, e.g. StandardGalaxy):
--                            run on a generated galaxy of each size instead of the model's own disc
--   LTHEORY_CHRONICLE_DIFFICULTY how hard new systems are to settle (`CivModel.settleDifficulty`,
--                            default GenConfig's `historySettleDifficulty`)
--   LTHEORY_CHRONICLE_STARTS game seeds, comma separated or a range ("1-20"): instead of the above, for
--                            each the galaxy and history a new game of that seed makes, and the
--                            factions, stations, ships and relations its start system is seeded with
--   LTHEORY_GALAXY           with LTHEORY_CHRONICLE_STARTS, the new game's galaxy: its size and dimensions, as
--                            "Small,3" (`GalaxySettings.fromText`, default New Game's own defaults)
-- Design: doc/script/history.md

local Application = require('States.Application')
local History     = require('Shared.History')
local Galaxy      = require('Shared.Galaxy')

---@class ChronicleTestbed: Application
local ChronicleTest = Subclass("ChronicleTestbed", Application)

local YEARS = tonumber(os.getenv('LTHEORY_CHRONICLE_YEARS')) or 2000
-- An export of one galaxy's history as JSON, for the presentation's maps, timelapse and charts.
local EXPORT = os.getenv('LTHEORY_CHRONICLE_EXPORT')
local EXPORT_SIZE = tonumber(os.getenv('LTHEORY_CHRONICLE_EXPORT_SIZE')) or 100
local EXPORT_EVERY = tonumber(os.getenv('LTHEORY_CHRONICLE_EXPORT_EVERY')) or 2
local SEED = tonumber(os.getenv('LTHEORY_CHRONICLE_SEED')) or 1
local DIFFICULTY = tonumber(os.getenv('LTHEORY_CHRONICLE_DIFFICULTY')) or Config.gen.historySettleDifficulty

---Runs one galaxy's history and logs it.
---@param count integer
---@return CivModel model
function ChronicleTest:runGalaxy(count)
    local clock = TimeStamp.Now()
    local graph
    local galaxyRuleset = os.getenv('LTHEORY_CHRONICLE_GALAXY')
    if galaxyRuleset then
        local Rulesets = require('Config.Gen.Rulesets')
        local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
        local ruleset = GalaxySettings.apply(Rulesets.Galaxies[galaxyRuleset] or Rulesets.Galaxies.StandardGalaxy,
            { count = count })
        graph = Galaxy.Generator.generate(ruleset, SEED)
        Log.Info("Chronicle: galaxy %s (%s) of %d systems generated in %.2f s real", graph.ruleset, graph.shape,
            #graph.systems, graph.stats.totalS)
    end
    -- Exported galaxies keep a frame of their own every few years; the time is the history's either
    -- way (the snapshots are only a few array copies). The annals and legends are timed apart, below.
    local export = EXPORT and count == EXPORT_SIZE
    local model, frames = History.runOnGalaxy(graph, SEED, YEARS, { systems = count, annals = false, legends = false,
        record = export and EXPORT_EVERY or nil, snapshot = export and function(m) return self:snapshot(m) end or nil,
        model = { profile = true, settleDifficulty = DIFFICULTY } })
    local seconds = clock:getElapsed()
    local alive, owned = model:territory()
    local stations, people, ships, ownedSystems = 0, 0, 0, 0
    for _, s in ipairs(model.systems) do
        stations, people = stations + s.stations, people + s.pop
        if s.owner then ownedSystems = ownedSystems + 1 end
    end
    for _, f in ipairs(alive) do ships = ships + f.fleet end
    -- Events by kind, and the checks a history must pass: every reference valid, causes earlier
    -- than what they cause, every war ended or still on, no deeds of a gone faction after its end.
    local byKind, problems = {}, {}
    local function problem(text, ...) problems[#problems + 1] = string.format(text, ...) end
    local ended, open = {}, {}
    for _, e in ipairs(model.events) do
        byKind[e.kind] = (byKind[e.kind] or 0) + 1
        for _, id in ipairs(e.actors) do
            if not model.factions[id] then problem("event %d names faction %s", e.id, tostring(id)) end
            if ended[id] and e.kind ~= model.Kind.WarEnded then problem("event %d (%s) after faction %d ended", e.id, e.kind, id) end
        end
        if e.place and not model.systems[e.place] then problem("event %d names system %s", e.id, tostring(e.place)) end
        for _, figureId in ipairs(e.figures or {}) do
            local f = model.figures[figureId]
            if not f then problem("event %d names figure %s", e.id, tostring(figureId))
            elseif f.born > e.year or (f.died and e.year > f.died) then
                problem("event %d (%s, year %d) has %s %s, %d-%s", e.id, e.kind, e.year, f.given, f.family, f.born, tostring(f.died))
            end
        end
        if e.cause and not (model.events[e.cause] and model.events[e.cause].year <= e.year and e.cause < e.id) then
            problem("event %d has cause %s", e.id, tostring(e.cause))
        end
        if e.kind == model.Kind.Extinction or e.kind == model.Kind.Collapse then ended[e.actors[1]] = true end
        if e.kind == model.Kind.WarDeclared then open[e.id] = true end
        if (e.kind == model.Kind.Treaty or e.kind == model.Kind.WarEnded) and e.cause then open[e.cause] = nil end
    end
    local stillOn = 0
    for _ in pairs(open) do stillOn = stillOn + 1 end
    -- The systems' holdings: of living factions, one each, at most `maxHolders`, the owner among them.
    local shared, contested, holders = 0, 0, 0
    for _, s in ipairs(model.systems) do
        local seen = {}
        if #s.holdings > model.maxHolders then problem("system %d has %d holdings", s.id, #s.holdings) end
        for _, h in ipairs(s.holdings) do
            if seen[h.faction] then problem("system %d holds faction %d twice", s.id, h.faction) end
            seen[h.faction] = true
            if not (model.factions[h.faction] and model.factions[h.faction].alive) then
                problem("system %d holds dead faction %d", s.id, h.faction)
            end
            if h.stations < 0 or h.fleet < 0 or h.pop < 0 then problem("system %d has a negative holding", s.id) end
        end
        local own = s.owner and model:holding(s, s.owner)
        if s.owner and not (own and own.stations > 0) then problem("system %d's owner %d holds no stations", s.id, s.owner) end
        if s.capital and not s.owner then problem("system %d is a capital of no one", s.id) end
        local withStations = 0
        for _, h in ipairs(s.holdings) do if h.stations > 0 then withStations = withStations + 1 end end
        if withStations > 1 then shared = shared + 1 end
        if s.contested then contested = contested + 1 end
        holders = holders + #s.holdings
    end
    local kinds = {}
    for kind, n in pairs(byKind) do kinds[#kinds + 1] = kind .. " " .. n end
    table.sort(kinds)
    Log.Info("Chronicle: %d systems, %d years: %.2f s real", count, YEARS, seconds)
    local timings = {}
    for _, process in ipairs(model.processes) do
        timings[#timings + 1] = string.format("%s %.2f", process.name, model.timings[process.name] or 0)
    end
    Log.Info("Chronicle:   CPU seconds by process: %s", table.concat(timings, ", "))
    Log.Info("Chronicle:   %d factions alive of %d founded, %d systems owned, %.0f stations, %.0f M people, %.0f ships",
        #alive, model.nextFactionId - 1, ownedSystems, stations, people, ships)
    Log.Info("Chronicle:   %d events: %s; %d wars still on", #model.events, table.concat(kinds, ", "), stillOn)
    Log.Info("Chronicle:   holdings: %d systems shared by several factions' stations, %d contested, %.2f factions a settled system",
        shared, contested, holders / math.max(1, ownedSystems))
    Log.Info("Chronicle:   civilized: %d of %d systems (%.0f%%) at settling difficulty %.2f", ownedSystems, #model.systems,
        100 * ownedSystems / math.max(1, #model.systems), model.settleDifficulty)
    -- Remnants: by kind, how much, and valid references.
    local remnants, amounts = {}, {}
    for _, r in ipairs(model.remnants) do
        remnants[r.kind], amounts[r.kind] = (remnants[r.kind] or 0) + 1, (amounts[r.kind] or 0) + r.amount
        if not model.systems[r.system] then problem("remnant %d names system %s", r.id, tostring(r.system)) end
        if not model.factions[r.faction] then problem("remnant %d names faction %s", r.id, tostring(r.faction)) end
        if r.cause and not model.events[r.cause] then problem("remnant %d has cause %s", r.id, tostring(r.cause)) end
    end
    local remnantList = {}
    for _, kind in ipairs({ "ruins", "wreckage", "battlefield", "haven" }) do
        remnantList[#remnantList + 1] = string.format("%s %d (%.0f)", kind, remnants[kind] or 0, amounts[kind] or 0)
    end
    Log.Info("Chronicle:   remnants (count, stations or ships): %s", table.concat(remnantList, ", "))
    -- Cradles: every faction has one, and the traits it took from it.
    local traits = {}
    for _, f in ipairs(model.factions) do
        if not f.cradle then problem("faction %d has no cradle", f.id) end
        for _, t in ipairs(f.origin or {}) do traits[t] = (traits[t] or 0) + 1 end
    end
    local traitList = {}
    for _, t in ipairs({ "hardy", "garden", "martial", "insular", "prospector" }) do
        traitList[#traitList + 1] = string.format("%s %d", t, traits[t] or 0)
    end
    Log.Info("Chronicle:   origins: %s", table.concat(traitList, ", "))
    -- Allegiance: a liege is a faction founded before its sub-faction, never itself, never at war with a
    -- sub-faction still sworn to it, and a fallen liege has no sub-factions; how many hold one.
    local sworn, charters, loyalSum = 0, 0, 0
    for _, f in ipairs(model.factions) do
        if f.liege then
            local liege = model.factions[f.liege]
            if not liege then problem("faction %d's liege %s is no faction", f.id, tostring(f.liege))
            elseif liege.id == f.id then problem("faction %d is its own liege", f.id)
            elseif f.alive and not liege.alive then problem("faction %d is sworn to fallen faction %d", f.id, liege.id)
            elseif model:atWar(f.id, liege.id) then problem("faction %d is at war with its liege %d", f.id, liege.id)
            end
            if not (f.loyalty and f.loyalty >= 0 and f.loyalty <= 1) then problem("faction %d has loyalty %s", f.id,
                tostring(f.loyalty)) end
            -- No ring of lieges.
            local seen, g = {}, f
            while g and g.liege and not seen[g.id] do seen[g.id], g = true, model.factions[g.liege] end
            if g and g.liege and seen[g.id] then problem("faction %d's lieges run in a ring", f.id) end
            if f.alive then sworn, loyalSum = sworn + 1, loyalSum + (f.loyalty or 0) end
        end
    end
    local outcomes = {}
    for _, e in ipairs(model.events) do
        if e.kind == model.Kind.Charter then charters = charters + 1 end
        if e.kind == model.Kind.Schism then
            local outcome = e.outcome or "secession"
            outcomes[outcome] = (outcomes[outcome] or 0) + 1
        elseif e.kind == model.Kind.Allegiance or (e.kind == model.Kind.Dominance and e.outcome == "rise") then
            outcomes[e.outcome] = (outcomes[e.outcome] or 0) + 1
        end
    end
    local largest, largestRealm = nil, 0
    for _, f in ipairs(alive) do
        local n = #model:realm(f)
        if n > largestRealm then largest, largestRealm = f, n end
    end
    Log.Info("Chronicle:   allegiance: %d of %d living factions sworn to a liege (%.0f%%, mean loyalty %.2f); "
        .. "%d charters; schisms: %d secessions, %d branches alone, %d loyal, %d sworn to a governor; "
        .. "largest realm %s, %d systems",
        sworn, #alive, 100 * sworn / math.max(1, #alive), loyalSum / math.max(1, sworn), charters,
        outcomes.secession or 0, outcomes.branch or 0, outcomes.loyal or 0, outcomes.sworn or 0,
        largest and largest.name or "-", largestRealm)
    Log.Info("Chronicle:   allegiance changes: %d broke free, %d switched liege, %d absorbed, %d rose over their liege",
        outcomes.independent or 0, outcomes.switched or 0, outcomes.absorbed or 0, outcomes.rise or 0)
    -- Wars: how many sub-factions joined their liege's, went over to the enemy, and the levies of late.
    local levyIn, levied, wars = 0, 0, 0
    for _, f in ipairs(alive) do
        levyIn = levyIn + (f.levyIn or 0)
        if (f.levyShare or 0) > 0.001 then levied = levied + 1 end
    end
    for _, e in ipairs(model.events) do
        if e.kind == model.Kind.WarDeclared then wars = wars + 1 end
    end
    Log.Info("Chronicle:   in wars: %d declared, %d joined by a sub-faction, %d sub-factions went over to the enemy;"
        .. " levies %.0f a year to governors, paid by %d of %d living factions", wars, outcomes.joined or 0,
        outcomes.defected or 0, levyIn, levied, #alive)
    -- The people: how many, and the longest dynasty (a ruler's heirs of the same family in a row).
    local longest, longestName = 0, ""
    for _, f in ipairs(model.figures) do
        if f.role == "ruler" or f.role == "founder" or f.role == "rebel" then
            local length, g = 1, f
            while g.parent and model.figures[g.parent] and model.figures[g.parent].family == f.family do
                length, g = length + 1, model.figures[g.parent]
            end
            if length > longest then longest, longestName = length, f.family end
        end
    end
    Log.Info("Chronicle:   %d figures; the longest dynasty: %d rulers of the %s family", #model.figures, longest, longestName)
    Log.Info("Chronicle:   checks: %d problems%s", #problems, #problems > 0 and (" (first: " .. problems[1] .. ")") or "")
    -- The annals: importance and eras, timed apart from the history.
    local annalsClock = TimeStamp.Now()
    local annals = History.Annals(model):compile()
    local annalsSeconds = annalsClock:getElapsed()
    local problemsBefore = #problems
    local notable, eraCount, eraKinds = 0, 0, {}
    for _ in pairs(annals.notable) do notable = notable + 1 end
    for _, eras in pairs(annals.eras) do
        for _, era in ipairs(eras) do
            eraCount = eraCount + 1
            eraKinds[era.kind] = (eraKinds[era.kind] or 0) + 1
            if era.from > era.to then problem("an era of %s runs backwards", era.name) end
        end
    end
    for _, e in ipairs(model.events) do
        for _, factionId in ipairs(e.actors) do
            local filed = false
            local eras = annals.eras[factionId] or {}
            for _, era in ipairs(eras) do
                if e.year >= era.from and e.year <= era.to then filed = true break end
            end
            if not filed and #eras > 0 and e.year > eras[#eras].to then
                filed = true
                if e.kind ~= model.Kind.WarEnded then problem("event %d (%s) after faction %d's last era", e.id, e.kind, factionId) end
            end
            if not filed then problem("event %d (%s, year %d) is under no era of faction %d", e.id, e.kind, e.year, factionId) end
        end
    end
    local eraList = {}
    for kind, n in pairs(eraKinds) do eraList[#eraList + 1] = kind .. " " .. n end
    table.sort(eraList)
    Log.Info("Chronicle:   annals in %.2f s: %d notable events of %d, %d eras (%s)", annalsSeconds, notable,
        #model.events, eraCount, table.concat(eraList, ", "))
    Log.Info("Chronicle:   checks with the annals: %d problems%s", #problems,
        #problems > problemsBefore and (" (first: " .. problems[problemsBefore + 1] .. ")") or "")
    alive = { table.unpack(alive) }
    table.sort(alive, function(a, b)
        local na, nb = #(owned[a.id] or {}), #(owned[b.id] or {})
        if na ~= nb then return na > nb end
        return a.id < b.id
    end)
    -- The legends, timed apart too.
    local legendsClock = TimeStamp.Now()
    local legends = History.Legends.compile(model, annals)
    local legendsSeconds, named = legendsClock:getElapsed(), 0
    for _, l in ipairs(legends) do if l.notable then named = named + 1 end end
    Log.Info("Chronicle:   legends in %.3f s: %d, %d of them named", legendsSeconds, #legends, named)
    self.lastAnnals, self.lastTop = annals, alive[1]
    if frames then self:export(model, annals, frames, seconds) end
    for i = 1, math.min(3, #alive) do
        local f = alive[i]
        local cradle = f.cradle and model.systems[f.cradle]
        Log.Info("Chronicle:   %s: %d systems, era %d, treasury %.0f M, %.0f ships, founded in year %d at %s (%s)",
            f.name, #(owned[f.id] or {}), f.era, f.treasury / 1e6, f.fleet, f.founded,
            cradle and (cradle.name or ("system " .. cradle.id)) or "?", table.concat(f.origin or {}, ", "))
    end
    return model
end

---Who owns each system, its rival (0 for none) and whether it is contested, its capital flag, people
---and stations, now.
---@param model CivModel
function ChronicleTest:snapshot(model)
    local owners, capitals, pop, stations, rivals, contested = {}, {}, {}, {}, {}, {}
    for i, s in ipairs(model.systems) do
        owners[i], capitals[i] = s.owner or 0, s.capital and 1 or 0
        rivals[i], contested[i] = s.rival or 0, s.contested and 1 or 0
        pop[i], stations[i] = math.floor(s.pop * 100 + 0.5) / 100, math.floor(s.stations * 10 + 0.5) / 10
    end
    local treasuries, fleets = {}, {}
    for _, f in ipairs(model.factions) do
        if f.alive then treasuries[tostring(f.id)], fleets[tostring(f.id)] = math.floor(f.treasury / 1e6), math.floor(f.fleet) end
    end
    return { year = model.year, owners = owners, capitals = capitals, pop = pop, stations = stations,
        rivals = rivals, contested = contested, treasury = treasuries, fleet = fleets }
end

-- A small JSON writer: tables with only integer keys 1..n are arrays, others objects.
local function json(value, out)
    local t = type(value)
    if t == "table" then
        if #value > 0 or next(value) == nil then
            out[#out + 1] = "["
            for i, v in ipairs(value) do
                if i > 1 then out[#out + 1] = "," end
                json(v, out)
            end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(value) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            out[#out + 1] = "{"
            for i, k in ipairs(keys) do
                if i > 1 then out[#out + 1] = "," end
                out[#out + 1] = string.format("%q:", k)
                json(value[k] ~= nil and value[k] or value[tonumber(k)], out)
            end
            out[#out + 1] = "}"
        end
    elseif t == "string" then
        out[#out + 1] = '"' .. value:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub("\n", "\\n") .. '"'
    elseif t == "number" then
        out[#out + 1] = (value ~= value or value == math.huge or value == -math.huge) and "0" or string.format("%.6g", value)
    elseif t == "boolean" then
        out[#out + 1] = value and "true" or "false"
    else
        out[#out + 1] = "null"
    end
end

---Writes the galaxy's history as JSON to `LTHEORY_CHRONICLE_EXPORT`: the systems and links, the factions,
---the frames, every event (told plainly and by its first actor), the eras and the figures.
function ChronicleTest:export(model, annals, frames, seconds)
    local systems = {}
    for i, s in ipairs(model.systems) do
        systems[i] = { id = s.id, x = s.x, y = s.y, name = s.name or ("System " .. s.id), links = s.links,
            habitability = s.habitability }
    end
    local factions = {}
    for i, f in ipairs(model.factions) do
        factions[i] = { id = f.id, name = f.name, voice = f.culture.voice, founded = f.founded, alive = f.alive,
            era = f.era, census = f.census or {} }
    end
    local events = {}
    for i, e in ipairs(model.events) do
        events[i] = { id = e.id, year = e.year, kind = e.kind, actors = e.actors, figures = e.figures,
            place = e.place or 0, outcome = e.outcome or "", magnitude = e.magnitude, cause = e.cause or 0,
            notable = annals.notable[e.id] and true or false, score = annals.scores[e.id] or 0,
            line = History.Narrator.line(model, e), told = History.Narrator.line(model, e, e.actors[1]) }
    end
    local eras = {}
    for id, list in pairs(annals.eras) do
        local out = {}
        for i, era in ipairs(list) do
            out[i] = { name = era.name, kind = era.kind, from = era.from, to = era.to, notable = era.notable, minor = era.minor }
        end
        eras[tostring(id)] = out
    end
    local figures = {}
    for i, f in ipairs(model.figures) do
        figures[i] = { id = f.id, name = f.given .. " " .. f.family, role = f.role, faction = f.faction, born = f.born,
            died = f.died or -1, traits = f.traits, fate = f.fate or "", fame = f.fame, parent = f.parent or 0,
            deeds = f.deeds }
    end
    local out = {}
    json({ seed = SEED, years = YEARS, seconds = seconds, systems = systems, factions = factions, frames = frames,
        events = events, eras = eras, figures = figures }, out)
    local file = io.open(EXPORT, "w")
    if file then
        file:write(table.concat(out))
        file:close()
        Log.Info("Chronicle: exported %d systems, %d frames, %d events to %s", #systems, #frames, #events, EXPORT)
    end
end

-- What a start offers is told for the best so many.
local OFFERS = 15

---The war fleets a system is seeded with, by the two sides of its largest war: ships and their worth.
---@param model CivModel
---@param taken HistorySeeded
---@return { one: string, other: string, ships: integer[], worth: number[] }|nil
local function battleIn(model, taken)
    local WarFleetDefs = require('Shared.Definitions.WarFleetDefs')
    local best
    for _, a in ipairs(taken.factions) do
        for _, b in ipairs(taken.factions) do
            if a.warships and b.warships and a.faction.id < b.faction.id
                and model:atWar(a.faction.id, b.faction.id) then
                local worth = { WarFleetDefs.worthOf(a.warships), WarFleetDefs.worthOf(b.warships) }
                if not best or math.min(worth[1], worth[2]) > math.min(best.worth[1], best.worth[2]) then
                    local ships = { 0, 0 }
                    for _, w in ipairs(a.warships) do ships[1] = ships[1] + w.count end
                    for _, w in ipairs(b.warships) do ships[2] = ships[2] + w.count end
                    best = { one = a.faction.name, other = b.faction.name, ships = ships, worth = worth }
                end
            end
        end
    end
    return best
end

---What a new game's start offers of itself: stations to trade between at home, some piracy on its lanes, and
---two war fleets meeting in a system next door. Each is up to 1, the battle up to 2.
---@param seed integer
---@param model CivModel
---@param layout EconomyLayout
---@param start integer
---@param taken HistorySeeded The start system's
---@return table
local function offerOf(seed, model, layout, start, taken)
    local system = model.systems[start]
    local offer = { seed = seed, name = taken.system.name or "?", stations = 0,
        piracy = system.piracy or 0, order = system.order or 0 }
    for _, f in ipairs(taken.factions) do offer.stations = offer.stations + f.stations end
    for _, id in ipairs(system.links) do
        local _, there = History.Seeder.seed(model, layout, id)
        local battle = there and there.system.id == id and battleIn(model, there)
        if battle and (not offer.battle or math.min(battle.worth[1], battle.worth[2])
            > math.min(offer.battle.worth[1], offer.battle.worth[2])) then
            offer.battle = battle
            battle.name = there.system.name or "?"
        end
    end
    -- Pirates enough to meet, not so many that nobody trades: about a third.
    local raids = math.max(0, 1 - math.abs(offer.piracy - 0.35) / 0.35)
    -- A battle of 40 solo hulls a side is as good as any larger one, and better the more even it is.
    local fight = offer.battle and offer.battle.worth
    local size = fight and math.min(1, math.min(fight[1], fight[2]) / 40) or 0
    local even = fight and math.min(fight[1], fight[2]) / math.max(fight[1], fight[2]) or 0
    offer.score = math.min(1, offer.stations / 10) + raids + size + size * even
    return offer
end

---@param o table What a start offers
---@return string
local function tell(o)
    return string.format("seed %d (%.2f): %s with %d stations, piracy %.2f, order %.2f; next door %s",
        o.seed, o.score, o.name, o.stations, o.piracy, o.order, o.battle and string.format(
            "%s, where %s (%d ships) meet %s (%d)", o.battle.name, o.battle.one, o.battle.ships[1], o.battle.other,
            o.battle.ships[2]) or "no battle")
end

---For each game seed, the galaxy New Game makes (its galaxy settings) and the history Genesis runs on it,
---and what the start system is seeded with (`Shared.History.Seeder`, on the default economy's plan).
---@param seeds integer[]
function ChronicleTest:surveyStarts(seeds)
    local offers = {}
    local Rulesets = require('Config.Gen.Rulesets')
    local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
    local EconomyPlanner = require('Modules.Spawning.Managers.EconomyPlanner')
    local shared, wars = 0, 0
    local settings = GalaxySettings.fromText(os.getenv('LTHEORY_GALAXY'))
    for _, seed in ipairs(seeds) do
        local ruleset = GalaxySettings.apply(Rulesets.Galaxies.StandardGalaxy, settings)
        local graph = Galaxy.Generator.generate(ruleset, GalaxySettings.galaxySeed(seed))
        local clock = TimeStamp.Now()
        local model = History.runOnGalaxy(graph, seed, YEARS, { model = { settleDifficulty = DIFFICULTY } })
        local seconds = clock:getElapsed()
        local layout = EconomyPlanner.plan(nil, seed, 3)
        local _, taken = History.Seeder.seed(model, layout, graph.start)
        if taken then
            local names = {}
            for _, entry in ipairs(taken.factions) do
                names[#names + 1] = string.format("%s %d st %d+%d+%d ships", entry.faction.name, entry.stations,
                    entry.haulers, entry.miners, entry.fighters)
            end
            local relations = {}
            for _, r in ipairs(taken.relations) do
                relations[#relations + 1] = string.format("%d-%d %s %.2f", r.a, r.b, r.war and "war" or "peace", r.disposition)
                if r.war then wars = wars + 1 end
            end
            if #taken.factions > 1 then shared = shared + 1 end
            Log.Info("Chronicle: seed %d: %s (%d of %d systems, history %.2f s)%s: %s%s", seed, taken.system.name or "?",
                taken.system.id, #graph.systems, seconds, taken.settled and ", settled by neighbours" or "",
                table.concat(names, "; "), #relations > 0 and (" | " .. table.concat(relations, ", ")) or "")
        else
            Log.Info("Chronicle: seed %d: nothing to seed", seed)
        end
        if taken then
            local offer = offerOf(seed, model, layout, graph.start, taken)
            offers[#offers + 1] = offer
            if offer.battle then Log.Info("Chronicle: battle next door: %s", tell(offer)) end
        end
    end
    table.sort(offers, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.seed < b.seed
    end)
    for i = 1, math.min(OFFERS, #offers) do
        Log.Info("Chronicle: offer %d: %s", i, tell(offers[i]))
    end
    Log.Info("Chronicle: %d of %d start systems hold several factions; %d pairs at war", shared, #seeds, wars)
end

function ChronicleTest:onInit()
    local starts = os.getenv('LTHEORY_CHRONICLE_STARTS')
    if starts then
        local seeds = {}
        local from, to = starts:match("^(%d+)%-(%d+)$")
        if from then
            for seed = tonumber(from), tonumber(to) do seeds[#seeds + 1] = seed end
        else
            for seed in starts:gmatch("%d+") do seeds[#seeds + 1] = tonumber(seed) end
        end
        self:surveyStarts(seeds)
        self.done = true
        return
    end
    local sizes = {}
    for size in (os.getenv('LTHEORY_CHRONICLE_SIZES') or "3,100,1000"):gmatch("%d+") do sizes[#sizes + 1] = tonumber(size) end
    local total = TimeStamp.Now()
    local model
    for _, count in ipairs(sizes) do model = self:runGalaxy(count) end
    self.model = model
    Log.Info("Chronicle: all galaxies in %.2f s real", total:getElapsed())
    -- The largest faction's timeline, in its own voice, and a conquest told from both sides.
    local annals, top = self.lastAnnals, self.lastTop
    if annals and top then
        Log.Info("Chronicle: the timeline of %s (it tells in the %s voice):", top.name, top.culture.voice)
        for _, era in ipairs(annals.eras[top.id] or {}) do
            Log.Info("Chronicle:   %d-%d %s", era.from, era.to, era.name)
            for i = 1, math.min(2, #era.notable) do
                Log.Info("Chronicle:       %s", History.Narrator.line(model, model.events[era.notable[i]], top.id))
            end
        end
        for _, e in ipairs(model.events) do
            if e.kind == "conquest" and annals.notable[e.id] then
                Log.Info("Chronicle: one conquest, as each side tells it:")
                Log.Info("Chronicle:   %s", History.Narrator.line(model, e, e.actors[1]))
                Log.Info("Chronicle:   %s", History.Narrator.line(model, e, e.actors[2]))
                break
            end
        end
    end
    local path = os.getenv('LTHEORY_CHRONICLE_LOG')
    local file = path and model and io.open(path, "w")
    if file then
        for _, event in ipairs(model.events) do file:write(History.Narrator.line(model, event), "\n") end
        file:close()
    end
    self.done = true
end

function ChronicleTest:onPreRender()
    if self.done then self:quit() end
end

return ChronicleTest

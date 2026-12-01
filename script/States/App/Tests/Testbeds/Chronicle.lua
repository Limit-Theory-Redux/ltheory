-- Chronicle testbed: runs the coarse history model (`Shared/History`) for each galaxy size given, for
-- the years given, in the game's own Lua (as generation would), logs the real time each takes and a
-- summary (factions, events by kind, the largest factions) and the checks every history must pass
-- (valid references, causes before what they cause, nothing after a faction's end), and quits.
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
-- Design: doc/script/history.md

local Application = require('States.Application')
local History     = require('Shared.History')
local Galaxy      = require('Shared.Galaxy')

---@class ChronicleTestbed: Application
local ChronicleTest = Subclass("ChronicleTestbed", Application)

local YEARS = tonumber(os.getenv('LTHEORY_CHRONICLE_YEARS')) or 2000
local SEED = tonumber(os.getenv('LTHEORY_CHRONICLE_SEED')) or 1

---Founders for a galaxy of `count` systems: one in the smallest, then one for every dozen or so.
---@param count integer
---@return integer
local function foundersFor(count)
    return math.max(1, math.floor(count / 12))
end

---Runs one galaxy's history and logs it.
---@param count integer
---@return CivModel model
function ChronicleTest:runGalaxy(count)
    local clock = TimeStamp.Now()
    local model = History.standard({ seed = SEED })
    local galaxyRuleset = os.getenv('LTHEORY_CHRONICLE_GALAXY')
    if galaxyRuleset then
        local Rulesets = require('Config.Gen.Rulesets')
        local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
        local ruleset = GalaxySettings.apply(Rulesets.Galaxies[galaxyRuleset] or Rulesets.Galaxies.StandardGalaxy,
            { count = count })
        local graph = Galaxy.Generator.generate(ruleset, SEED)
        Log.Info("Chronicle: galaxy %s (%s) of %d systems generated in %.2f s real", graph.ruleset, graph.shape,
            #graph.systems, graph.stats.totalS)
        model:fromGalaxy(graph, foundersFor(count))
    else
        model:generate(count, foundersFor(count))
    end
    model:run(YEARS, 1)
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
    local kinds = {}
    for kind, n in pairs(byKind) do kinds[#kinds + 1] = kind .. " " .. n end
    table.sort(kinds)
    Log.Info("Chronicle: %d systems, %d years: %.2f s real", count, YEARS, seconds)
    Log.Info("Chronicle:   %d factions alive of %d founded, %d systems owned, %.0f stations, %.0f M people, %.0f ships",
        #alive, model.nextFactionId - 1, ownedSystems, stations, people, ships)
    Log.Info("Chronicle:   %d events: %s; %d wars still on", #model.events, table.concat(kinds, ", "), stillOn)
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
    local notable, eraCount, eraKinds = 0, 0, {}
    for _ in pairs(annals.notable) do notable = notable + 1 end
    for _, eras in pairs(annals.eras) do
        for _, era in ipairs(eras) do
            eraCount = eraCount + 1
            eraKinds[era.kind] = (eraKinds[era.kind] or 0) + 1
            if era.from > era.to then problem("an era of %s runs backwards", era.name) end
        end
    end
    local eraList = {}
    for kind, n in pairs(eraKinds) do eraList[#eraList + 1] = kind .. " " .. n end
    table.sort(eraList)
    Log.Info("Chronicle:   annals in %.2f s: %d notable events of %d, %d eras (%s)", annalsSeconds, notable,
        #model.events, eraCount, table.concat(eraList, ", "))
    Log.Info("Chronicle:   checks with the annals: %d problems", #problems)
    table.sort(alive, function(a, b) return #(owned[a.id] or {}) > #(owned[b.id] or {}) end)
    self.lastAnnals, self.lastTop = annals, alive[1]
    for i = 1, math.min(3, #alive) do
        local f = alive[i]
        Log.Info("Chronicle:   %s: %d systems, era %d, treasury %.0f M, %.0f ships, founded in year %d",
            f.name, #(owned[f.id] or {}), f.era, f.treasury / 1e6, f.fleet, f.founded)
    end
    return model
end

function ChronicleTest:onInit()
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

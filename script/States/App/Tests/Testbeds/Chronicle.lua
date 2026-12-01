-- Chronicle testbed: runs the coarse history model (`Shared/History`) for each galaxy size given, for
-- the years given, in the game's own Lua (as generation would), logs the real time each takes and a
-- summary (factions, wars, eras, the largest factions, the chronicle's last lines), and quits.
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
    local counts = { war = 0, peace = 0, secede = 0, collapse = 0, era = 0 }
    for _, entry in ipairs(model.chronicle) do
        if entry.text:find("go to war") then counts.war = counts.war + 1
        elseif entry.text:find("make peace") then counts.peace = counts.peace + 1
        elseif entry.text:find("secedes") then counts.secede = counts.secede + 1
        elseif entry.text:find("collapses") then counts.collapse = counts.collapse + 1
        elseif entry.text:find("enters era") then counts.era = counts.era + 1 end
    end
    Log.Info("Chronicle: %d systems, %d years: %.2f s real", count, YEARS, seconds)
    Log.Info("Chronicle:   %d factions alive of %d founded, %d systems owned, %.0f stations, %.0f M people, %.0f ships",
        #alive, model.nextFactionId - 1, ownedSystems, stations, people, ships)
    Log.Info("Chronicle:   %d wars, %d treaties, %d secessions, %d collapses, %d eras reached, %d chronicle lines",
        counts.war, counts.peace, counts.secede, counts.collapse, counts.era, #model.chronicle)
    table.sort(alive, function(a, b) return #(owned[a.id] or {}) > #(owned[b.id] or {}) end)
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
    Log.Info("Chronicle: all galaxies in %.2f s real", total:getElapsed())
    local path = os.getenv('LTHEORY_CHRONICLE_LOG')
    local file = path and model and io.open(path, "w")
    if file then
        for _, entry in ipairs(model.chronicle) do file:write(string.format("%5d  %s\n", entry.year, entry.text)) end
        file:close()
    end
    self.done = true
end

function ChronicleTest:onPreRender()
    if self.done then self:quit() end
end

return ChronicleTest

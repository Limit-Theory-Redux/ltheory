local Registry = require("Core.ECS.Registry")
local SpawningComponents = require("Modules.Spawning.Components")
local History = require("Shared.History")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/history.md

---A new universe's history, at generation: runs the coarse civilization model (`Shared/History`) for
---`years` over the game's galaxy (or a stand-in of `systems` systems) from the game's seed, and seeds
---the star system's planned economy (`EconomyLayoutComponent`) from its present
---(`Shared.History.Seeder`) before the spawner populates it: the galaxy's start system's factions, with
---their names and relations, become the system's.
---The chronicle and what the system took from the history are kept (`last`) for the game to show; with
---`record`, so are a frame every `record` years (`Shared.History.Recorder`) and the annals, for its
---timelapse.
---@class Genesis
local Genesis = Class("Genesis", function(self)
    ---@type { years: integer, seconds: number, events: CivEvent[], model: CivModel, taken: table|nil, frames: table[]|nil, annals: table|nil }|nil
    self.last = nil
end)

---@class GenesisOptions
---@field seed integer The game's seed
---@field years integer
---@field galaxy GalaxyGraph|nil The game's galaxy (`Shared/Galaxy`): the history runs on it
---@field systems integer|nil The stand-in galaxy's size, when there is no `galaxy` (200)
---@field record number|nil Years between the frames kept for a timelapse; nil keeps none
---@field settleDifficulty number|nil How hard new systems are to settle (`CivModel.settleDifficulty`, 1 by default)

---Runs the history and seeds the system's layout. False when the system has no planned economy.
---@param opts GenesisOptions
---@return boolean seeded
function Genesis:seed(opts)
    local seed, years, galaxy = opts.seed, opts.years, opts.galaxy
    self.last = nil
    local layoutCmp
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layoutCmp = cmp break end
    if not layoutCmp or years <= 0 then return false end
    local clock = TimeStamp.Now()
    -- In a task (New Game behind its loading screen), a year at a time between frames: a large
    -- galaxy's history takes seconds.
    local model, frames, annals = History.runOnGalaxy(galaxy, seed, years, { systems = opts.systems, record = opts.record,
        model = { settleDifficulty = opts.settleDifficulty }, onStep = function() FrameScheduler:checkpoint() end })
    local systems = #model.systems
    -- In a galaxy, the game's star system is the galaxy's start: the history's system of that id.
    local layout, taken = History.Seeder.seed(model, layoutCmp:getLayout(), galaxy and galaxy.start)
    layoutCmp:setLayout(layout)
    local seconds = clock:getElapsed()
    self.last = { years = years, seconds = seconds, events = model.events, model = model, taken = taken,
        frames = frames, annals = annals }
    if taken then
        Log.Info("Genesis: %d years of %d systems in %.2f s; the system is %s (history system %d)%s, %.1f times the planned stations; %d factions:",
            years, systems, seconds, taken.system.name or "unnamed", taken.system.id, taken.settled and ", settled by its neighbours" or "",
            taken.scale, #taken.factions)
        for _, entry in ipairs(taken.factions) do
            local f = entry.faction
            Log.Info("Genesis:   %s (era %d, %d wars): %d stations, %d haulers, %d miners, %d fighters",
                f.name, f.era, f.wars, entry.stations, entry.haulers, entry.miners, entry.fighters)
        end
        for _, r in ipairs(taken.relations) do
            Log.Info("Genesis:   %s and %s: %s (%.2f)", taken.factions[r.a].faction.name, taken.factions[r.b].faction.name,
                r.war and "at war" or "at peace", r.disposition)
        end
    end
    return true
end

---Seeds the planned economy of the star system just generated (`EconomyLayoutComponent`) from the
---history that already ran (`last`), for a system the game comes to after its start (a jump): the
---history's system of the galaxy id `systemId`. The chronicle stays the game's; what the system took
---from it replaces `last.taken`. False when there is no history or no planned economy.
---@param systemId integer The galaxy's (and the history's) system id
---@return boolean seeded
function Genesis:seedSystem(systemId)
    local last = self.last
    if not last or not last.model then return false end
    local layoutCmp
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layoutCmp = cmp break end
    if not layoutCmp then return false end
    local layout, taken = History.Seeder.seed(last.model, layoutCmp:getLayout(), systemId)
    layoutCmp:setLayout(layout)
    last.taken = taken
    if taken then
        Log.Info("Genesis: the system is %s (history system %d)%s, %.1f times the planned stations; %d factions",
            taken.system.name or "unnamed", taken.system.id, taken.settled and ", settled by its neighbours" or "",
            taken.scale, #taken.factions)
    end
    return true
end

return Genesis()

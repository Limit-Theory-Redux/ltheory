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
---@field frames table[]|nil The list the frames go into as they are taken (`record`)
---@field onModel fun(model: CivModel)|nil Called with the model once it is made, before it runs
---@field onDone fun(run: GenesisRun)|nil Called once the history has run, with its model, frames and annals
---@field spread string|nil How civilization spreads (`Config/Gen/Rulesets/History`); nil: by the open rule
---@field settleDifficulty number|nil How hard new systems are to settle (`CivModel.settleDifficulty`, 1 by default)

---@class GenesisRun
---@field done boolean
---@field model CivModel|nil
---@field frames table[]|nil
---@field annals table|nil
---@field years integer
---@field seconds number|nil
---@field error string|nil

---Starts the history: from inside a task (New Game behind its loading screen) as a task of its own, a
---year at a time between frames, so it runs beside the start's other work (the star system's bodies)
---and its frames can be played as they come (`frames`); outside one, at once. `seedFrom` then seeds the
---system from it.
---@param opts GenesisOptions
---@return GenesisRun run
function Genesis:begin(opts)
    self.last = nil
    local run = { done = false, frames = opts.frames, years = opts.years }
    local function history()
        local clock = TimeStamp.Now()
        local model, frames, annals = History.runOnGalaxy(opts.galaxy, opts.seed, opts.years, {
            systems = opts.systems, record = opts.record, frames = opts.frames, onModel = opts.onModel,
            model = { settleDifficulty = opts.settleDifficulty, spread = opts.spread },
            onStep = function() FrameScheduler:checkpoint() end })
        -- The history's present is the game's start: from here its realms keep their home fleets.
        model:process("homefleet"):begin(model)
        run.model, run.frames, run.annals, run.seconds = model, frames, annals, clock:getElapsed()
        if opts.onDone then opts.onDone(run) end
    end
    if FrameScheduler:inTask() then
        FrameScheduler:spawn("history", function()
            local ok, err = xpcall(history, debug.traceback)
            if not ok then run.error = tostring(err) end
            run.done = true
        end)
    else
        history()
        run.done = true
    end
    return run
end

---Waits (from a task, over frames) for a run `begin` started to end, and returns it. Raises its error.
---@param run GenesisRun
---@return GenesisRun
function Genesis:finish(run)
    while not run.done do FrameScheduler:nextFrame() end
    if run.error then error(run.error, 0) end
    return run
end

---Seeds the star system's planned economy (`EconomyLayoutComponent`) from a finished run and keeps it
---(`last`). False when the system has no planned economy.
---@param run GenesisRun
---@param galaxy GalaxyGraph|nil
---@return boolean seeded
function Genesis:seedFrom(run, galaxy)
    local layoutCmp
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layoutCmp = cmp break end
    if not layoutCmp then return false end
    local model, years = run.model, run.years
    local systems = #model.systems
    -- In a galaxy, the game's star system is the galaxy's start: the history's system of that id.
    local layout, taken = History.Seeder.seed(model, layoutCmp:getLayout(), galaxy and galaxy.start)
    layoutCmp:setLayout(layout)
    local seconds = run.seconds
    self.last = { years = years, seconds = seconds, events = model.events, model = model, taken = taken,
        frames = run.frames, annals = run.annals }
    if taken then
        Log.Info("Genesis: %d years of %d systems in %.2f s; the system is %s (history system %d)%s, %.1f times the planned stations; %d factions:",
            years, systems, seconds, taken.system.name or "unnamed", taken.system.id, taken.settled and ", settled by its neighbours" or "",
            taken.scale, #taken.factions)
        for _, entry in ipairs(taken.factions) do
            local f = entry.faction
            local big = 0
            for _, count in pairs(entry.bigShips or {}) do big = big + count end
            Log.Info("Genesis:   %s (era %d, %d wars): %d stations, %d haulers, %d miners, %d fighters, %d big",
                f.name, f.era, f.wars, entry.stations, entry.haulers, entry.miners, entry.fighters, big)
        end
        for _, r in ipairs(taken.relations) do
            Log.Info("Genesis:   %s and %s: %s (%.2f)", taken.factions[r.a].faction.name, taken.factions[r.b].faction.name,
                r.war and "at war" or "at peace", r.disposition)
        end
    end
    return true
end

---Runs the history and seeds the system's layout (`begin`, `finish`, `seedFrom`), from a task over
---frames. False when the system has no planned economy.
---@param opts GenesisOptions
---@return boolean seeded
function Genesis:seed(opts)
    self.last = nil
    local layoutCmp
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layoutCmp = cmp break end
    if not layoutCmp or opts.years <= 0 then return false end
    return self:seedFrom(self:finish(self:begin(opts)), opts.galaxy)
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
    -- Its ships away with a convoy from here come back with it: the history still counts them here.
    local away = require("Modules.Convoys.Systems.ConvoySystem"):shipsAway(systemId)
    local layout, taken = History.Seeder.seed(last.model, layoutCmp:getLayout(), systemId, away)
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

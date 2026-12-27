-- The coarse history of a galaxy's civilizations (doc/script/history.md): the model, its rates and
-- its processes, plain data that runs anywhere a Lua state does.
local CivModel = require("Shared.History.CivModel")

local History = {
    CivModel = CivModel,
    CivRates = require("Shared.History.CivRates"),
    NameCulture = require("Shared.History.NameCulture"),
    Seeder = require("Shared.History.Seeder"),
    Narrator = require("Shared.History.Narrator"),
    Annals = require("Shared.History.Annals"),
    Legends = require("Shared.History.Legends"),
    ShipLegends = require("Shared.History.ShipLegends"),
    LiveLegends = require("Shared.History.LiveLegends"),
    PlayerFights = require("Shared.History.PlayerFights"),
    LiveDeeds = require("Shared.History.LiveDeeds"),
    LegendTeller = require("Shared.History.LegendTeller"),
    Recorder = require("Shared.History.Recorder"),
    Chronicle = require("Shared.History.Chronicle"),
    LocalHistory = require("Shared.History.LocalHistory"),
    Ways = require("Shared.History.Ways"),
    Reasons = require("Shared.History.Reasons"),
    Processes = {
        Market = require("Shared.History.Civ.MarketProcess"),
        Economy = require("Shared.History.Civ.EconomyProcess"),
        Investment = require("Shared.History.Civ.InvestmentProcess"),
        Spread = require("Shared.History.Civ.SpreadProcess"),
        Diplomacy = require("Shared.History.Civ.DiplomacyProcess"),
        Accord = require("Shared.History.Civ.AccordProcess"),
        HomeFleet = require("Shared.History.Civ.HomeFleetProcess"),
        Deployment = require("Shared.History.Civ.DeploymentProcess"),
        Conflict = require("Shared.History.Civ.ConflictProcess"),
        Control = require("Shared.History.Civ.ControlProcess"),
        Events = require("Shared.History.Civ.EventsProcess"),
        Allegiance = require("Shared.History.Civ.AllegianceProcess"),
        People = require("Shared.History.Civ.PeopleProcess"),
        Stats = require("Shared.History.Civ.StatsProcess"),
        Order = require("Shared.History.Civ.OrderProcess"),
        Strategy = require("Shared.History.Civ.StrategyProcess"),
    },
}

---A model with the standard processes, in order: the market (goods made, used and traded), the
---economy, spending, spreading, order and piracy, diplomacy, agreements, what the leaders decide, then the systems'
---part of it (the home fleets, the rest of the fleets to garrisons and fronts, battles, who controls each system),
---then events, allegiance, rulers and the census.
---@param options table|nil As `CivModel`'s
---@return CivModel
function History.standard(options)
    local model = CivModel(options)
    model:register(History.Processes.Market())
    model:register(History.Processes.Economy())
    model:register(History.Processes.Investment())
    model:register(History.Processes.Spread())
    model:register(History.Processes.Order())
    model:register(History.Processes.Diplomacy())
    model:register(History.Processes.Accord())
    model:register(History.Processes.Strategy())
    model:register(History.Processes.HomeFleet())
    model:register(History.Processes.Deployment())
    model:register(History.Processes.Conflict())
    model:register(History.Processes.Control())
    model:register(History.Processes.Events())
    model:register(History.Processes.Allegiance())
    model:register(History.Processes.People())
    model:register(History.Processes.Stats())
    return model
end

---The factions a galaxy of `count` systems starts with, at least one: one for every dozen systems, or as many as the
---rule of `spread` says (`CivModel.spread`).
---@param count integer
---@param spread string|nil
---@return integer
function History.foundersFor(count, spread)
    local rules = History.Ways.rules({ spread = spread })
    return math.max(1, math.floor(count / rules.systemsPerFounder))
end

---A history of `years` on a galaxy (`Shared/Galaxy`), or without one on a stand-in disc of
---`opts.systems` systems (200), with the standard processes and `foundersFor` founders, from `seed`.
--- - `record`: keep a frame every so many years (`Recorder.run`, with `snapshot` instead of its own),
---   and compile the annals (unless `annals` is false);
--- - `annals`: compile the annals even without frames;
--- - `legends`: false leaves the model without its legends (`Legends.compile`);
--- - `model`: more of `CivModel`'s options;
--- - `onStep`: called with the model after each step (to spread the history over frames);
--- - `onModel`: called with the model once it is made, before it runs;
--- - `frames`: the list the frames go into as they are taken (to play them while the history runs).
---@param graph GalaxyGraph|nil
---@param seed integer
---@param years number
---@param opts { systems: integer|nil, record: number|nil, snapshot: (fun(model: CivModel): table)|nil, annals: boolean|nil, legends: boolean|nil, model: table|nil, onStep: (fun(model: CivModel))|nil, onModel: (fun(model: CivModel))|nil, frames: table[]|nil }|nil
---@return CivModel model, table[]|nil frames, Annals|nil annals
function History.runOnGalaxy(graph, seed, years, opts)
    opts = opts or {}
    local options = { seed = seed }
    for k, v in pairs(opts.model or {}) do options[k] = v end
    local model = History.standard(options)
    model.onStep = opts.onStep
    if graph then
        model:fromGalaxy(graph, History.foundersFor(#graph.systems, model.spread))
    else
        local count = opts.systems or 200
        model:generate(count, History.foundersFor(count))
    end
    if opts.onModel then opts.onModel(model) end
    local frames, annals
    if opts.record then
        frames = History.Recorder.run(model, years, opts.record, opts.snapshot, opts.frames)
    else
        model:run(years, 1)
    end
    if graph then model:process("spread"):liveliness(model, graph.start) end
    if opts.annals or (opts.annals == nil and opts.record) then annals = History.Annals(model):compile() end
    if opts.legends ~= false then History.Legends.compile(model, annals) end
    return model, frames, annals
end

return History

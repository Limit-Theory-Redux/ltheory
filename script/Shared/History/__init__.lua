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
    Processes = {
        Economy = require("Shared.History.Civ.EconomyProcess"),
        Investment = require("Shared.History.Civ.InvestmentProcess"),
        Diplomacy = require("Shared.History.Civ.DiplomacyProcess"),
        Deployment = require("Shared.History.Civ.DeploymentProcess"),
        Conflict = require("Shared.History.Civ.ConflictProcess"),
        Control = require("Shared.History.Civ.ControlProcess"),
        Events = require("Shared.History.Civ.EventsProcess"),
        People = require("Shared.History.Civ.PeopleProcess"),
        Stats = require("Shared.History.Civ.StatsProcess"),
    },
}

---A model with the standard processes, in order: the economy, spending, diplomacy, then the systems'
---part of it (fleets to garrisons and fronts, battles, who controls each system), then events,
---rulers and the census.
---@param options table|nil As `CivModel`'s
---@return CivModel
function History.standard(options)
    local model = CivModel(options)
    model:register(History.Processes.Economy())
    model:register(History.Processes.Investment())
    model:register(History.Processes.Diplomacy())
    model:register(History.Processes.Deployment())
    model:register(History.Processes.Conflict())
    model:register(History.Processes.Control())
    model:register(History.Processes.Events())
    model:register(History.Processes.People())
    model:register(History.Processes.Stats())
    return model
end

return History

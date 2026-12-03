-- History: a star system run for years with the game's own rules. Design: doc/script/history.md
return {
    Historian = require("Modules.History.Managers.Historian"),
    Genesis = require("Modules.History.Managers.Genesis"),
    Processes = {
        Credits = require("Modules.History.Processes.CreditsProcess"),
        Ore = require("Modules.History.Processes.OreProcess"),
        Stock = require("Modules.History.Processes.StockProcess"),
        Fleet = require("Modules.History.Processes.FleetProcess"),
        Loss = require("Modules.History.Processes.LossProcess"),
        ShipWear = require("Modules.History.Processes.ShipWearProcess"),
    },
}

-- History: a star system run for years with the game's own rules. Design: doc/script/history.md
return {
    Historian = require("Modules.History.Managers.Historian"),
    Processes = {
        Credits = require("Modules.History.Processes.CreditsProcess"),
        Ore = require("Modules.History.Processes.OreProcess"),
        ShipWear = require("Modules.History.Processes.ShipWearProcess"),
    },
}

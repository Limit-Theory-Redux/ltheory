-- Fitting: ship modules and the slots they fit in. Players see "modules"; the code domain is Fitting,
-- since script/Modules is the ECS's own folder. Design: doc/script/fitting.md
return {
    Components = require("Modules.Fitting.Components"),
    FittingData = require("Modules.Fitting.FittingData"),
    FitRules = require("Modules.Fitting.FitRules"),
    Loadouts = require("Modules.Fitting.Loadouts"),
    ModuleDesigns = require("Modules.Fitting.ModuleDesigns"),
    PowerOrders = require("Modules.Fitting.PowerOrders"),
    SavedFit = require("Modules.Fitting.SavedFit"),
    ShipModule = require("Modules.Fitting.ShipModule"),
    ShipFit = require("Modules.Fitting.ShipFit"),
    ShipHeat = require("Modules.Fitting.ShipHeat"),
    ShipPower = require("Modules.Fitting.ShipPower"),
    SlotLayout = require("Modules.Fitting.SlotLayout"),
    StatFold = require("Modules.Fitting.StatFold"),
    StationFit = require("Modules.Fitting.StationFit"),
    Systems = require("Modules.Fitting.Systems"),
}

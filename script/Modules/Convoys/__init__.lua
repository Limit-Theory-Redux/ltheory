-- Convoys: factions' guarded trade between star systems, through the gates. Design: doc/script/convoys.md
return {
    Components = require("Modules.Convoys.Components"),
    Markets = require("Modules.Convoys.Managers.ConvoyMarkets"),
    Ships = require("Modules.Convoys.Managers.ConvoyShips"),
    Raiders = require("Modules.Convoys.Managers.ConvoyRaiders"),
    System = require("Modules.Convoys.Systems.ConvoySystem"),
}

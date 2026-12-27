-- Docking: ships taking a port at a station, gliding in, staying with the station, and leaving.
-- Design: doc/script/docking.md
return {
    Components = require("Modules.Docking.Components"),
    System = require("Modules.Docking.Systems.DockingSystem"),
    Repair = require("Modules.Docking.Managers.ShipRepair"),
}

return {
    ShipData          = require("Modules.Constructs.Components.ShipDataComponent"),
    Engines           = require("Modules.Constructs.Components.EnginesComponent"),
    Defense           = require("Modules.Constructs.Components.DefenseComponent"),
    TravelDrive       = require("Modules.Constructs.Components.TravelDriveComponent"),
    AutoPilot         = require("Modules.Constructs.Components.AutoPilotComponent"),
    ShipFlightControl = require("Modules.Constructs.Components.ShipFlightControlComponent"),
    ControlInput      = require("Modules.Constructs.Components.ControlInputComponent"),
    ControlOwner      = require("Modules.Constructs.Components.ControlOwnerComponent"),
    FlightProfile     = require("Modules.Constructs.Components.FlightProfileComponent"),
    Targetable        = require("Modules.Constructs.Components.TargetableComponent"),
    Turret            = require("Modules.Constructs.Components.TurretComponent"),
    Targeting         = require("Modules.Constructs.Components.TargetingComponent"),
    WeaponControl     = require("Modules.Constructs.Components.WeaponControlComponent"),
    WeaponCapacitor   = require("Modules.Constructs.Components.WeaponCapacitorComponent"),
    WeaponTracking    = require("Modules.Constructs.Components.WeaponTrackingComponent"),
    Beam              = require("Modules.Constructs.Components.BeamComponent"),
    StationPart       = require("Modules.Constructs.Components.StationPartComponent"),
    StationDrone      = require("Modules.Constructs.Components.StationDroneComponent"),
    AsteroidBase      = require("Modules.Constructs.Components.AsteroidBaseComponent"),

    -- Kind marker: no data, found by viewing it.
    SpaceStation      = require("Modules.Constructs.Components.SpaceStationComponent"),
}

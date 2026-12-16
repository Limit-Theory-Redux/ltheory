-- The map's modes, in the order of their keys (1, 2, ...) and of the mode bar. A new mode is a file
-- here (a `MapMode`) and a line in this list.
return {
    require("Modules.Map.Modes.Physical"),
    require("Modules.Map.Modes.Factions"),
    require("Modules.Map.Modes.Economy"),
    require("Modules.Map.Modes.Security"),
    require("Modules.Map.Modes.Resources"),
    require("Modules.Map.Modes.History"),
    require("Modules.Map.Modes.Exploration"),
    require("Modules.Map.Modes.Stars"),
    require("Modules.Map.Modes.Realms"),
}

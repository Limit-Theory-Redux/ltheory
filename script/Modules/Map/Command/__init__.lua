-- The Command tab's modes (`GameMenu`), in the order of their keys (1, 2, ...) and of the mode bar:
-- the map of what the player commands, its assets' sensors, heat, threats and logistics. A new mode is
-- a file here (a `MapMode`) and a line in this list.
return {
    require("Modules.Map.Command.Assets"),
    require("Modules.Map.Command.Sensors"),
    require("Modules.Map.Command.Heat"),
    require("Modules.Map.Command.Threat"),
    require("Modules.Map.Command.Logistics"),
}

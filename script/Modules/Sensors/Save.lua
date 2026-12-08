local SaveSchema = require("Core.Save.SaveSchema")
local Sensors = require("Modules.Sensors.Components")

-- Sensor pictures are rebuilt from what the sensors see; signatures belong to the entities' setups.
-- Rules: doc/script/savegame.md

SaveSchema.transientAll(Sensors, { reason = "a sensor picture, rebuilt from what is seen" })

return true

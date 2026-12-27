local SaveSchema = require("Core.Save.SaveSchema")
local Sensors = require("Modules.Sensors.Components")

-- What the Sensors module saves: what the player's scans have read of a ship or a wreck. Sensor pictures
-- are rebuilt from what the sensors see; signatures belong to the entities' setups.
-- Rules: doc/script/savegame.md

SaveSchema.component(Sensors.ScanRecord, {
    version = 1,
    incidental = true,
    fields = { level = "number", cargo = { itemMap = "number" }, at = "number" },
})

SaveSchema.transientAll(Sensors, { reason = "a sensor picture, rebuilt from what is seen" })

return true

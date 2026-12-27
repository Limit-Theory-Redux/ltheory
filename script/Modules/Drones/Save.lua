local SaveSchema = require("Core.Save.SaveSchema")
local Drones = require("Modules.Drones.Components")

-- What the Drones module saves: nothing. A carrier's modules (`Modules/Fitting/SavedFit.lua`) or a station's
-- archetype give it its bay again, all its drones aboard, and those in flight when the game was saved are
-- left out.
-- Rules: doc/script/savegame.md

SaveSchema.transient(Drones.DroneBay, { reason = "its carrier's archetype gives it again, its drones aboard" })
SaveSchema.transient(Drones.Drone, { entity = true, reason = "a drone in flight, back in its carrier's bay" })

return true

local SaveSchema = require("Core.Save.SaveSchema")
local Travel = require("Modules.Travel.Components")

-- What the Travel module saves: nothing of its gates, which are rebuilt from the galaxy's gate records
-- (`GalaxyGates`, made from the ways the history saves) whenever their system is built.
-- Rules: doc/script/savegame.md

SaveSchema.transient(Travel.Gate, { entity = true, reason = "a gate, rebuilt from the galaxy's gate records" })

return true

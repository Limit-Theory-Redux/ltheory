local SaveSchema = require("Core.Save.SaveSchema")
local Celestial = require("Modules.CelestialObjects.Components")

-- The star system's bodies are generated from the seed (`SaveKeys`): their components are what the
-- generation gives them. Rules: doc/script/savegame.md

SaveSchema.transientAll(Celestial, { reason = "generated from the seed" })

return true

local SaveSchema = require("Core.Save.SaveSchema")
local Spatial = require("Modules.Spatial.Components")

-- A body's orbit moves on while orbits run: its phase is laid over the generated body's on load.
-- The rest of the module is generated from the seed. Rules: doc/script/savegame.md

SaveSchema.component(Spatial.Orbit, {
    version = 1,
    create = function() return Spatial.Orbit(0) end,
    fields = { phase = "number", running = "boolean" },
    incidental = true,
})
SaveSchema.transientAll(Spatial, { reason = "generated from the seed" })

return true

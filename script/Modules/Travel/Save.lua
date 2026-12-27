local SaveSchema = require("Core.Save.SaveSchema")
local Travel = require("Modules.Travel.Components")

-- What the Travel module saves: nothing of its gates, which are rebuilt from the galaxy's gate records
-- (`GalaxyGates`, derived from the galaxy and its history) whenever their system is built. Of a ship that charges to
-- open a wormhole, where to and how far it is: the wormhole itself gathers again from that (`WormholeDriveSystem`).
-- Rules: doc/script/savegame.md

SaveSchema.transient(Travel.Gate, { entity = true, reason = "a gate, rebuilt from the galaxy's gate records" })
SaveSchema.component(Travel.WormholeDrive, {
    version = 1,
    fields = { to = "number", charge = "number", shape = "string" },
    incidental = true,
})

return true

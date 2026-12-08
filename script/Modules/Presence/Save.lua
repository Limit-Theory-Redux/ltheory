local SaveSchema = require("Core.Save.SaveSchema")
local Presence = require("Modules.Presence.Components")

-- What the Presence module saves: the virtual bodies of what is not in the scene (wrecks), and what
-- they are. Everything loads virtual; `PresenceSystem` puts back into the scene what is near the
-- camera. A virtual ship (`Dormant`) loads as a ship and goes back to sleep (its archetype's
-- `finish`). Rules: doc/script/savegame.md

SaveSchema.component(Presence.Presence, {
    version = 1,
    create = function() return Presence.Presence("wreck") end,
    fields = { kind = "string", drive = "string" },
    afterLoad = function(cmp) cmp.materialized = false end,
})

SaveSchema.component(Presence.VirtualBody, {
    version = 1,
    create = function() return Presence.VirtualBody(Position(0, 0, 0)) end,
    fields = { position = "position", velocity = "vec3d", rotation = "quat", drag = "number" },
})

SaveSchema.transient(Presence.Dormant, { reason = "a sleeping ship sleeps again after its archetype rebuilt it" })

return true

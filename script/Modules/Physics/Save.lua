local SaveSchema = require("Core.Save.SaveSchema")
local Components = require("Modules.Physics.Components")

-- What the Physics module's components save. Rules: doc/script/savegame.md

SaveSchema.component(Components.Transform, {
    version = 1,
    fields = {
        pos = "position", rot = "quat", scale = "number",
        posLocal = "position", rotLocal = "quat", scaleLocal = "number",
    },
    incidental = true,
})

SaveSchema.component(Components.Mass, {
    version = 1,
    fields = { mass = "number" },
    incidental = true,
})

SaveSchema.component(Components.Density, {
    version = 1,
    fields = {},
    incidental = true,
})

-- The well is found again by `GravityWellSystem` on its next update; the velocity it carries the ship
-- at is kept, so the ship does not jolt. The drag is the ship's flight profile's: its archetype gives
-- the well the drag its rebuilt body has.
SaveSchema.component(Components.GravityWell, {
    version = 1,
    create = function() return Components.GravityWell(0) end,
    fields = {
        _carriedX = { type = "number", default = 0 },
        _carriedY = { type = "number", default = 0 },
        _carriedZ = { type = "number", default = 0 },
    },
    incidental = true,
})

-- The engine's body: rebuilt by the entity's archetype (`SaveArchetypes`), which restores its
-- position, rotation and velocities.
SaveSchema.transient(Components.RigidBody, { reason = "engine body, rebuilt by the archetype" })
SaveSchema.transient(Components.FieldBody,
    { entity = true, reason = "stands for an item in a field (a missile in flight)" })

return true

local SaveSchema = require("Core.Save.SaveSchema")
local Rendering = require("Modules.Rendering.Components")

-- Rendering saves nothing: meshes, materials and lights are rebuilt with the entities they belong
-- to (their archetypes, or the generation from the seed); effect lights are moments.
-- Rules: doc/script/savegame.md

SaveSchema.transient(Rendering.LightEffect, { entity = true, reason = "a passing effect" })
SaveSchema.transientAll(Rendering, { reason = "render state, rebuilt with its entity" })

return true

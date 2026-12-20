local SaveSchema = require("Core.Save.SaveSchema")
local Fitting = require("Modules.Fitting.Components")

-- A hull's slots are rebuilt with its hull, from its generator's record.
-- Rules: doc/script/savegame.md

SaveSchema.transientAll(Fitting, { reason = "a hull's slots, rebuilt with its hull" })

return true

local SaveSchema = require("Core.Save.SaveSchema")
local Docking = require("Modules.Docking.Components")

-- Docking saves nothing yet: a port's geometry comes with its station's hull, and a ship in or near
-- a port loads free beside it (its agent docks again when its work needs it).
-- Rules: doc/script/savegame.md

SaveSchema.transientAll(Docking, { reason = "docking in progress; ships load undocked" })

return true

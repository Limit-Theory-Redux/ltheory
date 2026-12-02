local SaveSchema = require("Core.Save.SaveSchema")
local Cameras = require("Modules.Cameras.Components")

-- Cameras are made by the game's controllers when a game starts or loads. Rules: doc/script/savegame.md

SaveSchema.transient(Cameras.CameraData, { entity = true, reason = "made by the player's controller" })

return true

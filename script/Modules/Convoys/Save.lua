local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Convoys = require("Modules.Convoys.Components")

-- What the Convoys module saves: each ship's part in its convoy, and the convoys (records of plain data,
-- their cargo by item name). Rules: doc/script/savegame.md

SaveSchema.component(Convoys.Member, {
    version = 1,
    create = function() return Convoys.Member("", "cargo", 0) end,
    fields = {
        convoy = "string", role = "string", slot = "number", underWay = "boolean", arrived = "boolean",
        station = "entityId", lines = SaveTypes.plainWith({ "station" }, { "item" }), stops = "number",
        done = "boolean",
    },
})

SaveGame.section {
    id = "convoys",
    version = 1,
    optional = true,
    save = function()
        local ConvoySystem = require("Modules.Convoys.Systems.ConvoySystem")
        return { convoys = ConvoySystem.convoys, made = ConvoySystem.made, nextAt = ConvoySystem.nextAt }
    end,
    load = function(data)
        local ConvoySystem = require("Modules.Convoys.Systems.ConvoySystem")
        ConvoySystem.convoys, ConvoySystem.made = data.convoys or {}, data.made or 0
        ConvoySystem.nextAt = data.nextAt
    end,
}

return true

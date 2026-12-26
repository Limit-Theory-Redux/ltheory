local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local Fitting = require("Modules.Fitting.Components")
local ModuleDesigns = require("Modules.Fitting.ModuleDesigns")

-- The game's module designs, before anything that names one. A save without them has the ones a game
-- starts with. A hull's slots are rebuilt with its hull, from its generator's record.
-- Rules: doc/script/savegame.md

SaveGame.section {
    id = ModuleDesigns.SECTION,
    version = 1,
    order = -900,
    save = function() return { designs = ModuleDesigns.list() } end,
    load = function(data, ctx) ModuleDesigns.restore(data.designs, ctx) end,
}

SaveSchema.transientAll(Fitting, { reason = "a hull's slots, rebuilt with its hull" })

return true

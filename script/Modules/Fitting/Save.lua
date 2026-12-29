local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local Fitting = require("Modules.Fitting.Components")
local ModuleDesigns = require("Modules.Fitting.ModuleDesigns")
local SavedFit = require("Modules.Fitting.SavedFit")
local ShipModule = require("Modules.Fitting.ShipModule")
local Registry = require("Core.ECS.Registry")

-- What the Fitting module saves: the game's module designs, how far its modules' serial numbers have come,
-- and the modules in each ship's slots.
-- Rules: doc/script/savegame.md

-- Before anything that names a design. A save without them has the ones a game starts with.
SaveGame.section {
    id = ModuleDesigns.SECTION,
    version = 1,
    order = -900,
    save = function() return { designs = ModuleDesigns.own() } end,
    load = function(data, ctx) ModuleDesigns.restore(data.designs, ctx) end,
}

-- After the ships: those are built with their default loadouts first, whose modules count too. In a save from
-- before, modules have no serial number, and get one as they are built.
SaveGame.section {
    id = "fitting.serials",
    version = 1,
    order = 900,
    optional = true,
    save = function() return { last = ShipModule.getLastSerial() } end,
    load = function(data) ShipModule.setLastSerial(data.last) end,
}

-- A hull's slots are rebuilt with it, from its generator's record, and a ship's default loadout with them; the
-- modules it had then go into them (`SavedFit`). Before the components that hold what its modules gave it
-- (`order`), which are saved as play left them. A save without its modules leaves it its default loadout.
SaveSchema.component(Fitting.Slots, {
    version = 1,
    incidental = true,
    order = -1,
    create = function() return Fitting.Slots({ sizeClass = 0, lengthM = 0, slots = {} }) end,
    save = function(cmp) return SavedFit.record(cmp) end,
    load = function(cmp, rec, ctx)
        local ship = rec.modules and Registry:getEntityById(cmp:getEntityId())
        if ship then SavedFit.restore(ship, cmp, rec, ctx) end
    end,
    afterLoad = function(cmp, ship, ctx) SavedFit.settle(ship, cmp, ctx) end,
})

SaveSchema.transient(Fitting.RepairWork, { reason = "its ship's modules give it again as they are put back" })

return true

local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local Travel = require("Modules.Travel.Components")

-- What the Travel module saves: nothing of its gates, which are rebuilt from the galaxy's gate records
-- (`GalaxyGates`, made from the ways the history saves) whenever their system is built. Of a ship that charges to
-- open a wormhole, where to and how far it is: the wormhole itself gathers again from that (`WormholeDriveSystem`).
-- Rules: doc/script/savegame.md

SaveSchema.transient(Travel.Gate, { entity = true, reason = "a gate, rebuilt from the galaxy's gate records" })
SaveSchema.component(Travel.WormholeDrive, {
    version = 1,
    fields = { to = "number", charge = "number", shape = "string", isSlow = "boolean", chargeS = "number",
        isDamaged = "boolean" },
    incidental = true,
})

-- The wormholes that opened by themselves: records of plain data (`PassingWormholeSystem`).
SaveGame.section {
    id = "passingWormholes",
    version = 1,
    optional = true,
    save = function()
        local Passing = require("Modules.Travel.Systems.PassingWormholeSystem")
        local list = {}
        for i, passing in ipairs(Passing.list) do
            local record, found = {}, {}
            for key, value in pairs(passing) do record[key] = value end
            for faction in pairs(passing.found) do found[#found + 1] = faction end
            table.sort(found)
            record.found = found
            list[i] = record
        end
        return { list = list, made = Passing.made, nextAt = Passing.nextAt }
    end,
    load = function(data)
        local Passing = require("Modules.Travel.Systems.PassingWormholeSystem")
        Passing:clear()
        for i, record in ipairs(data.list or {}) do
            local found = {}
            for _, faction in ipairs(record.found or {}) do found[faction] = true end
            record.found = found
            Passing.list[i] = record
        end
        Passing.made, Passing.nextAt = data.made or 0, data.nextAt
    end,
}

-- The realms' expeditions (`ExpeditionSystem`): records of plain data.
SaveGame.section {
    id = "expeditions",
    version = 1,
    optional = true,
    save = function()
        local Expeditions = require("Modules.Travel.Systems.ExpeditionSystem")
        return { list = Expeditions.list, made = Expeditions.made, funds = Expeditions.funds,
            nextAt = Expeditions.nextAt, lookAt = Expeditions.lookAt }
    end,
    load = function(data)
        local Expeditions = require("Modules.Travel.Systems.ExpeditionSystem")
        Expeditions:clear()
        Expeditions.list, Expeditions.made = data.list or {}, data.made or 0
        Expeditions.funds, Expeditions.nextAt, Expeditions.lookAt = data.funds or {}, data.nextAt or {}, data.lookAt
    end,
}

return true

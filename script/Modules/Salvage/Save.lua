local SaveSchema = require("Core.Save.SaveSchema")
local Salvage = require("Modules.Salvage.Components")

-- What the Salvage module saves: wrecks, what they hold and how much is left of them. They load
-- virtual (`Presence`), and their hulks come into the scene near the camera. Fires and burns are on the engine's
-- clock and end with the session. Rules: doc/script/savegame.md

SaveSchema.component(Salvage.Wreck, {
    version = 1,
    create = function() return Salvage.Wreck({ lostAt = 0 }) end,
    fields = {
        kind = "string", seed = "seed", generation = "any", hull = "any", name = "string", scrap = "number",
        cargo = { itemMap = "number" }, integrity = "number", maxIntegrity = "number",
    },
    -- Its times are on the engine's clock, which starts again with each session: as if it were
    -- lost just now and had stopped burning.
    afterLoad = function(cmp, entity)
        cmp.lostAt = Engine:getTime()
        cmp.burnUntil = nil
        -- The wreck system keeps its wrecks in a list; their hulks come back near the camera.
        local WreckSystem = require("Modules.Salvage.Systems.WreckSystem")
        table.insert(WreckSystem.wrecks, entity)
    end,
})

-- What its wreck tells of how a ship was lost; times on the economy's clock, which is saved.
SaveSchema.component(Salvage.WreckLog, {
    version = 1,
    create = function() return Salvage.WreckLog({}) end,
    fields = {
        name = "string", kind = "string", faction = "entity", owner = "entity", cargo = { itemMap = "number" },
        jobKind = "any", jobItem = "item", jobFrom = "entity", jobTo = "entity",
        killer = "entity", killerName = "any", killerFaction = "entity", lostAt = "number",
        history = "any",
    },
})

SaveSchema.transient(Salvage.Fire, { entity = true, reason = "a fire on the engine's clock" })
SaveSchema.transientAll(Salvage, { reason = "on the engine's clock" })

return true

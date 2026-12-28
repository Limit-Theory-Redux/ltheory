local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local Salvage = require("Modules.Salvage.Components")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

-- What the Salvage module saves: wrecks, what they hold and how much is left of them. They load
-- virtual (`Presence`), and their hulks come into the scene near the camera. Fires and burns are on the engine's
-- clock and end with the session. And the wrecks in the systems the player is not in (`LeftWrecks`).
-- Rules: doc/script/savegame.md

SaveSchema.component(Salvage.Wreck, {
    version = 1,
    create = function() return Salvage.Wreck({ lostAt = 0 }) end,
    fields = {
        kind = "string", seed = "seed", generation = "any", hull = "any", name = "string", scrap = "number",
        maxScrap = "number", cargo = { itemMap = "number" }, cargoHad = { itemMap = "number" },
        integrity = "number", maxIntegrity = "number",
        seen = { type = "boolean", default = false }, brokeSeed = "any", modules = "any",
    },
    -- Its times are on the engine's clock, which starts again with each session: as if it were
    -- lost just now and had stopped burning.
    afterLoad = function(cmp, entity)
        cmp.lostAt = Engine:getTime()
        cmp.burnUntil = nil
        -- A record without its hull's scrap: the whole of its kind's.
        if cmp.maxScrap <= 0 then
            local kind = ShipKinds[cmp.kind]
            cmp.maxScrap = math.max(cmp.scrap, kind and kind.scrap or 0)
        end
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
        history = "any", locked = "boolean",
    },
})

-- The wrecks in the systems the player is not in, as `EntitySerializer` wrote them: their sections
-- migrate as a save's do when they come back.
SaveGame.section {
    id = "salvage.leftWrecks",
    version = 1,
    optional = true,
    save = function() return require("Modules.Salvage.Managers.LeftWrecks"):data() end,
    load = function(data) require("Modules.Salvage.Managers.LeftWrecks"):load(data) end,
}

SaveSchema.transient(Salvage.Fire, { entity = true, reason = "a fire on the engine's clock" })
SaveSchema.transient(Salvage.Hulk, { entity = true, reason = "a wreck's hull, built again near the camera" })
SaveSchema.transientAll(Salvage, { reason = "on the engine's clock" })

return true

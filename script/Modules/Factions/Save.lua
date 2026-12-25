local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Factions = require("Modules.Factions.Components")

-- What the Factions module saves. Rules: doc/script/savegame.md

SaveSchema.component(Factions.Faction, {
    version = 1,
    required = true,
    fields = { name = "string", factionType = "number", color = "color", team = "team" },
})

SaveSchema.component(Factions.FactionMembership, {
    version = 1,
    fields = { faction = "entityId" },
})

SaveSchema.component(Factions.Allegiance, {
    version = 1,
    create = function() return Factions.Allegiance(nil, nil, 0.5) end,
    fields = { liege = "entityId", liegeName = "string", loyalty = "number" },
})

SaveSchema.component(Factions.FactionRelations, {
    version = 1,
    fields = { dispositions = { idMap = "number" }, baselines = { idMap = "number" } },
})

-- A combat agent's standing task (its post, its patrol, its ward) is kept; what it is doing at the
-- moment (its target, its order) it takes up again.
SaveSchema.component(Factions.CombatAgent, {
    version = 1,
    fields = {
        task = "any", patrol = { list = "position" }, postId = "entityId", wingKey = "string", ward = "entityId",
        raids = "number", forcedTarget = "entityId",
    },
})

-- The doctrine is kept; the manoeuvre in progress is chosen again.
SaveSchema.component(Factions.CombatTactics, {
    version = 1,
    create = function() return Factions.CombatTactics(nil) end,
    fields = { doctrine = "any" },
})

-- Threat by station. Danger hotspots fade within minutes and are found again from fresh hits.
SaveGame.section {
    id = "factions.threat",
    version = 1,
    optional = true,
    save = function(ctx)
        local Threat = require("Modules.Factions.Systems.ThreatSystem")
        return {
            threat = SaveTypes.resolve({ idMap = "number" }).save(Threat.threat, ctx),
            lastHotspotId = Threat.lastHotspotId,
        }
    end,
    load = function(data, ctx)
        local Threat = require("Modules.Factions.Systems.ThreatSystem")
        Threat.threat = SaveTypes.resolve({ idMap = "number" }).load(data.threat or {}, ctx, Threat.threat) or {}
        Threat.lastHotspotId = data.lastHotspotId or Threat.lastHotspotId
    end,
}

-- The system whose danger the player's visit started with: a load brings none of it back. The levels are
-- reckoned again from what the history and the threat, both saved, hold.
SaveGame.section {
    id = "factions.lawlessness",
    version = 1,
    optional = true,
    save = function()
        return { seeded = require("Modules.Factions.Systems.LawlessnessSystem").seeded }
    end,
    load = function(data)
        require("Modules.Factions.Systems.LawlessnessSystem").seeded = data.seeded
    end,
}

SaveGame.section {
    id = "factions.clock",
    version = 1,
    order = -100,
    save = function()
        return { time = require("Modules.Factions.Systems.FactionSystem").time }
    end,
    load = function(data)
        local FactionSystem = require("Modules.Factions.Systems.FactionSystem")
        FactionSystem.time = data.time or FactionSystem.time
    end,
}

-- Who governs the system's space and each planet's (`TerritoryManager`).
SaveGame.section {
    id = "factions.territory",
    version = 1,
    optional = true,
    save = function(ctx)
        local Territory = require("Modules.Factions.Managers.TerritoryManager")
        local ids = SaveTypes.resolve({ idMap = "entityId" })
        return {
            system = SaveTypes.resolve("entityId").save(Territory.system, ctx),
            planets = ids.save(Territory.planets, ctx),
            stations = ids.save(Territory.stations, ctx),
        }
    end,
    load = function(data, ctx)
        local Territory = require("Modules.Factions.Managers.TerritoryManager")
        local ids = SaveTypes.resolve({ idMap = "entityId" })
        Territory:clear()
        Territory.system = SaveTypes.resolve("entityId").load(data.system, ctx)
        Territory.planets = ids.load(data.planets or {}, ctx, {}) or {}
        Territory.stations = ids.load(data.stations or {}, ctx, {}) or {}
    end,
}

SaveGame.rng("factions.tactics", function() return require("Modules.Factions.Systems.CombatTacticsSystem").rng end)

return true

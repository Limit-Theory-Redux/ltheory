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
-- moment (its target, its order) it takes up again. A raider's patrol is the place it lies in wait at.
SaveSchema.component(Factions.CombatAgent, {
    version = 1,
    fields = {
        task = "any", patrol = { list = "position" }, postId = "entityId", wingKey = "string", ward = "entityId",
        raids = "number", forcedTarget = "entityId", leaveAt = "number", over = "string", armedOnly = "boolean",
    },
})

-- The fleet and the plan are kept; what the admiral knows of the enemy they find out again.
SaveSchema.component(Factions.Admiral, {
    version = 1,
    fields = {
        leaderId = "entityId", ships = { idMap = "number" }, plan = "string", targetId = "entityId", since = "number",
    },
})

SaveSchema.component(Factions.HomeFleet, {
    version = 1,
    fields = { group = "number", kind = "string" },
})

SaveSchema.component(Factions.Service, {
    version = 1,
    create = function() return Factions.Service(0, 0) end,
    fields = { ordersFrom = "entityId", wing = "entityId" },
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

-- The marauders' lure under way and when each system last had one (`LureSystem`): the orders its ships
-- fly are their captains' own, and saved with them.
local lureData = SaveTypes.plainWith({ "bait", "ship", "signal" })
SaveGame.section {
    id = "factions.lure",
    version = 1,
    optional = true,
    save = function(ctx)
        local Lures = require("Modules.Factions.Systems.LureSystem")
        local lastAt = {}
        for system, at in pairs(Lures.lastAt) do lastAt[#lastAt + 1] = { system = system, at = at } end
        table.sort(lastAt, function(a, b) return a.system < b.system end)
        return { lastAt = lastAt, lure = Lures.lure and lureData.save(Lures.lure, ctx) or nil }
    end,
    load = function(data, ctx)
        local Lures = require("Modules.Factions.Systems.LureSystem")
        Lures:forget()
        for _, entry in ipairs(data.lastAt or {}) do Lures.lastAt[entry.system] = entry.at end
        local lure = data.lure and lureData.load(data.lure, ctx)
        if lure and lure.bait then Lures.lure = lure end
    end,
}

-- The raid on a station under way, and when the next may set out (`StationRaidSystem`): the orders its ships fly are
-- their captains' own, and saved with them.
local stationRaidData = SaveTypes.plainWith({ "station", "band", "ship", "by" }, { "item" })
SaveGame.section {
    id = "factions.stationRaid",
    version = 1,
    optional = true,
    save = function(ctx)
        local Raids = require("Modules.Factions.Systems.StationRaidSystem")
        return { nextAt = Raids.nextAt, raid = Raids.raid and stationRaidData.save(Raids.raid, ctx) or nil }
    end,
    load = function(data, ctx)
        local Raids = require("Modules.Factions.Systems.StationRaidSystem")
        Raids:clear()
        Raids.nextAt = data.nextAt
        local raid = data.raid and stationRaidData.load(data.raid, ctx)
        if raid and raid.station then Raids.raid = raid end
    end,
}

-- The ships that gave up, and whose truce was broken by whom (`SurrenderSystem`); a demand not answered yet lapses.
local surrenderData = SaveTypes.plainWith({ "ship", "victor", "owner" })
SaveGame.section {
    id = "factions.surrender",
    version = 1,
    optional = true,
    save = function(ctx)
        return surrenderData.save(require("Modules.Factions.Systems.SurrenderSystem"):toData(), ctx)
    end,
    load = function(data, ctx)
        require("Modules.Factions.Systems.SurrenderSystem"):fromData(surrenderData.load(data, ctx) or {})
    end,
}

SaveGame.rng("factions.lure", function() return require("Modules.Factions.Systems.LureSystem").rng end)
SaveGame.rng("factions.officers", function() return require("Modules.Factions.Systems.OfficerSystem").rng end)
SaveGame.rng("factions.tactics", function() return require("Modules.Factions.Systems.CombatTacticsSystem").rng end)

return true

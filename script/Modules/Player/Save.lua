local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveMigrations = require("Core.Save.SaveMigrations")
local Player = require("Modules.Player.Components")

-- What the Player module saves: the player's contracts, the fleet groups and weapon groups of the
-- player's ships, who the player and the player's ship are, and what the player owns in the systems
-- they are not in (`FarAssets`). Rules: doc/script/savegame.md

SaveSchema.component(Player.Contract, {
    version = 1,
    create = function() return Player.Contract({}) end,
    fields = {
        kind = "string", key = "string", projectId = "entityId", ownerId = "entityId", stationId = "entityId",
        spotId = "number", wardId = "entityId", payout = "number", duration = "number", onPost = "number",
        expiresAt = "number",
    },
    -- The job board slot the contract holds, claimed again: its key names the entities by id, which
    -- a load changes (`PlayerContracts:accept`).
    afterLoad = function(cmp)
        local target = cmp.kind == "patrol" and cmp.stationId or cmp.spotId or cmp.wardId
        if not target then return end
        cmp.key = (cmp.kind == "patrol" and "patrol:" or "sweep:") .. target
        require("Modules.Economy.Systems.EconomyAgentSystem"):setExternalClaim("player", cmp.key, 1)
    end,
})

-- The fleet groups a ship of the player's is in (`PlayerFleet:assignGroup`), with the ship.
SaveSchema.component(Player.FleetGroup, { version = 1, fields = { mask = "number" } })

-- A ship's weapon groups (`PlayerWeaponGroups`), with the ship: each group's kind and its mounts by
-- name, and the picked group. A group of a kind the game doesn't know, or a mount name that isn't a
-- string, is dropped and reported; the mounts are checked against the ship's when it next flies.
SaveSchema.component(Player.WeaponGroups, {
    version = 1,
    save = function(cmp)
        local groups = {}
        for i, group in ipairs(cmp.groups) do groups[i] = { kind = group.kind, mounts = group.mounts } end
        return { groups = groups, picked = cmp.picked }
    end,
    load = function(cmp, rec, ctx)
        local known = {}
        local kinds = require("Modules.Player.Managers.PlayerWeaponGroups").KINDS
        for _, kind in ipairs(kinds) do known[kind] = true end
        cmp.groups = {}
        for _, group in ipairs(type(rec.groups) == "table" and rec.groups or {}) do
            if type(group) == "table" and known[group.kind] and type(group.mounts) == "table" then
                local mounts = {}
                for _, id in ipairs(group.mounts) do
                    if type(id) == "string" then
                        mounts[#mounts + 1] = id
                    else
                        ctx:warn("weapon group mount %s dropped", tostring(id))
                    end
                end
                cmp.groups[#cmp.groups + 1] = { kind = group.kind, mounts = mounts }
            else
                ctx:warn("weapon group of kind %s dropped", tostring(type(group) == "table" and group.kind))
            end
        end
        cmp.picked = type(rec.picked) == "number" and rec.picked or 1
    end,
})

SaveGame.section {
    id = "player",
    version = 1,
    save = function(ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        if not PlayerManager.player then return nil end
        local ship = PlayerManager.ship
        return { player = ctx:refOf(PlayerManager.player.id), ship = ship and ctx:refOf(ship.id) }
    end,
    load = function(data, ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        PlayerManager.player = ctx:entityOf(data.player)
        PlayerManager.ship = ctx:entityOf(data.ship)
    end,
}

-- The player's faction (`PlayerFaction`): the faction itself is an entity saved with the world.
SaveGame.section {
    id = "player.faction",
    version = 1,
    optional = true,
    save = function(ctx)
        local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
        if not PlayerFaction:get() then return nil end
        return { faction = ctx:refOf(PlayerFaction.faction), lastBalance = PlayerFaction.lastBalance,
            nextLevyAt = PlayerFaction.nextLevyAt, levyPaid = PlayerFaction.levyPaid }
    end,
    load = function(data, ctx)
        local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
        PlayerFaction:clear()
        PlayerFaction.faction = ctx:idOf(data.faction)
        PlayerFaction.lastBalance, PlayerFaction.nextLevyAt = data.lastBalance, data.nextLevyAt
        PlayerFaction.levyPaid = data.levyPaid or 0
    end,
}

-- The records of the player's ships and stations in other systems, and of those flying between
-- systems on an order: each as `EntitySerializer` wrote it, so its sections migrate as a save's do
-- when it comes back. Version 2: a record a ship or station.
SaveGame.section {
    id = "player.farAssets",
    version = 2,
    optional = true,
    save = function()
        local FarAssets = require("Modules.Player.Managers.FarAssets")
        if not next(FarAssets.bySystem) and #FarAssets.travelling == 0 then return nil end
        local systems = {}
        for system, records in pairs(FarAssets.bySystem) do
            systems[#systems + 1] = { system = system, records = records }
        end
        table.sort(systems, function(a, b) return a.system < b.system end)
        return { systems = systems, travelling = FarAssets.travelling }
    end,
    load = function(data)
        local FarAssets = require("Modules.Player.Managers.FarAssets")
        FarAssets:clear()
        for _, entry in ipairs(data.systems or {}) do FarAssets.bySystem[entry.system] = entry.records end
        FarAssets.travelling = data.travelling or {}
    end,
}

-- Version 1 kept a system's ships and stations in one record: it stays one, its ships unable to take
-- orders on their own (a record of several).
SaveMigrations.register("player.farAssets", 1, function(data)
    for _, entry in ipairs(data.systems or {}) do
        entry.records, entry.record = { entry.record }, nil
    end
    return data
end)

return true

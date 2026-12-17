local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveMigrations = require("Core.Save.SaveMigrations")
local Player = require("Modules.Player.Components")

-- What the Player module saves: the player's contracts, the fleet groups of the player's ships, who the
-- player and the player's ship are and the course plotted while docked, the player's finances, and
-- what the player owns in the systems they are not in (`FarAssets`). Rules: doc/script/savegame.md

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

SaveGame.section {
    id = "player",
    version = 1,
    save = function(ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        if not PlayerManager.player then return nil end
        local course = require("Modules.Player.Systems.PlayerDockingSystem"):getCourse()
        return {
            player = ctx:refOf(PlayerManager.player.id),
            ship = PlayerManager.ship and ctx:refOf(PlayerManager.ship.id),
            course = course and ctx:refOf(course.id),
        }
    end,
    load = function(data, ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        PlayerManager.player = ctx:entityOf(data.player)
        PlayerManager.ship = ctx:entityOf(data.ship)
        require("Modules.Player.Systems.PlayerDockingSystem"):setCourse(ctx:entityOf(data.course))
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

-- The player's finances (`PlayerFinancesSystem`): the book by category and its latest moves (their
-- parties by reference, dropped when not saved), the samples and the hourly net worth.
SaveGame.section {
    id = "player.finances",
    version = 1,
    optional = true,
    save = function(ctx)
        local Finances = require("Modules.Player.Systems.PlayerFinancesSystem")
        if not Finances.of then return nil end
        local Registry = require("Core.ECS.Registry")
        local moves = {}
        for _, move in ipairs(Finances:moves()) do
            moves[#moves + 1] = { at = move.at, category = move.category, amount = move.amount, item = move.item,
                quantity = move.quantity, party = Registry:alive(move.party) and ctx:refOf(move.party) or nil }
        end
        return { player = ctx:refOf(Finances.of), book = Finances.book, moves = moves, samples = Finances.samples,
            hourly = Finances.hourly }
    end,
    load = function(data, ctx)
        local id = ctx:idOf(data.player)
        if not id then return end
        for _, move in ipairs(data.moves) do move.party = ctx:idOf(move.party) end
        require("Modules.Player.Systems.PlayerFinancesSystem"):restore(id, data.book, data.moves, data.samples,
            data.hourly)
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

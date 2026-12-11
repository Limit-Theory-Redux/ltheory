local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local Player = require("Modules.Player.Components")

-- What the Player module saves: the player's contracts, who the player and the player's ship are,
-- and what the player owns in the systems they are not in (`FarAssets`). Rules: doc/script/savegame.md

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

SaveGame.section {
    id = "player",
    version = 1,
    save = function(ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        if not PlayerManager.player then return nil end
        return { player = ctx:refOf(PlayerManager.player.id), ship = PlayerManager.ship and ctx:refOf(PlayerManager.ship.id) }
    end,
    load = function(data, ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        PlayerManager.player = ctx:entityOf(data.player)
        PlayerManager.ship = ctx:entityOf(data.ship)
    end,
}

-- The records of the player's ships and stations in other systems: each as `EntitySerializer` wrote
-- it, so its sections migrate as a save's do when it comes back.
SaveGame.section {
    id = "player.farAssets",
    version = 1,
    optional = true,
    save = function()
        local FarAssets = require("Modules.Player.Managers.FarAssets")
        if not next(FarAssets.bySystem) then return nil end
        local systems = {}
        for system, record in pairs(FarAssets.bySystem) do
            systems[#systems + 1] = { system = system, record = record }
        end
        table.sort(systems, function(a, b) return a.system < b.system end)
        return { systems = systems }
    end,
    load = function(data)
        local FarAssets = require("Modules.Player.Managers.FarAssets")
        FarAssets:clear()
        for _, entry in ipairs(data.systems or {}) do FarAssets.bySystem[entry.system] = entry.record end
    end,
}

return true

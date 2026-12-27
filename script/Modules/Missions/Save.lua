local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Missions = require("Modules.Missions.Components")

-- What the Missions module saves: each mission (its bound roles by entity or key, its steps with
-- their state), the tracked mission, the keys each source has offered and the place the game's start
-- named. Rules:
-- doc/script/savegame.md

-- Bound roles and steps are plain data naming entities under `id`, or `entity` (a kept condition's), and
-- items under `item`.
local missionData = SaveTypes.plainWith({ "id", "entity" }, { "item" })

SaveSchema.component(Missions.Mission, {
    version = 1,
    create = function() return Missions.Mission({}) end,
    fields = {
        kind = "string", source = "string", keyId = "entityId", keyName = "string", seed = "number",
        bound = missionData, steps = missionData, current = "number", status = "string", causes = missionData,
        startedAt = "number", endedAt = "number", title = "string",
    },
    afterLoad = function(cmp)
        -- A mission of a kind, or with a step kind, this build does not register can't be run or
        -- dropped: it ends as closed.
        if cmp:isActive() and not require("Modules.Missions.Managers.MissionManager").runnable(cmp) then
            cmp.status, cmp.endedAt = "closed", require("Modules.Economy.Systems.MarketplaceSystem"):now()
            Log.Warn("[Missions] a loaded %s mission names a kind this build lacks; it is closed", tostring(cmp.kind))
        end
        require("Modules.Missions.Managers.MissionManager"):changed()
    end,
})

SaveGame.section {
    id = "missions",
    version = 1,
    optional = true,
    save = function(ctx)
        local MissionSources = require("Modules.Missions.Managers.MissionSources")
        local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
        local offered = {}
        for source, keys in pairs(MissionSources.offered) do
            for key in pairs(keys) do
                local id = tonumber(key:match("^#(%d+)$"))
                if not id then
                    offered[#offered + 1] = { source = source, name = key }
                elseif ctx:refOf(id) ~= nil then
                    offered[#offered + 1] = { source = source, ref = ctx:refOf(id) }
                end
            end
        end
        -- Sorted, so the same state saves the same bytes.
        table.sort(offered, function(a, b)
            return a.source .. tostring(a.name or a.ref) < b.source .. tostring(b.name or b.ref)
        end)
        local tracked = MissionSystem.trackedId
        return { tracked = tracked and ctx:refOf(tracked), offered = offered }
    end,
    load = function(data, ctx)
        local MissionSources = require("Modules.Missions.Managers.MissionSources")
        local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
        MissionSources.offered = {}
        for _, o in ipairs(data.offered or {}) do
            local id = o.ref ~= nil and ctx:idOf(o.ref) or nil
            local key = o.name or (id and ("#" .. id))
            if key then
                MissionSources.offered[o.source] = MissionSources.offered[o.source] or {}
                MissionSources.offered[o.source][key] = true
            end
        end
        MissionSystem.trackedId = data.tracked ~= nil and ctx:idOf(data.tracked) or nil
        require("Modules.Missions.Managers.MissionManager"):changed()
        MissionSystem:listen()
    end,
}

-- The place New Game's last screen named, until its mission is offered (then the mission has it).
SaveGame.section {
    id = "namedPlace",
    version = 1,
    optional = true,
    save = function()
        local remnant = require("Modules.Missions.Sources.NamedPlaceMissions").kept()
        return remnant and { remnant = remnant } or nil
    end,
    load = function(data) require("Modules.Missions.Sources.NamedPlaceMissions").restore(data.remnant) end,
}

return true

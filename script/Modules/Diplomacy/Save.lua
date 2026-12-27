local Registry = require("Core.ECS.Registry")
local SaveGame = require("Core.Save.SaveGame")

-- What the Diplomacy module saves: goods the player promised in a deal and has not brought yet, and which wars they
-- were told of. The agreements themselves are the history's (`history`).
-- Rules: doc/script/savegame.md

SaveGame.section {
    id = "diplomacy",
    version = 1,
    optional = true,
    save = function(ctx)
        local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
        local owed = {}
        for _, one in ipairs(Diplomacy.owed) do
            local project = Registry:alive(one.project) and ctx:refOf(one.project)
            if project then
                local kept = {}
                for k, v in pairs(one) do kept[k] = v end
                kept.project = project
                owed[#owed + 1] = kept
            end
        end
        return { owed = owed, knownWars = Diplomacy.knownWars }
    end,
    load = function(data, ctx)
        local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
        Diplomacy.clear()
        for _, one in ipairs(data.owed or {}) do
            one.project = ctx:idOf(one.project)
            if one.project then Diplomacy.owed[#Diplomacy.owed + 1] = one end
        end
        Diplomacy.knownWars = data.knownWars or {}
    end,
}

return true

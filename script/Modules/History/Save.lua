local SaveGame = require("Core.Save.SaveGame")
local SaveSchema = require("Core.Save.SaveSchema")
local SaveTypes = require("Core.Save.SaveTypes")
local Components = require("Modules.History.Components")

-- What the History module saves: the universe's history as it stood when the game began (the
-- civilization model, `Shared/History/CivModel`) and what the game's star system took from it, so
-- a loaded game tells the same past without running thousands of years again. The model is plain
-- data but for its generator (saved by state), its factions' naming cultures (classes, restored)
-- and its indexes (rebuilt); and what is named for a legend of it.
-- The processes are made again; a timelapse's frames are not kept.
-- Rules: doc/script/savegame.md

SaveSchema.component(Components.NamedFor, {
    version = 1,
    create = function() return Components.NamedFor() end,
    fields = { legend = "number" },
})

local MODEL_FIELDS = {
    "year", "systems", "factions", "relations", "activeWars", "events", "figures", "remnants", "legends", "fights",
    "nextFactionId", "maxHolders", "settleDifficulty", "version", "market", "player", "streamSeed", "galaxy",
    "homeFleets", "accords", "truces", "ways", "wayVersion", "spread", "naming",
}

SaveGame.section {
    id = "history",
    version = 1,
    order = -90,
    save = function()
        local last = require("Modules.History.Managers.Genesis").last
        if not last or not last.model then return nil end
        local model = last.model
        local data = { rng = ffi.string(model.rng:getState()) }
        for _, k in ipairs(MODEL_FIELDS) do data[k] = model[k] end
        local taken = nil
        if last.taken then
            local t = last.taken
            local factions = {}
            for i, entry in ipairs(t.factions) do
                factions[i] = { faction = entry.faction.id, stations = entry.stations, haulers = entry.haulers,
                    miners = entry.miners, fighters = entry.fighters, bigShips = entry.bigShips,
                    warships = entry.warships, heldStations = entry.heldStations, heldFleet = entry.heldFleet,
                    away = entry.away }
            end
            taken = { shipsPerShip = t.shipsPerShip,
                system = t.system.id, faction = t.faction and t.faction.id, factions = factions, settled = t.settled,
                scale = t.scale, relations = t.relations, factionSystems = t.factionSystems }
        end
        return { years = last.years, seconds = last.seconds, model = data, taken = taken }
    end,
    load = function(data, ctx)
        local History = require("Shared.History")
        local NameCulture = require("Shared.History.NameCulture")
        local saved = data.model or {}
        local model = History.standard({ seed = 1, settleDifficulty = saved.settleDifficulty })
        for _, k in ipairs(MODEL_FIELDS) do
            if saved[k] ~= nil then model[k] = saved[k] end
        end
        model.naming = saved.naming
        if not (saved.rng and model.rng:setState(saved.rng)) then ctx:warn("history: bad generator state") end
        for _, faction in pairs(model.factions) do
            if rawtype(faction.culture) == "table" then setmetatable(faction.culture, NameCulture) end
        end
        model.remnantIndex, model.remnantsAt = {}, {}
        for _, r in ipairs(model.remnants) do
            model.remnantIndex[r.kind .. ":" .. r.system .. ":" .. r.faction .. ":" .. (r.cause or 0)] = r
            model.remnantsAt[r.system] = model.remnantsAt[r.system] or {}
            table.insert(model.remnantsAt[r.system], r)
        end
        model.cache = {}
        -- A model saved before colonies gets them as settling would have given them.
        model:ensureColonies()
        -- And one saved before legends the ones its history left.
        History.Legends.ensure(model)

        local taken = nil
        local t = data.taken
        if t then
            local factions = {}
            for i, entry in ipairs(t.factions or {}) do
                factions[i] = { faction = model.factions[entry.faction], stations = entry.stations, haulers = entry.haulers,
                    miners = entry.miners, fighters = entry.fighters, bigShips = entry.bigShips,
                    warships = entry.warships, heldStations = entry.heldStations, heldFleet = entry.heldFleet,
                    away = entry.away }
            end
            taken = { shipsPerShip = t.shipsPerShip,
                system = model.systems[t.system], faction = t.faction and model.factions[t.faction],
                factions = factions, settled = t.settled, scale = t.scale, relations = t.relations,
                factionSystems = t.factionSystems }
        end
        -- One saved before home fleets gets them now: in the system it was saved in once the player has left it.
        model:process("homefleet"):begin(model, t and t.system)
        require("Modules.History.Managers.Genesis").last = { years = data.years, seconds = data.seconds,
            events = model.events, model = model, taken = taken }
    end,
}

-- What the player did since the history was last written to, and the fight they are in.
SaveGame.section {
    id = "history.deeds",
    version = 1,
    optional = true,
    save = function(ctx)
        local entity = SaveTypes.resolve("entityId")
        return require("Modules.History.Managers.PlayerDeeds"):data(function(id) return entity.save(id, ctx) end,
            SaveTypes.itemKey)
    end,
    load = function(data, ctx)
        local entity = SaveTypes.resolve("entityId")
        require("Modules.History.Managers.PlayerDeeds"):load(data, function(saved) return entity.load(saved, ctx) end,
            function(key) return SaveTypes.itemId(key, ctx) end)
    end,
}

return true

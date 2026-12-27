local NameComponent = require("Modules.Core.Components.NameComponent")

-- Design: doc/script/spawning.md ("Names")

---What the spawner calls its stations and civilian ships: a word in their people's tongue (`NameCulture`) and
---their kind, "Shodau Refinery" and "Hauler Veshka", so a name always tells what the thing is. The people are
---those of the owner's realm; whoever has no realm in the history (an independent, marauders, the player) is
---called as people of the system are: by its holder's tongue, or one of the system's own.
---
---The word comes from the system and the thing's number ("Refinery 1") alone, so a system names the same things
---the same way each time it is made, and no draw of the spawner's own is used up. No word is given twice while
---a system lasts. The number stays the thing's first name (`NameComponent:getFirstName`), by which saves key it.
---
---Without a history nobody has a tongue: the number is the name.
---@class SpawnNames
local SpawnNames = {}

-- Draws of a word before a taken one is lengthened.
local TRIES = 24

---The history's model and its system the scene is.
---@return CivModel|nil model, integer|nil systemId
local function history()
    local last = require("Modules.History").Genesis.last
    if not last or not last.model then return nil, nil end
    local taken = last.taken and last.taken.system
    return last.model, taken and taken.id
end

---@param seed string
---@return RNG
local function rngOf(seed) return RNG.Create(Hash.FNVStr64(seed)) end

---The naming rules of an owner's people, or of the system's.
---@param spawner SpawnerSystem
---@param owner Entity|nil
---@return NameCulture|nil culture, integer|nil systemId
function SpawnNames.cultureFor(spawner, owner)
    local model, systemId = history()
    if not model or not systemId then return nil, nil end
    local entry = owner and spawner:factionEntryOf(owner)
    local realm = entry and entry.history and model.factions[entry.history]
    local system = model.systems[systemId]
    realm = realm or system and system.owner and model.factions[system.owner]
    if realm and realm.culture then return realm.culture, systemId end
    local NameCulture = require("Shared.History.NameCulture")
    return NameCulture(rngOf("tongue/" .. systemId)), systemId
end

---The words that name something in the scene already: every word of every name but its kind and number.
---@param spawner SpawnerSystem
---@return table<string, boolean>
local function takenBy(spawner)
    if spawner.namesTaken then return spawner.namesTaken end
    local taken = {}
    for _, list in ipairs({ spawner.stations, spawner.sites, spawner.agents }) do
        for _, entry in ipairs(list) do
            for word in (entry.name or ""):gmatch("%a+") do taken[word:lower()] = true end
        end
    end
    spawner.namesTaken = taken
    return taken
end

---A word for the thing numbered `numbered` that names nothing else here; nil without a history.
---@param spawner SpawnerSystem
---@param numbered string "Refinery 1"
---@param owner Entity|nil
---@return string|nil
function SpawnNames.wordFor(spawner, numbered, owner)
    local culture, systemId = SpawnNames.cultureFor(spawner, owner)
    if not culture then return nil end
    local taken = takenBy(spawner)
    local rng = rngOf(systemId .. "/" .. numbered)
    local word
    for try = 1, TRIES do
        word = culture:word(rng, try > TRIES / 2 and 3 or 2)
        if not taken[word:lower()] then break end
    end
    taken[word:lower()] = true
    return word
end

---@param spawner SpawnerSystem
---@param numbered string
---@param kindName string "Refinery"
---@param owner Entity|nil
---@return string
function SpawnNames.station(spawner, numbered, kindName, owner)
    local word = SpawnNames.wordFor(spawner, numbered, owner)
    return word and word .. " " .. kindName or numbered
end

---@param spawner SpawnerSystem
---@param numbered string
---@param kindName string "Hauler"
---@param owner Entity|nil
---@return string
function SpawnNames.ship(spawner, numbered, kindName, owner)
    local word = SpawnNames.wordFor(spawner, numbered, owner)
    return word and kindName .. " " .. word or numbered
end

---Names an entity, keeping its number as its first name.
---@param entity Entity
---@param numbered string
---@param name string
function SpawnNames.give(entity, numbered, name)
    local cmp = entity:get(NameComponent)
    cmp:setName(numbered)
    if name ~= numbered then cmp:rename(name) end
end

return SpawnNames

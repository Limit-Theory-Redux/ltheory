local NameComponent = require("Modules.Core.Components.NameComponent")

-- Design: doc/script/spawning.md ("Names")

---What the spawner calls its stations and ships (`NameCulture`): a name as their people give them and their kind,
---"Cold Harbour Refinery" and "Hauler Patient Heron", so a name always tells what the thing is. The people are those
---of the owner's realm; whoever has no realm in the history (an independent, marauders, the player) is called as
---people of the system are: by its holder's tongue, or one of the system's own. Of the warships the large ones have
---names; the others, that fly in groups, go by their number.
---
---The name comes from the system and the thing's number ("Refinery 1") alone, so a system names the same things
---the same way each time it is made, and no draw of the spawner's own is used up. No name is given twice while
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
    return NameCulture(rngOf("tongue/" .. systemId), nil, model.naming == nil), systemId
end

---What names something in the scene already: every whole name, and every word of one.
---@param spawner SpawnerSystem
---@return table<string, boolean>
local function takenBy(spawner)
    if spawner.namesTaken then return spawner.namesTaken end
    local taken = {}
    for _, list in ipairs({ spawner.stations, spawner.sites, spawner.agents }) do
        for _, entry in ipairs(list) do
            local name = (entry.name or ""):lower()
            taken[name] = true
            for word in name:gmatch("%a+") do taken[word] = true end
        end
    end
    spawner.namesTaken = taken
    return taken
end

---A name for the thing numbered `numbered` that names nothing else here; nil without a history.
---@param spawner SpawnerSystem
---@param numbered string "Refinery 1"
---@param owner Entity|nil
---@param whole string The thing's name, %s its own ("%s Refinery")
---@param make fun(culture: NameCulture, rng: RNG, taken: fun(name: string): boolean): string|nil
---@return string|nil whole
local function nameFor(spawner, numbered, owner, whole, make)
    local culture, systemId = SpawnNames.cultureFor(spawner, owner)
    if not culture then return nil end
    local taken = takenBy(spawner)
    local rng = rngOf(systemId .. "/" .. numbered)
    local own
    if culture.tongue then
        -- One word may name one thing alone; of longer names each may share its words with others.
        own = make(culture, rng, function(name)
            return taken[whole:format(name):lower()] or not name:find(" ", 1, true) and taken[name:lower()] or false
        end)
    end
    if not own then
        for try = 1, TRIES do
            own = culture:word(rng, try > TRIES / 2 and 3 or 2)
            if not taken[own:lower()] then break end
        end
    end
    local name = whole:format(own)
    taken[own:lower()], taken[name:lower()] = true, true
    return name
end

---A kind's name as it is read: "Bulk Freighter".
---@param kindName string
---@return string
local function spaced(kindName) return (kindName:gsub("(%l)(%u)", "%1 %2")) end

---@param spawner SpawnerSystem
---@param numbered string
---@param kindName string "Refinery"
---@param owner Entity|nil
---@return string
function SpawnNames.station(spawner, numbered, kindName, owner)
    return nameFor(spawner, numbered, owner, "%s " .. kindName, function(culture, rng, taken)
        return culture:stationName(rng, taken)
    end) or numbered
end

---@param spawner SpawnerSystem
---@param numbered string
---@param kindName string "Hauler"
---@param owner Entity|nil
---@param isWarship boolean|nil
---@return string
function SpawnNames.ship(spawner, numbered, kindName, owner, isWarship)
    return nameFor(spawner, numbered, owner, spaced(kindName) .. " %s", function(culture, rng, taken)
        return culture:shipName(rng, kindName, isWarship or false, taken)
    end) or numbered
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

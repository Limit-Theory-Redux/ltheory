local Registry = require("Core.ECS.Registry")
local SaveKeys = require("Core.Save.SaveKeys")
local CelestialComponents = require("Modules.CelestialObjects.Components")

-- Design: doc/script/economy.md (Finding rocks)

-- The numbers `idOf` gives start below this, clear of the ore fields' search places (`Prospecting.searchPlaces`).
local FIRST_ID = -1000000

---What is known of the rocks that hold ore, and by whom: the player, and each faction (its captains
---share what they find). A rock is known by its key, which is the same after a load and on a revisit of
---its system: an ore field's rock by its save key ("ore:1:5"), a belt's or ring's by its field's key
---and its index in it ("rock:g12:803"), whether it is an entity at the time or not.
---
---A record says what was learned and when, not what is true now: others mine there, and ore grows back.
---It rises from a pulse's signal (the likely ore and how strong it is) to a close scan's reading (the
---ore, its units, its veins), and a new reading replaces an old one.
---
---The player's records are kept per star system, and the player's own ships share them both ways. A
---faction's are the live system's alone, at most `Config.game.mining.prospect.factionRocks`; the ships of
---no faction share theirs as if they were one (`Independents`).
---@class RockKnowledge
local RockKnowledge = Class("RockKnowledge", function(self)
    self:clear()
end)

---@class RockRecord
---@field level integer A `RockKnowledge.Level`
---@field itemId integer Its ore: the likely one from a signal, the true one once scanned
---@field bars integer How strong its signal is, 1..3
---@field radiusM number How large it is (metres)
---@field units integer|nil What it held when it was scanned
---@field veins integer|nil How many veins it has, once scanned
---@field at number Simulated seconds of the last reading

---@enum RockKnowledgeLevel
RockKnowledge.Level = { Unknown = 0, Signal = 1, Scanned = 2 }

-- The player, as a knower, and the ships of no faction; a faction is its entity id.
RockKnowledge.Player = "player"
RockKnowledge.Independents = 0

---@alias RockKnower "player"|integer

---Forgets everything (the game ended).
function RockKnowledge:clear()
    ---@type table<integer, table<string, RockRecord>> By system, then by the rock's key
    self.player = {}
    ---@type table<integer, table<string, RockRecord>> By faction, then by the rock's key
    self.factions = {}
    ---@type table<RockKnower, boolean> The factions given what living here taught them (`Prospecting.knownTo`)
    self.started = {}
    ---@type table<RockKnower, table<integer, number>> By knower, when it last looked for ore from a search place
    self.searched = {}
    -- Bumped whenever a record changes: a reader can tell whether to look again.
    self.version = 0
    self:clearIds()
end

---Forgets the numbers given to keys (`idOf`): they are the live system's.
function RockKnowledge:clearIds()
    ---@type table<string, integer>
    self.ids = {}
    ---@type table<integer, string>
    self.keys = {}
    self.lastId = FIRST_ID
end

---The number a rock that is no entity goes by where only numbers do (the captains' snapshot, their claims):
---below 0, the same for its key as long as the system lives.
---@param key string
---@return integer
function RockKnowledge:idOf(key)
    local id = self.ids[key]
    if not id then
        id = self.lastId - 1
        self.lastId = id
        self.ids[key], self.keys[id] = id, key
    end
    return id
end

---The key `idOf` gave a number to; nil for any other number.
---@param id integer
---@return string|nil
function RockKnowledge:keyOfId(id)
    return self.keys[id]
end

---Lets go of the live system as the player leaves it: its factions go with it.
function RockKnowledge:leaveSystem()
    self.factions, self.started, self.searched = {}, {}, {}
    self:clearIds()
    self.version = self.version + 1
end

---The key of a rock's entity.
---@param rock Entity
---@return string
function RockKnowledge.keyOf(rock)
    local fieldRock = rock:get(CelestialComponents.FieldRock)
    if fieldRock then return RockKnowledge.fieldRockKey(fieldRock:getField(), fieldRock:getIndex()) end
    return SaveKeys.keyOf(rock.id) or ("id:" .. tostring(rock.id))
end

---The key of a belt's or ring's rock.
---@param field Entity
---@param index integer
---@return string
function RockKnowledge.fieldRockKey(field, index)
    return string.format("rock:%s:%d", SaveKeys.keyOf(field.id) or tostring(field.id), index)
end

---The belt or ring and the index a belt's or ring's rock key names (`fieldRockKey`); nil for another key,
---or a field that is not in the live system.
---@param key string
---@return Entity|nil field, integer|nil index
function RockKnowledge.fieldRockOf(key)
    local fieldKey, index = key:match("^rock:(.+):(%d+)$")
    if not fieldKey then return nil, nil end
    local field = Registry:alive(SaveKeys.idOf(fieldKey) or tonumber(fieldKey))
    if not field or not field:get(CelestialComponents.AsteroidBeltData) then return nil, nil end
    return field, tonumber(index)
end

---The live system's galaxy id; 0 for a scene that is not part of a galaxy.
---@return integer
local function here()
    return require("Modules.Discovery.Managers.Atlas").here or 0
end

---What a knower knows of the live system's rocks, by their keys: not to be changed.
---@param knower RockKnower
---@return table<string, RockRecord>
function RockKnowledge:all(knower)
    local store, id = self.factions, knower
    if knower == RockKnowledge.Player then store, id = self.player, here() end
    if not store[id] then store[id] = {} end
    return store[id]
end

---@param knower RockKnower
---@param key string
---@return RockRecord|nil
function RockKnowledge:recordOf(knower, key)
    return self:all(knower)[key]
end

---@param knower RockKnower
---@param key string
---@return integer level A `RockKnowledge.Level`
function RockKnowledge:levelOf(knower, key)
    local record = self:all(knower)[key]
    return record and record.level or RockKnowledge.Level.Unknown
end

---What a record is worth keeping for: the units it held, or for a signal about what its bars stand for.
local function worth(record)
    return record.units or record.bars
end

-- The bars of a big rock: one worth a large ship's while.
local BIG_BARS = 3

---Drops the least of a faction's records while it has more than it keeps. Big rocks and small ones have half
---the room each, so that the big ones, which only large ships can use up, don't push out what a small ship
---lives from; one half may use what the other leaves free. Ties go by the key, so the same finds leave the
---same records.
---@param records table<string, RockRecord>
local function trim(records)
    local most = Config.game.mining.prospect.factionRocks
    local big, small = 0, 0
    for _, record in pairs(records) do
        if record.bars >= BIG_BARS then big = big + 1 else small = small + 1 end
    end
    while big + small > most do
        local dropBig = big > math.floor(most / 2)
        local least, leastKey
        for key, record in pairs(records) do
            if (record.bars >= BIG_BARS) == dropBig and (not least or record.level < least.level
                or (record.level == least.level and (worth(record) < worth(least)
                    or (worth(record) == worth(least) and key > leastKey)))) then
                least, leastKey = record, key
            end
        end
        records[leastKey] = nil
        if dropBig then big = big - 1 else small = small - 1 end
    end
end

---Takes a reading of a rock. A signal never replaces a scan; else the new reading replaces the old one.
---@param knower RockKnower
---@param key string
---@param reading RockRecord Kept as it is
---@return boolean rose The rock is better known than before
function RockKnowledge:learn(knower, key, reading)
    local records = self:all(knower)
    local old = records[key]
    if old and old.level > reading.level then return false end
    records[key] = reading
    self.version = self.version + 1
    if not old and knower ~= RockKnowledge.Player then trim(records) end
    return not old or reading.level > old.level
end

---Forgets a rock (it is gone).
---@param knower RockKnower
---@param key string
function RockKnowledge:forget(knower, key)
    local records = self:all(knower)
    if records[key] then
        records[key] = nil
        self.version = self.version + 1
    end
end

return RockKnowledge()

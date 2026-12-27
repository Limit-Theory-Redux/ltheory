local WorldEvents = require("Shared.Helpers.WorldEvents")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

local Level = DiscoveryDefs.Level

-- Design: doc/script/discovery.md

---What the player knows of the world: a record per lasting thing the player has found (a body,
---station, zone or signal of the live system by its entity id, an ore field by its index, a galaxy
---system by its id, a legend of the history whose story they heard by its id), with its level, when and
---how it was learned and whether the player found it first. Ships are not kept: they are
---contacts that come and go. One table per key space, so a lookup is one index; none of it grows with the ship count.
---
---The live system's records of its lasting things are its `Atlas` entry's too, by keys a revisit
---gives them again: what was learned of a system outlives its entity ids.
---
---With discovery off (`mode` "everything", the default until a game begins it) every thing reads as
---mapped and nothing is recorded. A level that rises reports `Discovered`.
---@class Knowledge
local Knowledge = Class("Knowledge", function(self)
    self:clear()
end)

---@alias KnowledgeSpace "entity"|"field"|"system"|"legend"

---@class KnowledgeRecord
---@field level integer A `DiscoveryDefs.Level`
---@field what string What it is: "star", "planet", "moon", "station", "zone", "signal", "field", "system" or "legend"
---@field at number Simulated seconds it reached its level
---@field how string "start", "passive", "scan", "resolve", "survey", "docked", "bought", "told" or "examined"
---@field first boolean|nil The player found it before anyone else knew of it
---@field start boolean|nil Known when the game began: never a first discovery
---@field sold integer|nil The level whose data was sold
---@field fuzz { x: number, y: number, z: number, r: number }|nil While detected: an offset from its place and the uncertainty's radius

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---Forgets everything and turns discovery off (the game ended, or before a game begins it).
function Knowledge:clear()
    ---@type string A `DiscoveryDefs.StartKnowledge` id
    self.mode = "everything"
    ---@type table<KnowledgeSpace, table<integer, KnowledgeRecord>>
    self.records = { entity = {}, field = {}, system = {}, legend = {} }
    require("Modules.Discovery.Managers.Atlas"):clear()
    ---@type { at: number, counts: table<string, integer> }|nil What the last system scan counted
    self.scan = nil
    -- Whether the signals of the live system were placed (`Signals:place`); a save keeps it.
    self.signalsPlaced = false
    -- The ore field the game's first find lies near, and its system (`SignalSystem:chooseFirstFind`); a save keeps it.
    ---@type { system: integer|nil, field: integer }|nil
    self.firstFind = nil
    -- Whether a save's knowledge was loaded into this game (it is not begun then).
    self.loaded = false
    -- Bumped whenever a record changes: a reader can tell whether to look again.
    self.version = 0
end

---Whether discovery is on: things are hidden until found.
---@return boolean
function Knowledge:enabled()
    return self.mode ~= "everything"
end

---Begins a game's knowledge in `mode`: discovery off for "everything", else what the player knows at
---the start (`DiscoveryDefs.StartKnowledge`) from `home`.
---@param mode string
---@param home { star: Entity|nil, planet: Entity|nil, stations: Entity[], bodies: Entity[], allStations: Entity[], system: integer|nil, charted: integer[] }|nil
function Knowledge:begin(mode, home)
    self:clear()
    self.mode = mode or "everything"
    if not self:enabled() or not home then return end
    local function knowAs(entity, what)
        if entity then self:learn("entity", entity.id, Level.Surveyed, "start", what) end
    end
    knowAs(home.star, "star")
    knowAs(home.planet, "planet")
    for _, station in ipairs(home.stations or {}) do knowAs(station, "station") end
    if self.mode == "system" or self.mode == "charted" then
        for _, body in ipairs(home.bodies or {}) do knowAs(body.entity, body.what) end
        for _, station in ipairs(home.allStations or {}) do knowAs(station, "station") end
    end
    if home.system then self:learn("system", home.system, Level.Located, "start", "system") end
    if self.mode == "charted" then
        for _, id in ipairs(home.charted or {}) do self:learn("system", id, Level.Located, "start", "system") end
    end
end

---The record of a thing, or nil when it is unknown (or discovery is off).
---@param space KnowledgeSpace
---@param key integer
---@return KnowledgeRecord|nil
function Knowledge:recordOf(space, key)
    local records = self.records[space]
    return records and records[key] or nil
end

---How well a thing is known: `Level.Mapped` with discovery off.
---@param space KnowledgeSpace
---@param key integer|nil
---@return integer
function Knowledge:levelOf(space, key)
    if not self:enabled() then return Level.Mapped end
    local record = key ~= nil and self.records[space][key]
    return record and record.level or Level.Unknown
end

---@param entity Entity|nil
---@return integer
function Knowledge:entityLevel(entity)
    return self:levelOf("entity", entity and entity.id)
end

---Whether a thing is known at `level` or better.
---@param space KnowledgeSpace
---@param key integer|nil
---@param level integer|string A level or its name
---@return boolean
function Knowledge:knows(space, key, level)
    return self:levelOf(space, key) >= (DiscoveryDefs.levelOf(level) or Level.Detected)
end

---Raises what is known of a thing to `level` (never lowers it). Returns whether it rose; a rise
---reports `Discovered`.
---@param space KnowledgeSpace
---@param key integer
---@param level integer
---@param how string
---@param what string What it is (kept with its first record)
---@param extra { fuzz: table|nil, first: boolean|nil, entity: Entity|nil }|nil
---@return boolean
function Knowledge:learn(space, key, level, how, what, extra)
    if not self:enabled() or key == nil then return false end
    local records = self.records[space]
    local record = records[key]
    if record and record.level >= level then
        -- A detection again narrows what is known of its place.
        if record.level == Level.Detected and extra and extra.fuzz and extra.fuzz.r < record.fuzz.r then
            record.fuzz = extra.fuzz
            self.version = self.version + 1
        end
        return false
    end
    if not record then
        record = { what = what or "thing", level = Level.Unknown }
        records[key] = record
        require("Modules.Discovery.Managers.Atlas"):adopt(space, key, record)
    end
    record.level, record.at, record.how = level, now(), how
    record.fuzz = level == Level.Detected and extra and extra.fuzz or nil
    if how == "start" then record.start = true end
    if extra and extra.first and not record.start then record.first = true end
    self.version = self.version + 1
    if WorldEvents:heard("Discovered") then
        WorldEvents:report("Discovered", {
            space = space, key = key, entity = extra and extra.entity or (space == "entity" and require("Core.ECS.Entity")(key) or nil),
            what = record.what, level = level, how = how, first = record.first == true,
        })
    end
    return true
end

---Lets go of the live system as the player leaves it: its things' records by entity id and its ore
---fields' by index (the atlas keeps them, by keys a revisit gives them again), its last scan, and
---that its signals were placed. The galaxy's systems and the legends stay known.
function Knowledge:leaveSystem()
    require("Modules.Discovery.Managers.Atlas"):leave()
    self.records.entity = {}
    self.records.field = {}
    self.scan = nil
    self.signalsPlaced = false
    self.version = self.version + 1
end

---Forgets a thing (a transient signal that ended).
---@param space KnowledgeSpace
---@param key integer
function Knowledge:forget(space, key)
    if self.records[space][key] then
        self.records[space][key] = nil
        self.version = self.version + 1
    end
end

---Every record of a space, as (key, record) pairs.
---@param space KnowledgeSpace
---@return table<integer, KnowledgeRecord>
function Knowledge:all(space)
    return self.records[space]
end

---Notes the system scan's counts of the live system's things, by what they are.
---@param counts table<string, integer>
function Knowledge:noteScan(counts)
    self.scan = { at = now(), counts = counts }
    self.version = self.version + 1
end

return Knowledge()

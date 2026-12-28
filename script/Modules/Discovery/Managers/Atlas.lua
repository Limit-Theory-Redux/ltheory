local Registry = require("Core.ECS.Registry")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

local Level = DiscoveryDefs.Level

-- Design: doc/script/discovery.md (The atlas)

---The player's exploration atlas: what they know of each galaxy system, kept across visits. Entity
---ids are made anew each time a system is built, so the atlas keys a system's lasting things by keys
---its generation gives them again:
--- - a body by its kind and the order it was made in ("planet#3");
--- - a station by its kind and its generation seed ("station:Trade:12345"; a den by its kind alone);
--- - a lasting signal by its key ("signal#cache:1", `SignalComponent.key`);
--- - an ore field by its index ("field#1");
--- - a generated zone by the order it was made in ("zone#1").
---
---While a system is live its records are the same tables `Knowledge` keeps by entity id: what is
---learned there is in the atlas as it is learned. Entering a system lays its atlas records over the
---new entities (`enter`); leaving it only lets go of the entity ids (`leave`).
---
---Per system it also keeps the visits, whether the system scan ran there, whether the player owns a
---star chart of it, the keys of the things it holds (as last seen there) and the signals examined in
---it, so a revisit does not pay them again. From these: the system's exploration state and progress
---(`stateOf`, `progressOf`).
---@class Atlas
local Atlas = Class("Atlas", function(self)
    self:clear()
end)

---@class AtlasSystem
---@field visits integer How many times the player entered it
---@field firstAt number|nil Simulated seconds of the first visit
---@field lastAt number|nil And of the last
---@field scanned boolean The system scan ran there
---@field charted boolean The player owns a star chart of it
---@field chartHow string|nil How the chart was had ("bought", "found")
---@field keys string[] The keys of its lasting things, as last seen there (sorted)
---@field things table<string, KnowledgeRecord> What is known of them, by key
---@field examined table<string|integer, boolean> The signals examined there, by key
---@field seen SeenSystem|nil The system as the player last left it (`SystemMemory`)
---@field leads table<integer, integer> The legends whose places there a trail told of and the player has yet
---to examine: by legend id, the system it was told in

---@alias AtlasState "unvisited"|"visited"|"scanned"|"surveyed"

-- What a thing at a level counts for in a system's progress: located half, surveyed whole.
local CREDIT = { [Level.Unknown] = 0, [Level.Detected] = 0, [Level.Located] = 0.5, [Level.Surveyed] = 1, [Level.Mapped] = 1 }

-- The things counted in a system's progress (zones are kept, not counted).
local COUNTED = { star = true, planet = true, moon = true, station = true, signal = true, field = true }

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

local function knowledge()
    return require("Modules.Discovery.Managers.Knowledge")
end

---Forgets every system (a game ended or another begins).
function Atlas:clear()
    ---@type table<integer, AtlasSystem>
    self.systems = {}
    ---@type integer|nil The live system's galaxy id
    self.here = nil
    ---@type table<integer, string> The live system's things' keys, by entity id (bodies, stations, zones)
    self.liveKeys = {}
    -- Bumped whenever what the atlas says of a system may have changed.
    self.version = 0
    self.cache = {}
end

---A system's atlas entry, made when `create` asks.
---@param id integer
---@param create boolean|nil
---@return AtlasSystem|nil
function Atlas:systemOf(id, create)
    if id == nil then return nil end
    local s = self.systems[id]
    if not s and create then
        s = { visits = 0, scanned = false, charted = false, keys = {}, things = {}, examined = {}, sites = {},
            leads = {} }
        self.systems[id] = s
    end
    return s
end

-- Keys ------------------------------------------------------------------------------------------------

local BODY_KINDS = { "star", "planet", "moon" }

---The keys of the live system's bodies, stations, generated zones and big sight, by entity id.
---@return table<integer, string>
local function liveKeysOf()
    local Celestial = require("Modules.CelestialObjects.Components")
    local keys = {}
    local markers = { star = Celestial.Star, planet = Celestial.Planet, moon = Celestial.Moon }
    for _, what in ipairs(BODY_KINDS) do
        local ids = {}
        for entity in Registry:view(markers[what]) do ids[#ids + 1] = entity.id end
        table.sort(ids)
        for i, id in ipairs(ids) do keys[id] = what .. "#" .. i end
    end
    -- A station by its kind and seed: the plan the system is built from gives it both again.
    local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
    for _, entry in ipairs(SpawnerSystem.stations or {}) do
        local seed = entry.handle and entry.handle.seed
        if entry.entity and entry.kind then
            -- A den's seed is its boss's id, made anew each visit; a system has one den.
            if entry.kind == "Den" then
                keys[entry.entity.id] = "station:Den"
            elseif seed then
                keys[entry.entity.id] = string.format("station:%s:%d", entry.kind, seed)
            end
        end
    end
    local Constructs = require("Modules.Constructs.Components")
    local Construction = require("Modules.Construction.Components")
    local others = {}
    for entity in Registry:view(Constructs.SpaceStation) do
        -- (A building depot is gone once its site is built.)
        if not keys[entity.id] and not entity:get(Construction.Depot) then others[#others + 1] = entity.id end
    end
    table.sort(others)
    for i, id in ipairs(others) do keys[id] = "station#" .. i end
    -- A zone the generation made (a storm is not: it comes and goes).
    local SaveKeys = require("Core.Save.SaveKeys")
    local zones = {}
    for zone in Registry:view(require("Modules.Spatial.Components").Zone) do
        if SaveKeys.keyOf(zone.id) then zones[#zones + 1] = zone.id end
    end
    table.sort(zones)
    for i, id in ipairs(zones) do keys[id] = "zone#" .. i end
    -- A system has one big sight at most.
    for entity in Registry:view(require("Modules.Sights.Components").Sight) do keys[entity.id] = "sight" end
    return keys
end

---The key of a live thing in its system's atlas, or nil for one not kept (a transient signal, a ship).
---@param space KnowledgeSpace
---@param key integer An entity id or a field index
---@return string|nil
function Atlas:keyOf(space, key)
    if space == "field" then return "field#" .. key end
    if space ~= "entity" then return nil end
    local k = self.liveKeys[key]
    if k then return k end
    local entity = require("Core.ECS.Entity")(key)
    local signal = Registry:hasEntity(entity) and entity:get(require("Modules.Discovery.Components").Signal)
    local named = signal and (signal.key or signal.place)
    return named and ("signal#" .. named) or nil
end

---What a key names: "planet", "station", "signal", ...
---@param key string
---@return string
function Atlas.whatOf(key)
    return key:match("^(%a+)")
end

-- Entering and leaving --------------------------------------------------------------------------------

---Takes up the live system `id`: notes the visit (unless a save brought the player back into it),
---keys its things, lays what the atlas knows of them over their new entities and takes into the atlas
---what `Knowledge` already holds of them (a game's start knowledge, an older save's records). A star
---chart of it teaches its bodies and stations.
---@param id integer|nil
---@param things DiscoveryThing[] The live system's things (`DiscoveryThings.list`)
---@param visit boolean Whether the player arrived (a game's start, a jump), not loaded
function Atlas:enter(id, things, visit)
    self.here = id
    self.liveKeys = liveKeysOf()
    local s = self:systemOf(id, true)
    if not s then return end
    if visit or s.visits == 0 then
        s.visits = s.visits + 1
        s.firstAt = s.firstAt or now()
        s.lastAt = now()
    end
    local K = knowledge()
    local keys = {}
    for _, thing in ipairs(things) do
        local key = self:keyOf(thing.space, thing.key)
        if key then
            if COUNTED[thing.what] then keys[#keys + 1] = key end
            local live = K.records[thing.space][thing.key]
            local kept = s.things[key]
            if kept and live and live ~= kept then
                -- Both: the better known wins, and the atlas's table stays the one.
                if live.level > kept.level then
                    for field, value in pairs(live) do kept[field] = value end
                end
            elseif live and not kept then
                s.things[key] = live
                kept = live
            end
            if kept then K.records[thing.space][thing.key] = kept end
        end
    end
    table.sort(keys)
    s.keys = keys
    if s.charted then self:applyChart(things) end
    self:touch()
end

---Lets go of the live system as the player leaves it: its records stay in the atlas, by key.
function Atlas:leave()
    self.here = nil
    self.liveKeys = {}
    self:touch()
end

---Takes a record `Knowledge` just made of a live thing into the live system's atlas.
---@param space KnowledgeSpace
---@param key integer
---@param record KnowledgeRecord
function Atlas:adopt(space, key, record)
    local s = self.here and self.systems[self.here]
    if not s then return end
    local k = self:keyOf(space, key)
    if k then
        s.things[k] = record
        self:touch()
    end
end

---Notes that what the atlas says may have changed.
function Atlas:touch()
    self.version = self.version + 1
end

-- Scans, signals and charts ---------------------------------------------------------------------------

---Notes the system scan ran in the live system.
function Atlas:noteScanned()
    local s = self:systemOf(self.here, true)
    if s and not s.scanned then
        s.scanned = true
        self:touch()
    end
end

---Notes that the signal `key` of system `id` was examined: what it holds is given once.
---@param id integer|nil
---@param key string|integer|nil `SignalComponent.key`, or the placement index of one without
function Atlas:noteExamined(id, key)
    local s = key and self:systemOf(id, true)
    if s then s.examined[key] = true end
end

---The record of the site of the signal `key` of system `id` (`SiteSystem`): what is left of each of its
---pieces, by their index (`gone`; `scrap` and `left`, each cargo slot's units, of one salvaged from).
---Made when `create` asks.
---@param id integer|nil
---@param key string|integer|nil
---@param create boolean|nil
---@return { pieces: table<integer, { gone: boolean|nil, scrap: integer|nil, left: integer[]|nil }> }|nil
function Atlas:siteOf(id, key, create)
    local s = key and self:systemOf(id, create)
    if not s then return nil end
    local site = s.sites[key]
    if not site and create then
        site = { pieces = {} }
        s.sites[key] = site
    end
    return site
end

---Whether the signal `key` of system `id` was examined.
---@param id integer|nil
---@param key string|integer|nil
---@return boolean
function Atlas:wasExamined(id, key)
    local s = key and self:systemOf(id)
    return s ~= nil and s.examined[key] == true
end

---As `wasExamined`, for a signal being placed: what a save kept of it by its placement index `place`
---(examined, its site, what is known of it) moves to its key.
---@param id integer|nil
---@param key string
---@param place integer
---@return boolean examined
function Atlas:recall(id, key, place)
    local s = self:systemOf(id)
    if not s then return false end
    if s.examined[place] then s.examined[key] = true end
    if s.sites[place] then s.sites[key] = s.sites[place] end
    local old, new = "signal#" .. place, "signal#" .. key
    if s.things[old] then
        s.things[new] = s.things[new] or s.things[old]
        s.things[old] = nil
    end
    for i, thing in ipairs(s.keys) do
        if thing == old then s.keys[i] = new end
    end
    return s.examined[key] == true
end

---Drops what is still kept by a placement index in system `id`: its signals have all been placed, and
---another may get the number on a later visit.
---@param id integer|nil
function Atlas:forgetPlaces(id)
    local s = self:systemOf(id)
    if not s then return end
    for _, kept in ipairs({ s.examined, s.sites }) do
        local numbers = {}
        for key in pairs(kept) do
            if type(key) == "number" then numbers[#numbers + 1] = key end
        end
        for _, key in ipairs(numbers) do kept[key] = nil end
    end
end

---Notes that a trail told in system `from` leads to the place of legend `legend` in system `id`.
---@param id integer
---@param legend integer
---@param from integer
function Atlas:lead(id, legend, from)
    self:systemOf(id, true).leads[legend] = from
    self:touch()
end

---The leads to places in system `id`, or nil without any.
---@param id integer|nil
---@return table<integer, integer>|nil
function Atlas:leadsOf(id)
    local s = self:systemOf(id)
    return s and next(s.leads) and s.leads or nil
end

---Forgets a lead: its place was examined.
---@param id integer|nil
---@param legend integer
function Atlas:endLead(id, legend)
    local s = self:systemOf(id)
    if s and s.leads[legend] then
        s.leads[legend] = nil
        self:touch()
    end
end

---Gives the player a star chart of system `id`: where it lies, and on arriving its bodies and stations
---located. Returns whether it was new.
---@param id integer
---@param how string "bought" or "found"
---@return boolean
function Atlas:chart(id, how)
    local s = self:systemOf(id, true)
    if not s or s.charted then return false end
    s.charted, s.chartHow = true, how
    local K = knowledge()
    K:learn("system", id, Level.Located, how == "found" and "told" or "bought", "system")
    if id == self.here then
        self:applyChart(require("Modules.Discovery.Managers.DiscoveryThings").list())
    end
    self:touch()
    return true
end

---Teaches what a chart of the live system holds: its bodies and stations, located.
---@param things DiscoveryThing[]
function Atlas:applyChart(things)
    local K = knowledge()
    for _, thing in ipairs(things) do
        local w = thing.what
        if w == "star" or w == "planet" or w == "moon" or w == "station" then
            K:learn(thing.space, thing.key, Level.Located, "bought", w, { entity = thing.entity })
        end
    end
end

-- What it says ----------------------------------------------------------------------------------------

---What share (0..1) of system `id`'s bodies, stations, signals and fields the player knows: each
---located one counts half, each surveyed one whole. Nil for a system never visited (its things are
---not known to count).
---@param id integer
---@return number|nil
function Atlas:progressOf(id)
    local s = self.systems[id]
    if not s or #s.keys == 0 then return nil end
    local c = self.cache[id]
    local K = knowledge()
    if c and c.version == self.version and c.known == K.version then return c.progress end
    local sum = 0
    for _, key in ipairs(s.keys) do
        local record = s.things[key]
        sum = sum + (record and CREDIT[record.level] or 0)
    end
    local progress = sum / #s.keys
    self.cache[id] = { version = self.version, known = K.version, progress = progress }
    return progress
end

---How far system `id` is explored, and whether the player owns a chart of it.
---@param id integer
---@return AtlasState state, boolean charted
function Atlas:stateOf(id)
    local s = self.systems[id]
    if not s then return "unvisited", false end
    if s.visits == 0 then return "unvisited", s.charted end
    local p = self:progressOf(id)
    if p and p >= 0.999 then return "surveyed", s.charted end
    return s.scanned and "scanned" or "visited", s.charted
end

---A short tag for system `id`: "Unexplored", "Charted", "Explored 64%" or "Surveyed"; nil with
---discovery off.
---@param id integer
---@return string|nil
function Atlas:tagOf(id)
    if not knowledge():enabled() then return nil end
    local state, charted = self:stateOf(id)
    if state == "unvisited" then return charted and "Charted" or "Unexplored" end
    if state == "surveyed" then return "Surveyed" end
    return string.format("Explored %d%%", math.floor((self:progressOf(id) or 0) * 100))
end

---How many of system `id`'s counted things are known (located or better), of how many.
---@param id integer
---@return integer known, integer total
function Atlas:countsOf(id)
    local s = self.systems[id]
    if not s then return 0, 0 end
    local known = 0
    for _, key in ipairs(s.keys) do
        local record = s.things[key]
        if record and record.level >= Level.Located then known = known + 1 end
    end
    return known, #s.keys
end

---Every record of the systems other than the live one, as { system, key, record } (the live one's are
---`Knowledge`'s by entity id).
---@return { system: integer, key: string, record: KnowledgeRecord }[]
function Atlas:elsewhere()
    local out = {}
    for id, s in pairs(self.systems) do
        if id ~= self.here then
            for key, record in pairs(s.things) do out[#out + 1] = { system = id, key = key, record = record } end
        end
    end
    return out
end

-- Saving ----------------------------------------------------------------------------------------------

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    -- Signals' keys are names; a save may still hold placement indices beside them.
    table.sort(keys, function(a, b)
        if type(a) ~= type(b) then return type(a) == "number" end
        return a < b
    end)
    return keys
end

---Its sites' records as saved: each site's place and its pieces' states, in order.
---@param sites table<integer, table>
---@return table[]|nil
local function sitesData(sites)
    local out = {}
    for _, place in ipairs(sortedKeys(sites or {})) do
        local pieces = {}
        for _, index in ipairs(sortedKeys(sites[place].pieces)) do
            local p = sites[place].pieces[index]
            pieces[#pieces + 1] = { index = index, gone = p.gone, scrap = p.scrap, left = p.left }
        end
        out[#out + 1] = { place = place, pieces = pieces }
    end
    return #out > 0 and out or nil
end

---Its leads as saved, by legend.
---@param leads table<integer, integer>
---@return { legend: integer, from: integer }[]|nil
local function leadsData(leads)
    local out = {}
    for _, legend in ipairs(sortedKeys(leads)) do out[#out + 1] = { legend = legend, from = leads[legend] } end
    return #out > 0 and out or nil
end

---The atlas as plain data, sorted so the same atlas saves the same bytes. `recordData` turns a record
---into what is saved of it.
---@param recordData fun(record: KnowledgeRecord): table
---@return table[]
function Atlas:data(recordData)
    local out = {}
    for _, id in ipairs(sortedKeys(self.systems)) do
        local s = self.systems[id]
        local things = {}
        for _, key in ipairs(sortedKeys(s.things)) do
            local d = recordData(s.things[key])
            d.key = key
            things[#things + 1] = d
        end
        out[#out + 1] = {
            id = id, visits = s.visits, firstAt = s.firstAt, lastAt = s.lastAt, scanned = s.scanned,
            charted = s.charted, chartHow = s.chartHow, keys = s.keys, things = things,
            examined = sortedKeys(s.examined), sites = sitesData(s.sites),
            leads = leadsData(s.leads), seen = s.seen,
        }
    end
    return out
end

---Loads the atlas from `data` (`Atlas:data`); `record` turns saved data into a record (nil to drop it).
---@param data table[]
---@param record fun(d: table): KnowledgeRecord|nil
function Atlas:load(data, record)
    self:clear()
    for _, d in ipairs(data or {}) do
        if type(d.id) == "number" then
            local s = self:systemOf(d.id, true)
            s.visits, s.firstAt, s.lastAt = d.visits or 0, d.firstAt, d.lastAt
            s.scanned, s.charted, s.chartHow = d.scanned == true, d.charted == true, d.chartHow
            for _, key in ipairs(d.keys or {}) do s.keys[#s.keys + 1] = key end
            for _, t in ipairs(d.things or {}) do
                local r = t.key and record(t)
                if r then s.things[t.key] = r end
            end
            for _, place in ipairs(d.examined or {}) do s.examined[place] = true end
            -- As last seen (`SystemMemory`): none in a save from before it.
            local seen = type(d.seen) == "table" and d.seen or nil
            if seen and seen.things and seen.belts and seen.reach and seen.at then s.seen = seen end
            -- Leads (`lead`): none in a save from before them.
            for _, lead in ipairs(type(d.leads) == "table" and d.leads or {}) do
                if type(lead.legend) == "number" then s.leads[lead.legend] = lead.from or d.id end
            end
            -- Sites (`siteOf`): none in a save from before them.
            for _, site in ipairs(type(d.sites) == "table" and d.sites or {}) do
                if type(site.place) == "number" or type(site.place) == "string" then
                    local pieces = {}
                    for _, p in ipairs(site.pieces or {}) do
                        if type(p.index) == "number" then
                            pieces[p.index] = { gone = p.gone == true or nil, scrap = p.scrap, left = p.left }
                        end
                    end
                    s.sites[site.place] = { pieces = pieces }
                end
            end
        end
    end
end

---What an older save (without an atlas) still tells: the systems the player arrived in (known
---`passive`ly: a jump's arrival teaches its system so) count as visited once.
---@param systems table<integer, KnowledgeRecord>
function Atlas:inferVisits(systems)
    for id, record in pairs(systems) do
        if record.how == "passive" then
            local s = self:systemOf(id, true)
            if s.visits == 0 then s.visits = 1 end
        end
    end
end

return Atlas()

local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local EntityName = require("Shared.Helpers.EntityName")
local NewsDefs = require("Shared.Definitions.NewsDefs")
local Words = require("Shared.News.Words")
local Economy = require("Modules.Economy.Components")
local Reputation = require("Modules.Factions.Managers.Reputation")

-- Design: doc/script/news.md ("From the running game")

---What happened in the running game, as the plain facts a story is told from: names and the history's ids instead
---of entities, which are others after a load or a return.
---@class NewsFacts
local NewsFacts = {}

---@class NewsLiveStory
---@field key string
---@field facts { event: string, a: integer|nil, b: integer|nil, place: integer|nil, [string]: any } For `Sheets.live`
---@field worth number|nil When it is another than its event's
---@field mine boolean|nil
---@field open boolean|nil
---@field sides integer[]|nil The two realms, when it is a chapter of their war

-- Goods counted by the piece, by their group in `ItemDefs`, and single items like them.
local PIECES = { Equipment = true, Constructs = true, Data = true }
local PIECE = { ["Energy Cell"] = true }
-- How many goods of a cargo are named.
local NAMED = 3

---A good as a sentence says it: "steel", "ship weapons".
---@param item integer
---@return string
function NewsFacts.good(item)
    local definition, name = Items:getDefinition(item), Items:displayName(item):gsub(",.*", "")
    if definition and PIECES[definition.group] or PIECE[name] then name = name .. "s" end
    return name:lower()
end

---What a cargo was, its largest parts; nil for none.
---@param cargo CargoLine[]|nil In order (`CargoList`)
---@return string|nil
function NewsFacts.cargo(cargo)
    local names, had = {}, {}
    for _, line in ipairs(cargo or {}) do
        local name = NewsFacts.good(line.item)
        if not had[name] and #names < NAMED then
            had[name], names[#names + 1] = true, name
        end
    end
    return #names > 0 and Words.list(names) or nil
end

---What a station makes from a good; nil when it only uses it up.
---@param station Entity
---@param item integer
---@return string|nil
local function madeFrom(station, item)
    local production = station:get(Economy.Production)
    for _, line in ipairs(production and production:getLines() or {}) do
        for _, input in ipairs(line.recipe.inputs) do
            local output = input.item.id == item and line.recipe.outputs[1]
            if output then return NewsFacts.good(output.item.id) end
        end
    end
    return nil
end

---A span of play as people say it.
---@param seconds number
---@return string
local function span(seconds)
    local minutes = seconds / 60
    if minutes < 90 then return "about " .. math.max(5, math.floor(minutes / 5 + 0.5) * 5) .. " minutes" end
    return "about " .. Words.num(math.floor(minutes / 60 + 0.5)) .. " hours"
end

---@param entity Entity|nil
---@param live LiveHistorySystem
---@return integer|nil realm The history's id
local function realmOf(entity, live)
    local id = live:historyFaction(entity)
    return id > 0 and id or nil
end

---@type table<string, fun(e: table, live: LiveHistorySystem): NewsLiveStory|nil>
NewsFacts.of = {}

---What a station's story is kept by: names repeat from system to system.
local function shortageKey(e, live) return string.format("short:%d:%s:%d", live.system, EntityName.kept(e.station, "?"), e.item) end

function NewsFacts.of.ShortageBegan(e, live)
    local cause = e.cause or {}
    return {
        key = shortageKey(e, live), open = true, mine = Reputation:isPlayers(e.station) or nil,
        worth = NewsDefs.Worth.shortage + (e.cause and 1 or 0),
        facts = {
            event = "shortage", a = realmOf(e.station, live), b = cause.killer, place = live.system,
            station = EntityName.kept(e.station, "A station"), good = NewsFacts.good(e.item),
            uses = madeFrom(e.station, e.item), cause = cause.kind, raiders = cause.raiders or cause.kind == "raid" or nil,
            lost = cause.name or cause.kind and "Another station" or nil, from = cause.from,
        },
    }
end

function NewsFacts.of.ShortageEnded(e, live)
    return {
        key = shortageKey(e, live), mine = Reputation:isPlayers(e.station) or nil,
        facts = {
            event = "shortageOver", a = realmOf(e.station, live), place = live.system,
            station = EntityName.kept(e.station, "A station"), good = NewsFacts.good(e.item), lasted = span(e.lasted),
        },
    }
end

function NewsFacts.of.StationRaidEnded(e, live)
    local cargo = NewsFacts.cargo(e.cargo)
    if e.outcome ~= "robbed" or not cargo then return nil end
    local name = EntityName.kept(e.station, "A station")
    return {
        key = string.format("robbed:%d:%s", live.system, name), mine = Reputation:isPlayers(e.station) or nil,
        worth = NewsDefs.Worth.robbery + 2,
        facts = { event = "robbery", a = realmOf(e.station, live), place = live.system, station = name, cargo = cargo },
    }
end

-- Robbed haulers are one story for a system, which goes on with the latest.
function NewsFacts.of.RaidEnded(e, live)
    local cargo = NewsFacts.cargo(e.cargo)
    if e.outcome ~= "robbed" or not cargo then return nil end
    return {
        key = "robbed:" .. live.system, mine = Reputation:isPlayers(e.ship) or nil,
        facts = { event = "robbery", place = live.system, ship = EntityName.kept(e.ship, "A hauler"), cargo = cargo },
    }
end

function NewsFacts.of.ConvoyEnded(e, live)
    if e.outcome ~= "lost" and e.outcome ~= "broken" then return nil end
    local systems = live:model().systems
    local from, to = systems[e.traded and e.away or e.home], systems[e.traded and e.home or e.away]
    if not from or not to then return nil end
    return {
        key = "convoy:" .. e.key, worth = e.outcome == "broken" and NewsDefs.Worth.convoy - 2 or nil,
        facts = {
            event = "convoy", outcome = e.outcome, a = e.faction, b = e.killer, raiders = e.raiders or nil, place = to.id,
            start = from.name, to = to.name, cargo = NewsFacts.cargo(e.cargo), ships = e.lost,
        },
    }
end

function NewsFacts.of.FarShipLost(e)
    return {
        key = string.format("ship:%s:%d", e.name, e.system or 0), mine = true,
        facts = { event = "shipLost", ship = e.name, place = e.system },
    }
end

-- The player's own new stations are deeds the history writes down.
function NewsFacts.of.StationBuilt(e, live)
    local realm = realmOf(e.station, live)
    if e.extension or not realm or Reputation:isPlayers(e.station) then return nil end
    local name = EntityName.kept(e.station, "A station")
    return {
        key = string.format("built:%d:%s", live.system, name),
        facts = { event = "built", a = realm, place = live.system, station = name },
    }
end

-- A strike is a chapter of its war (`PastNews`).
function NewsFacts.of.WarStrike(e, live)
    local a = live.factionOf[e.attacker.id] or realmOf(e.attacker, live)
    if not a then return nil end
    local b = realmOf(Registry:alive(e.target.id), live)
    return {
        key = string.format("strike:%d:%d", live.system, a), sides = b and { a, b } or nil,
        mine = Reputation:isPlayers(e.target) or nil,
        facts = {
            event = "strike", a = a, b = b, place = live.system, ships = e.ships,
            station = EntityName.kept(e.target, "A station"),
        },
    }
end

return NewsFacts

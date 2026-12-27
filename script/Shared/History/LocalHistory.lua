local CivModel = require("Shared.History.CivModel")
local Narrator = require("Shared.History.Narrator")
local NameCulture = require("Shared.History.NameCulture")
local Reasons = require("Shared.History.Reasons")

local Kind, Remnant = CivModel.Kind, CivModel.Remnant
local floor, huge = math.floor, math.huge

-- Design: doc/script/history.md ("The local history")

---What a finished history (`CivModel`) left round one system: who holds it and since when, the factions
---in reach and their wars, what happened there, and one place to go and find. Everything comes from what
---the history recorded (its frames, events, annals and remnants), and a fact it doesn't have is left
---out. Plain data in, plain data out; the model is only read.
---@class LocalHistory
local LocalHistory = {}

-- Links from the system that are still local.
LocalHistory.REACH = 3
-- The most neighbours and events told, and the fewest events before ones that aren't notable are told too.
local NEIGHBOURS_MOST, EVENTS_MOST, EVENTS_LEAST = 4, 4, 3
-- What puts any notable event before any other.
local NOTABLE = 1e6
-- The fewest stations a faction has in a system to be named there.
local PRESENT_STATIONS = 0.5
-- The fewest ships that make a battlefield worth a visit.
local BATTLEFIELD_SHIPS = 2

---@class LocalHolder
---@field faction integer
---@field systems integer How many systems it controls
---@field since number The year it came to hold the system
---@field about boolean Whether `since` is only as exact as the history's frames
---@field rose boolean Whether the faction was founded there then
---@field before integer|nil Who held it before
---@field event integer|nil The event that gave it the system

---@class LocalNeighbour
---@field faction integer
---@field systems integer How many systems it controls
---@field hops integer Links to its nearest system (or to the system itself, where it has stations there)
---@field here boolean Whether it has stations in the system itself
---@field war number|nil The year its war with the holder began, while they are at war
---@field tie "liege"|"sworn"|nil What it is to the holder: its liege, or sworn to it
---@field enemy integer|nil Another faction in reach it is at war with, when it is at peace with the holder

---@class LocalEvent
---@field event CivEvent
---@field place integer|nil The system to show it at

---@class LocalPlace
---@field kind string A `CivModel.Remnant`, or "contested"
---@field system integer
---@field hops integer|nil Links away from the story's system
---@field weight number|nil How much it is worth going to
---@field remnant CivRemnant|nil

---@class LocalStory
---@field system integer
---@field year number
---@field hops table<integer, integer> The systems in reach, and how many links away each is
---@field holder LocalHolder|nil
---@field once integer|nil Who held the system once, when no one does now
---@field people number Its people, millions
---@field neighbours LocalNeighbour[]
---@field events LocalEvent[] Newest first
---@field place LocalPlace|nil

---The systems within `reach` links of a system: how many links away each is, and their ids, nearest first.
---@param model CivModel
---@param systemId integer
---@param reach integer
---@return table<integer, integer> hops, integer[] ids
function LocalHistory.within(model, systemId, reach)
    local hops, ids, head = { [systemId] = 0 }, { systemId }, 1
    while head <= #ids do
        local id = ids[head]
        head = head + 1
        if hops[id] < reach then
            for _, other in ipairs(model.systems[id].links) do
                if not hops[other] then
                    hops[other] = hops[id] + 1
                    ids[#ids + 1] = other
                end
            end
        end
    end
    return hops, ids
end

---Whether the event gave `faction` the system, which `from` (0: no one) held before.
---@param e CivEvent
---@param systemId integer
---@param faction integer
---@param from integer
---@return boolean
local function gave(e, systemId, faction, from)
    if e.actors[1] ~= faction then return false end
    -- A breakaway takes systems next to the one it is recorded at.
    if e.kind == Kind.Schism then return (e.outcome == nil or e.outcome == "vassal") and e.actors[2] == from end
    if e.place ~= systemId then return false end
    return e.kind == Kind.Conquest or e.kind == Kind.Dominance or (e.kind == Kind.Colony and e.outcome == nil)
        or (e.kind == Kind.Charter and (e.outcome == "far" or e.outcome == "cutOff"))
        or (e.kind == Kind.Haven and e.outcome == "realm")
end

---Who holds the system, since when and after whom; nil when no one does, with who once did.
---@param model CivModel
---@param frames table[] `HistoryRecorder`'s
---@param systemId integer
---@return LocalHolder|nil holder, integer|nil once
local function holderOf(model, frames, systemId)
    local owner = model.systems[systemId].owner or 0
    -- The last frame with another holder, and the last other faction that held it.
    local changed, before
    for i = #frames, 1, -1 do
        local was = frames[i].owners[systemId]
        if was ~= owner and not changed then changed = i end
        if was ~= 0 then
            if was ~= owner then before = was end
            -- The same faction, back after no one held it, follows no one.
            if changed then break end
        end
    end
    if owner == 0 then return nil, before end
    local faction = model.factions[owner]
    local _, owned = model:territory()
    local holder = { faction = owner, systems = #(owned[owner] or {}), since = faction.founded, about = false,
        rose = false, before = before }
    if changed then
        local from, to = frames[changed], frames[changed + 1]
        holder.since, holder.about = to and to.year or model.year, true
        for i = to and to.events or #model.events, from.events + 1, -1 do
            local e = model.events[i]
            if gave(e, systemId, owner, from.owners[systemId]) then
                holder.since, holder.about, holder.event = e.year, false, e.id
                if e.kind ~= Kind.Colony and e.actors[2] then holder.before = e.actors[2] end
                break
            end
        end
    end
    holder.rose = faction.cradle == systemId and floor(holder.since) == floor(faction.founded)
    return holder, nil
end

---The factions in reach (with a system there, or stations in the system itself) and the holder's enemies
---wherever they are: the ones at war with the holder first, then the nearest.
---@param model CivModel
---@param system CivSystem
---@param holder LocalHolder|nil
---@param hops table<integer, integer>
---@param ids integer[]
---@return LocalNeighbour[]
local function neighboursOf(model, system, holder, hops, ids)
    local alive, owned = model:territory()
    local list, by = {}, {}
    local function add(id, distance, here)
        if by[id] or (holder and id == holder.faction) or not model.factions[id].alive then return end
        by[id] = { faction = id, systems = #(owned[id] or {}), hops = distance, here = here }
        list[#list + 1] = by[id]
    end
    for _, h in ipairs(system.holdings) do
        if h.stations >= PRESENT_STATIONS then add(h.faction, 0, true) end
    end
    for _, id in ipairs(ids) do
        local owner = model.systems[id].owner
        if owner then add(owner, hops[id], false) end
    end
    if holder then
        for _, f in ipairs(alive) do
            if model:atWar(holder.faction, f.id) then add(f.id, huge, false) end
        end
    end
    for _, n in ipairs(list) do
        if holder and model:atWar(holder.faction, n.faction) then
            local e = model.events[model:relation(holder.faction, n.faction).warEvent]
            n.war = e and e.year or model.year
        else
            if holder and model.factions[holder.faction].liege == n.faction then n.tie = "liege"
            elseif holder and model.factions[n.faction].liege == holder.faction then n.tie = "sworn" end
            for _, other in ipairs(list) do
                if model:atWar(n.faction, other.faction) then
                    n.enemy = other.faction
                    break
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if (a.war ~= nil) ~= (b.war ~= nil) then return a.war ~= nil end
        if a.hops ~= b.hops then return a.hops < b.hops end
        if a.systems ~= b.systems then return a.systems > b.systems end
        return a.faction < b.faction
    end)
    for i = #list, NEIGHBOURS_MOST + 1, -1 do list[i] = nil end
    return list
end

-- The kinds of event with no place of their own that are told when all their factions are local.
local BETWEEN = { [Kind.WarDeclared] = true, [Kind.WarEnded] = true, [Kind.Treaty] = true, [Kind.Allegiance] = true,
    [Kind.Accord] = true, [Kind.Coup] = true, [Kind.Assassination] = true }
-- The ones as near as the system their faction rose in.
local OF_CRADLE = { [Kind.Founding] = true, [Kind.Collapse] = true, [Kind.Extinction] = true }

---What happened in reach, newest first: of the annals' notable events there those that weigh the most, a
---nearer one more, and one of a kind that is told already less; fewer than `EVENTS_LEAST`, with the
---weightiest others. One of a kind for a system or between the same factions, and none that `told` has.
---@param model CivModel
---@param annals Annals|nil
---@param hops table<integer, integer>
---@param isLocal table<integer, boolean> The factions in reach
---@param told table<integer, boolean> Event ids
---@return LocalEvent[]
local function eventsOf(model, annals, hops, isLocal, told)
    local found = {}
    for _, e in ipairs(model.events) do
        local place = e.place
        if not place and OF_CRADLE[e.kind] then place = model.factions[e.actors[1]].cradle end
        local distance = place and hops[place]
        -- A founding is told at the cradle; where a faction ended the history doesn't say.
        if e.kind == Kind.Collapse or e.kind == Kind.Extinction then place = e.place end
        if not place and BETWEEN[e.kind] then
            distance = LocalHistory.REACH
            for _, id in ipairs(e.actors) do
                if not isLocal[id] then distance = nil end
            end
        end
        if distance and not told[e.id] and e.kind ~= Kind.Succession and e.kind ~= Kind.Discovery then
            local a, b = e.actors[1] or 0, e.actors[2] or 0
            found[#found + 1] = { event = e, place = place, key = e.kind .. ":" .. (e.place or CivModel.pairKey(a, b)),
                notable = annals ~= nil and annals.notable[e.id] == true,
                score = (annals and annals.scores[e.id] or e.magnitude) / (1 + distance) }
        end
    end
    local list, seen, ofKind = {}, {}, {}
    while #list < EVENTS_MOST do
        local best, most = nil, 0
        for _, f in ipairs(found) do
            if (f.notable or #list < EVENTS_LEAST) and not seen[f.key] then
                local weight = f.score / (1 + (ofKind[f.event.kind] or 0)) + (f.notable and NOTABLE or 0)
                -- The later of two alike.
                if not best or weight >= most then best, most = f, weight end
            end
        end
        if not best then break end
        seen[best.key] = true
        ofKind[best.event.kind] = (ofKind[best.event.kind] or 0) + 1
        list[#list + 1] = { event = best.event, place = best.place }
    end
    table.sort(list, function(a, b) return a.event.id > b.event.id end)
    return list
end

-- How much a kind of place is worth going to; an abandoned system's ruins the most.
local WORTH = { [Remnant.Ruins] = 3, [Remnant.Haven] = 2.5, [Remnant.Battlefield] = 2, contested = 1.5,
    [Remnant.Wreckage] = 1 }
local ABANDONED = 1.5

---The places in reach worth going to, as the history left them: its remnants and the systems two
---factions contend for. The one source of them: a new kind of place is added here, with its line in
---`placeText`.
---@param model CivModel
---@param hops table<integer, integer>
---@param ids integer[]
---@return LocalPlace[]
function LocalHistory.places(model, hops, ids)
    local list = {}
    local function add(kind, id, worth, remnant)
        list[#list + 1] = { kind = kind, system = id, hops = hops[id], remnant = remnant,
            weight = WORTH[kind] * worth / (1 + 0.5 * math.abs(hops[id] - 1)) }
    end
    for _, id in ipairs(ids) do
        local s = model.systems[id]
        for _, r in ipairs(model.remnantsAt[id] or {}) do
            if not r.resettled and WORTH[r.kind] then
                if r.kind == Remnant.Battlefield then
                    if r.amount >= BATTLEFIELD_SHIPS and r.other then add(r.kind, id, 1, r) end
                else
                    add(r.kind, id, r.kind == Remnant.Ruins and not s.owner and ABANDONED or 1, r)
                end
            end
        end
        if s.contested and s.owner and s.rival then add("contested", id, 1) end
    end
    return list
end

---The history round a system.
---@param model CivModel A history that has run
---@param annals Annals|nil
---@param frames table[] The frames it left (`HistoryRecorder`)
---@param systemId integer
---@return LocalStory
function LocalHistory.of(model, annals, frames, systemId)
    local system = model.systems[systemId]
    local hops, ids = LocalHistory.within(model, systemId, LocalHistory.REACH)
    local holder, once = holderOf(model, frames, systemId)
    local neighbours = neighboursOf(model, system, holder, hops, ids)
    -- What the lines on the holder and its wars tell already.
    local told, isLocal = {}, {}
    if holder then
        isLocal[holder.faction] = true
        if holder.event then told[holder.event] = true end
        if holder.rose then told[model.factions[holder.faction].foundingEvent or 0] = true end
    end
    for _, n in ipairs(neighbours) do
        isLocal[n.faction] = true
        if n.war then told[model:relation(holder.faction, n.faction).warEvent or 0] = true end
    end
    local events = eventsOf(model, annals, hops, isLocal, told)
    -- The place to find, not one of the events' if there is another.
    local shown = {}
    for _, e in ipairs(events) do
        if e.place then shown[e.place] = true end
    end
    local place, best = nil, 0
    for _, p in ipairs(LocalHistory.places(model, hops, ids)) do
        local weight = shown[p.system] and p.weight * 0.1 or p.weight
        if weight > best then place, best = p, weight end
    end
    return { system = systemId, year = model.year, hops = hops, holder = holder, once = once, people = system.pop,
        neighbours = neighbours, events = events, place = place }
end

-- The telling ---------------------------------------------------------------------------------------

local function capitalise(text) return text:sub(1, 1):upper() .. text:sub(2) end

---@param model CivModel
---@param systemId integer
---@return string
function LocalHistory.systemName(model, systemId)
    return model.systems[systemId].name or ("System " .. systemId)
end

---How many live in the system, or that no one holds it; nil without either.
---@param model CivModel
---@param story LocalStory
---@return string|nil
function LocalHistory.homeText(model, story)
    local parts = {}
    if story.once then
        parts[1] = string.format("No one holds it now; %s once did.", model.factions[story.once].name)
    elseif not story.holder then
        parts[1] = "No one holds it."
    end
    if story.people >= 1000 then
        parts[#parts + 1] = string.format("Home to %.1f billion people.", story.people / 1000)
    elseif story.people >= 1 then
        parts[#parts + 1] = string.format("Home to %d million people.", floor(story.people))
    end
    return #parts > 0 and table.concat(parts, " ") or nil
end

---Since when the holder has the system, and after whom.
---@param model CivModel
---@param holder LocalHolder
---@return string
function LocalHistory.holderText(model, holder)
    local text
    if holder.rose then
        text = string.format("rose here in the year %d", floor(holder.since))
    else
        text = string.format("has held it since %s%d", holder.about and "about " or "", floor(holder.since))
    end
    if holder.before then text = text .. ", after " .. model.factions[holder.before].name end
    return text
end

---Whose neighbours the story's are, for over their lines, which don't name the holder again.
---@param model CivModel
---@param story LocalStory
---@return string
function LocalHistory.neighboursText(model, story)
    return story.holder and "Neighbours of " .. model.factions[story.holder.faction].name or "Neighbours"
end

---What a neighbour is to the system's holder (`neighboursText` names it), or whom else it is at war with;
---nil when the system has no holder and there is no war to tell.
---@param model CivModel
---@param story LocalStory
---@param n LocalNeighbour
---@return string|nil
function LocalHistory.neighbourText(model, story, n)
    local parts = {}
    if n.war then
        parts[1] = string.format("at war since %d", floor(n.war))
        -- What it is about, while that still stands.
        local war = model.events[model:relation(story.holder.faction, n.faction).warEvent]
        if war and Reasons.stands(model, war) then parts[1] = parts[1] .. Reasons.about(model, war) end
    elseif n.tie == "liege" then parts[1] = "its liege"
    elseif n.tie == "sworn" then parts[1] = "sworn to it" end
    if n.enemy then parts[#parts + 1] = "at war with " .. model.factions[n.enemy].name end
    if #parts == 0 and story.holder then parts[1] = "at peace" end
    if n.here then parts[#parts + 1] = "has stations here" end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

---An event as `Narrator` tells it, without its year.
---@param model CivModel
---@param e CivEvent
---@return string
function LocalHistory.eventText(model, e)
    return (Narrator.line(model, e):gsub("^Year %d+: ", ""))
end

local AWAY = { "one jump away", "two jumps away", "three jumps away" }

---What there is to find at a place, and how far away it is when the place says (`hops`).
---@param model CivModel
---@param place LocalPlace
---@return string
function LocalHistory.placeText(model, place)
    local name, r = LocalHistory.systemName(model, place.system), place.remnant
    local where = place.hops == 0 and "here in " .. name .. ","
        or "in " .. name .. (place.hops and ", " .. AWAY[place.hops] or "") .. ","
    local who = r and model.factions[r.faction].name
    local text
    if place.kind == Remnant.Ruins then
        text = string.format("Stations of %s lie in ruins %s abandoned in %d", who, where, floor(r.last))
    elseif place.kind == Remnant.Haven then
        text = string.format("The den of a pirate haven lies %s broken in %d", where, floor(r.last))
    elseif place.kind == Remnant.Battlefield then
        text = string.format("The wrecks of %d ships drift %s where %s and %s fought in %d", floor(r.amount + 0.5),
            where, who, model.factions[r.other].name, floor(r.last))
    elseif place.kind == Remnant.Wreckage then
        text = string.format("Wrecked stations of %s drift %s since %d", who, where, floor(r.last))
    else
        local s = model.systems[place.system]
        text = string.format("%s holds %s%s and %s contests it", model.factions[s.owner].name, name,
            place.hops > 0 and ", " .. AWAY[place.hops] .. "," or "", model.factions[s.rival].name)
    end
    return capitalise(text) .. "."
end

---What a remnant is called: "the ruins of the Vellan Concord".
---@param model CivModel
---@param remnant CivRemnant
---@return string
function LocalHistory.remnantName(model, remnant)
    local who = model.factions[remnant.faction].name
    if remnant.kind == Remnant.Ruins then return "the ruins of " .. who end
    if remnant.kind == Remnant.Haven then return "the old pirate den" end
    if remnant.kind == Remnant.Battlefield then return "the battlefield of " .. floor(remnant.last) end
    return "the wrecked stations of " .. who
end

---A faction's name as a list has it.
---@param model CivModel
---@param id integer
---@return string
function LocalHistory.factionName(model, id) return NameCulture.shortName(model.factions[id].name) end

return LocalHistory

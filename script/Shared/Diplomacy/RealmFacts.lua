local Narrator = require("Shared.History.Narrator")
local NameCulture = require("Shared.History.NameCulture")
local Accords = require("Shared.Diplomacy.Accords")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")
local Words = require("Shared.News.Words")

-- Design: doc/script/diplomacy.md ("The page Realms")

---What the page Realms shows, read from the history: every realm in a line, and one of them in full. Plain data; it
---changes nothing.
---@class RealmFacts
local RealmFacts = {}

local KINDS = { DemocraticUnion = "Democratic union", TribalUnion = "Tribal union", Empire = "Empire",
    Kingdom = "Kingdom", Corporation = "Corporation", TradingGuild = "Trading guild", Marauders = "Pirate realm" }

---@param faction CivFaction
---@return string
function RealmFacts.kind(faction)
    if faction.player then return "Company" end
    return KINDS[NameCulture.KindOfPolity[faction.culture and faction.culture.polity] or ""] or "Realm"
end

---Jumps from a system to every other over the ways.
---@param model CivModel
---@param from integer|nil
---@return table<integer, integer>
function RealmFacts.jumps(model, from)
    if not from then return {} end
    local jumps, queue, i = { [from] = 0 }, { from }, 1
    while queue[i] do
        for _, other in ipairs(model.systems[queue[i]].links) do
            if not jumps[other] then
                jumps[other], queue[#queue + 1] = jumps[queue[i]] + 1, other
            end
        end
        i = i + 1
    end
    return jumps
end

---@param n integer|nil
---@return string
function RealmFacts.away(n)
    if not n then return "out of reach" end
    return n == 0 and "here" or n == 1 and "1 jump" or n .. " jumps"
end

---Where a faction's leader lives: its seat, else its capital, else its largest system.
---@param model CivModel
---@param id integer
---@return integer|nil system
function RealmFacts.seat(model, id)
    local faction = model.factions[id]
    local seat = faction and faction.seat and model.systems[faction.seat]
    if seat and model:holding(seat, id) then return seat.id end
    local best
    for _, entry in ipairs(model:holdingsByFaction()[id] or {}) do
        local s, h = entry[1], entry[2]
        if h.stations > 0 and (not best or s.capital and s.owner == id or not best.capital and h.stations > best.n) then
            best = { id = s.id, n = h.stations, capital = s.capital and s.owner == id }
        end
    end
    return best and best.id
end

---@class RealmLine
---@field id integer
---@field name string
---@field about string "Empire · 3 systems · 2 jumps"
---@field jumps integer|nil
---@field mood string `Standing.mood`'s
---@field near boolean It borders the player's faction, or holds something where they are or next to it
---@field war boolean It is at war with the player
---@field agreement string|nil What it has with the player

---What agreements a faction has with the player, in a few words; nil without any.
---@type fun(model: CivModel, id: integer): string|nil
RealmFacts.agreement = function() return nil end

---Every living realm, the nearest first.
---@param model CivModel
---@param here integer|nil The system the player is in
---@return RealmLine[]
function RealmFacts.list(model, here)
    local jumps, _, owned = RealmFacts.jumps(model, here), model:territory()
    local you, byFaction, lines = Standing.playerId(model), model:holdingsByFaction(), {}
    for _, f in ipairs(model.factions) do
        local held = f.alive and not f.player and byFaction[f.id] or {}
        local least, stations = nil, 0
        for _, entry in ipairs(held) do
            local n = entry[2].stations > 0 and jumps[entry[1].id]
            stations = stations + entry[2].stations
            if n and (not least or n < least) then least = n end
        end
        if stations > 0 then
            local systems = #(owned[f.id] or {})
            local mood = Standing.mood(model, f.id, you)
            lines[#lines + 1] = {
                id = f.id, name = Told.bare(f.name), jumps = least, mood = mood,
                about = string.format("%s · %s · %s", RealmFacts.kind(f), systems == 0 and "no system of its own"
                    or systems == 1 and "1 system" or systems .. " systems", RealmFacts.away(least)),
                near = least ~= nil and least <= 1 or Standing.adjoin(model, f.id, you),
                war = mood == "war" or mood == "truce", agreement = RealmFacts.agreement(model, f.id),
            }
        end
    end
    table.sort(lines, function(a, b)
        local ja, jb = a.jumps or 1e9, b.jumps or 1e9
        if ja ~= jb then return ja < jb end
        return a.id < b.id
    end)
    return lines
end

---How long ago an event of the history was.
---@param model CivModel
---@param event CivEvent
---@param played number|nil Seconds of play so far
---@return string
local function when(model, event, played)
    if event.played and played then return Words.ago(math.max(0, played - event.played)) end
    local years = math.floor(model.year - event.year)
    return years <= 0 and "this year" or years == 1 and "1 year ago" or years .. " years ago"
end

-- What the story between two leaves out: small things that happen all the time.
local SMALL = { raid = true, firstContact = true, foothold = true, colony = true, lawless = true, cleared = true }

---@param text string
local function plain(text)
    return Words.cap((text:gsub("^Year %-?%d+: ", "")))
end

---What happened between a realm and the player, the latest first; then what else happened to it.
---@param model CivModel
---@param id integer
---@param played number|nil
---@param count integer
---@return { text: string, when: string, ours: boolean, kind: string }[]
function RealmFacts.story(model, id, played, count)
    local you, ours, others = Standing.playerId(model), {}, {}
    for i = #model.events, 1, -1 do
        local e = model.events[i]
        local has, mine = false, e.kind == model.Kind.Deed or e.kind == model.Kind.GoodDeed
        for _, actor in ipairs(e.actors) do
            has = has or actor == id
            mine = mine or you ~= Standing.ALONE and actor == you
        end
        if has and not SMALL[e.kind] then
            local list = mine and ours or others
            if #list < count then
                list[#list + 1] = { text = plain(Narrator.line(model, e)), when = when(model, e, played), ours = mine,
                    kind = e.kind }
            end
            if #ours >= count then break end
        end
    end
    local out = {}
    for _, list in ipairs({ ours, others }) do
        for _, line in ipairs(list) do if #out < count then out[#out + 1] = line end end
    end
    return out
end

---The realms a realm is with, against, and sworn with: each a list of { id, note }.
---@param model CivModel
---@param id integer
---@return { with: table[], against: table[], sworn: table[] }
function RealmFacts.company(model, id)
    local faction, with, against, sworn = model.factions[id], {}, {}, {}
    if faction.liege and model.factions[faction.liege].alive then
        sworn[1] = { id = faction.liege, note = "its liege" }
    end
    for _, sub in ipairs(model:subjectsOf(faction)) do sworn[#sworn + 1] = { id = sub.id, note = "sworn to it" } end
    for _, other in ipairs(model.factions) do
        if other.alive and other.id ~= id then
            local key = model.pairKey(id, other.id)
            if model.activeWars[key] then
                against[#against + 1] = { id = other.id, note = model:atWar(id, other.id) and "at war" or "truce" }
            else
                local r = model.relations[key]
                if r and r.warEvent and model.year - r.treaty < 60 and r.tension > 0.4 * model.rates.warAt then
                    against[#against + 1] = { id = other.id, note = "old war, new trouble" }
                end
            end
        end
    end
    for _, add in ipairs(RealmFacts.companions) do add(model, id, with) end
    return { with = with, against = against, sworn = sworn }
end

---More of whom a realm is with: `add(model, id, with)` puts { id, note } into the list.
---@type fun(model: CivModel, id: integer, with: table[])[]
RealmFacts.companions = {}

---@class RealmPage
---@field id integer
---@field name string
---@field head string "Empire · 3 systems · led by"
---@field leader string|nil
---@field ways string|nil What the leader is like
---@field seat integer|nil
---@field seatName string|nil
---@field mood string
---@field reasons { text: string, good: boolean, marks: integer }[]
---@field short string
---@field afraid integer|nil
---@field plenty string
---@field nextTo { label: string, words: string, way: integer }[]
---@field story table[]
---@field company table

---One realm in full.
---@param model CivModel
---@param id integer
---@param played number|nil
---@return RealmPage|nil
function RealmFacts.of(model, id, played)
    local f = model.factions[id]
    if not f then return nil end
    local you = Standing.playerId(model)
    local _, owned = model:territory()
    local ruler, seat = f.ruler and model.figures[f.ruler], RealmFacts.seat(model, id)
    local reasons = Standing.reasons(model, id, you)
    local page = { id = id, name = Told.bare(f.name), seat = seat, seatName = seat and model.systems[seat].name,
        mood = Standing.mood(model, id, you, reasons), reasons = {} }
    local n = #(owned[id] or {})
    page.head = string.format("%s · %s", RealmFacts.kind(f), n == 1 and "1 system" or n .. " systems")
    if ruler then
        page.leader = ruler.given .. " " .. ruler.family
        page.ways = Told.character(Standing.character(model, id))
        page.age = math.floor(model.year - ruler.born)
    end
    for i, reason in ipairs(reasons) do
        page.reasons[i] = { text = Told.reason(model, reason, you), good = reason.w > 0, marks = Told.marks(reason) }
    end
    local short, plenty = Standing.goodsOf(model, id)
    local function goods(list)
        local names = {}
        for i = 1, math.min(3, #list) do names[i] = Told.good(list[i]) end
        return #names > 0 and Words.cap(table.concat(names, ", ")) or "nothing"
    end
    page.short, page.plenty = goods(short), goods(plenty)
    local who, fear = Standing.fear(model, id)
    page.afraid = who and fear >= 0.15 and who or nil
    -- Next to the player: ships, stations and money.
    local me = Standing.party(model, you) or { fleet = 0, treasury = 0 }
    local function stationsOf(of)
        local sum = 0
        for _, entry in ipairs(model:holdingsByFaction()[of] or {}) do sum = sum + entry[2].stations end
        return sum
    end
    page.nextTo = {}
    for _, row in ipairs({ { "Warships", f.fleet, me.fleet or 0 }, { "Stations", stationsOf(id), stationsOf(you) },
        { "Money", f.treasury, me.treasury or 0 } }) do
        local words, way = Told.nextTo(row[2], row[3])
        page.nextTo[#page.nextTo + 1] = { label = row[1], words = words, way = way }
    end
    local word = Accords.word(model, id)
    page.broke = word.broke > 0
    page.word = word.kept + word.broke == 0 and "none given yet"
        or string.format("kept %d, broke %d", word.kept, word.broke)
    page.story = RealmFacts.story(model, id, played, 4)
    page.company = RealmFacts.company(model, id)
    return page
end

return RealmFacts

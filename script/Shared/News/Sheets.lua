local Causes = require("Shared.News.Causes")
local Past = require("Shared.News.Past")

-- Design: doc/script/news.md ("What a story is made of")

---Turns a history event into a flat sheet of facts. The writer reads only the sheet, so an article can be saved as
---its sheet and still be told when the galaxy has moved on.
local Sheets = {}

-- What happens later in the same war is told by its own story; what an event leads to at once belongs to it.
local LATER = { seizure = true, conquest = true, raid = true, treaty = true, battle = true }
-- Realms drawn into a war within this many years of its start are part of the same war.
local WAR_CHAIN = 40
-- A century, the measure for "the fourth war in a hundred years".
local CENTURY = 100
-- A leader this new, or a break this recent, is worth a sentence (years).
local NEW_LEADER, RECENT_BREAK = 3, 30

local TAKES = { seizure = true, conquest = true }

---@class NewsRealm
---@field kind "realm"
---@field name string
---@field systems integer
---@field stations integer
---@field fleet integer
---@field alive boolean
---@field founded number
---@field liege string|nil
---@field wars string[] The realms it is at war with

---@param model CivModel
---@param id integer|nil
---@return NewsRealm|nil
local function realm(model, id)
    if not id then return nil end
    local faction = model.factions[id]
    local systems, stations = 0, 0
    for _, system in ipairs(model.systems) do
        if system.owner == id then systems = systems + 1 end
        for _, holding in ipairs(system.holdings) do
            if holding.faction == id then stations = stations + holding.stations end
        end
    end
    local enemies = {}
    for _, other in ipairs(model.factions) do
        if other.alive and other.id ~= id and faction.alive and model:atWar(id, other.id) then
            enemies[#enemies + 1] = other.name
        end
    end
    return {
        kind = "realm", id = id, name = faction.name, alive = faction.alive, systems = systems,
        stations = math.floor(stations + 0.5), fleet = math.floor(faction.fleet or 0),
        founded = faction.founded,
        liege = faction.liege and model.factions[faction.liege].name, wars = enemies,
    }
end

---@class NewsPerson
---@field kind "person"
---@field id integer
---@field given string
---@field family string
---@field role string "admiral", or "ruler" for everyone who leads a realm
---@field age integer
---@field realm string
---@field traits string[]
---@field wins integer Systems taken
---@field places string[] Where
---@field firstWin number|nil
---@field generation integer How many of the family led the realm in a row
---@field dead boolean
---@field wasAdmiral boolean

---@param model CivModel
---@param id integer|nil
---@param now number
---@return NewsPerson|nil
local function person(model, id, now)
    if not id then return nil end
    local figure = model.figures[id]
    local places, first = {}, nil
    for _, deed in ipairs(figure.deeds) do
        local e = model.events[deed]
        if e and e.year <= now and TAKES[e.kind] and e.figures[1] == id then
            first = first or e.year
            places[#places + 1] = model.systems[e.place].name
        end
    end
    local generation, elder = 1, figure
    while elder.parent and model.figures[elder.parent].family == figure.family and generation < 30 do
        generation, elder = generation + 1, model.figures[elder.parent]
    end
    local role = figure.role
    if model.factions[figure.faction].ruler == id or role == "founder" or role == "rebel" then role = "ruler" end
    return {
        kind = "person", id = id, given = figure.given, family = figure.family, role = role,
        age = math.floor(now - figure.born), realm = model.factions[figure.faction].name,
        traits = { table.unpack(figure.traits) }, wins = #places, places = places, firstWin = first,
        generation = generation, dead = figure.died ~= nil and figure.died <= now, wasAdmiral = figure.rose ~= nil,
    }
end

---@class NewsPlace
---@field kind "place"
---@field id integer
---@field name string
---@field stations integer
---@field pop number Millions
---@field jumps integer|nil From home
---@field changes { year: number, to: string, from: string }[] Every conquest of it
---@field plagues number[] The years of its plagues

---@param model CivModel
---@param id integer|nil
---@param jumps table<integer, integer>|nil
---@return NewsPlace|nil
local function place(model, id, jumps)
    if not id then return nil end
    local system = model.systems[id]
    local changes, plagues = {}, {}
    for _, e in ipairs(Past.index(model).place[id] or {}) do
        if e.kind == "conquest" then
            changes[#changes + 1] = {
                year = e.year, to = model.factions[e.actors[1]].name, from = model.factions[e.actors[2]].name,
            }
        elseif e.kind == "plague" then
            plagues[#plagues + 1] = e.year
        end
    end
    return {
        kind = "place", id = id, name = system.name, stations = math.floor(system.stations + 0.5), pop = system.pop,
        jumps = jumps and jumps[id], changes = changes, plagues = plagues,
    }
end

---Jumps from a system to every system that can be reached.
---@param model CivModel
---@param from integer
---@return table<integer, integer>
function Sheets.jumps(model, from)
    local jumps, queue, i = { [from] = 0 }, { from }, 1
    while queue[i] do
        local system = model.systems[queue[i]]
        for _, other in ipairs(system.open or system.links) do
            if not jumps[other] then
                jumps[other] = jumps[queue[i]] + 1
                queue[#queue + 1] = other
            end
        end
        i = i + 1
    end
    return jumps
end

---The year a person began to lead a realm; nil when they never did.
---@param model CivModel
---@param id integer
---@return number|nil
local function ledFrom(model, id)
    for _, rule in ipairs(Past.rulers(model, model.figures[id].faction, #model.events)) do
        if rule.id == id then return rule.from end
    end
end

---What happened to a realm while someone led it.
local function inOffice(model, id, from, to)
    local office = { wars = 0, won = 0, lost = 0, left = {} }
    for _, e in ipairs(Past.index(model).actor[id] or {}) do
        if e.year >= from and e.year <= to then
            local first, second = e.actors[1] == id, e.actors[2] == id
            if e.kind == "warDeclared" and first then office.wars = office.wars + 1 end
            if e.kind == "conquest" and first then office.won = office.won + 1 end
            if e.kind == "conquest" and second then office.lost = office.lost + 1 end
            if e.kind == "schism" and not e.outcome and second then
                office.left[#office.left + 1] = { name = model.factions[e.actors[1]].name, year = math.floor(e.year) }
            end
        end
    end
    return office
end

---The wars between two realms, oldest first, with how each ended.
local function wars(model, a, b)
    local index, out = Past.index(model), {}
    local quarrel = index.wars[Past.pair(a, b)]
    for _, e in ipairs(quarrel and quarrel.list or {}) do
        local war = { year = e.year, by = model.factions[e.actors[1]].name, id = e.id }
        local ending = index.ends[e.id]
        if ending and ending.kind == "treaty" then
            war.ended, war.how = ending.year, ending.outcome
            war.winner = ending.outcome == "terms" and model.factions[ending.actors[1]].name or nil
        end
        out[#out + 1] = war
    end
    return out
end

---@class NewsWarSheet
---@field id integer
---@field year number The year it began
---@field years number How long it has gone on
---@field over string|nil The goods it is about
---@field border string|nil The system it is about, for a war over a border
---@field a string The realm that began it
---@field b string
---@field lostA number Ships lost so far
---@field lostB number
---@field took { by: string, from: string, place: string, year: number, kind: string }[]
---@field helpers { name: string, with: string }[]
---@field on boolean

---What a war came to so far.
---@param model CivModel
---@param id integer
---@param now number
---@param upTo integer|nil The event the story is about: what came after it is left out
---@return NewsWarSheet
local function warSheet(model, id, now, upTo)
    local war, index = model.events[id], Past.index(model)
    local a, b = war.actors[1], war.actors[2]
    local sheet = {
        id = id, year = war.year, years = now - war.year, over = war.outcome,
        border = war.why == "border" and war.whyOf and model.systems[war.whyOf].name or nil, a = model.factions[a].name,
        b = model.factions[b].name, lostA = 0, lostB = 0, took = {}, helpers = {}, on = model:atWar(a, b),
    }
    -- (The battlefields only know their losses up to today, so on the day a war begins there are none to tell.)
    for _, field in ipairs(upTo ~= id and index.battle[id] or {}) do
        local mine, theirs = field.lostA or field.amount / 2, field.lostB or field.amount / 2
        if field.faction ~= a then mine, theirs = theirs, mine end
        sheet.lostA, sheet.lostB = sheet.lostA + mine, sheet.lostB + theirs
    end
    for _, e in ipairs(index.taken[id] or {}) do
        if not upTo or e.id <= upTo then
            sheet.took[#sheet.took + 1] = {
                by = model.factions[e.actors[1]].name, from = model.factions[e.actors[2]].name,
                place = model.systems[e.place].name, year = e.year, kind = e.kind,
            }
        end
    end
    for _, e in ipairs(index.joined[id] or {}) do
        if not upTo or e.id <= upTo or e.year == war.year then
            sheet.helpers[#sheet.helpers + 1] = {
                name = model.factions[e.actors[1]].name, with = model.factions[e.actors[2]].name,
            }
        end
    end
    return sheet
end

---The war an event belongs to, up the chain of its causes; nil when it belongs to none.
---@param model CivModel
---@param event CivEvent
---@return integer|nil
function Sheets.warOf(model, event)
    local e = event
    for _ = 1, 6 do
        if not e then return nil end
        local cause = e.cause and model.events[e.cause]
        if e.kind == "warDeclared" then
            local same = cause and cause.kind == "warDeclared" and cause.year == e.year
                and model.year - cause.year < WAR_CHAIN
            if not same then return e.id end
        elseif (e.kind == "succession" or e.kind == "coup") and not (cause and cause.kind ~= "warDeclared") then
            return nil
        end
        e = cause
    end
end

---@param sheet NewsSheet
---@param model CivModel
---@param e CivEvent
local function leadership(sheet, model, e)
    if e.kind == "succession" or e.kind == "coup" then
        local old = e.figures[2]
        local from = ledFrom(model, old)
        sheet.reign = from and e.year - from
        sheet.oldFate = model.figures[old].fate
        if from then sheet.office = inOffice(model, e.actors[1], from, e.year) end
        sheet.wars = nil
        return
    end
    local from = ledFrom(model, e.figures[1])
    sheet.reign = from and e.year - from
    for _, x in ipairs(e.kind == "assassination" and Past.index(model).suspected[e.figures[2]] or {}) do
        if x.id < e.id then
            local victim = model.figures[x.figures[1]]
            sheet.suspectedBefore = {
                year = math.floor(x.year), who = victim.given .. " " .. victim.family,
                of = model.factions[x.actors[1]].name,
            }
        end
    end
end

---What is special about a war that begins: a break not long ago, subjects who stay out, new or old leaders.
---@param sheet NewsSheet
---@param model CivModel
---@param e CivEvent
local function outbreak(sheet, model, e)
    local now = sheet.now
    sheet.out = {}
    for k, side in ipairs({ e.actors[1], e.actors[2] }) do
        local foe = e.actors[3 - k]
        local faction = model.factions[side]
        local born = faction.foundingEvent and model.events[faction.foundingEvent]
        if born and born.kind == "schism" and born.actors[2] == foe and now - born.year <= RECENT_BREAK then
            sheet.broke = {
                years = now - born.year, place = model.systems[born.place].name, first = k == 2,
            }
        end
        for _, subject in ipairs(model:subjectsOf(faction)) do
            if subject.id ~= foe and not model:atWar(subject.id, foe) then
                sheet.out[#sheet.out + 1] = { name = subject.name, of = faction.name }
            end
        end
    end
    -- Two leaders are old rivals only when both led their realms in an earlier war between them.
    local last = sheet.wars and sheet.wars[#sheet.wars - 1]
    local rulerA, rulerB = model.factions[e.actors[1]].ruler, model.factions[e.actors[2]].ruler
    local fromA, fromB = rulerA and ledFrom(model, rulerA), rulerB and ledFrom(model, rulerB)
    sheet.newA = fromA and now - fromA <= NEW_LEADER and now - fromA or nil
    sheet.rivals = last and fromA and fromB and fromA <= last.year and fromB <= last.year or nil
end

---What is known of a realm that is gone: who took its last station, how large it was, where it came from and who
---led it last.
---@param sheet NewsSheet
---@param model CivModel
---@param e CivEvent
local function downfall(sheet, model, e)
    local id, index = e.actors[1], Past.index(model)
    local faction, last, governed, fought = model.factions[id], nil, false, 0
    for _, other in ipairs(index.actor[id] or {}) do
        if other.id < e.id then
            if TAKES[other.kind] and other.actors[2] == id then last = other end
            governed = governed or other.kind == "conquest" or other.kind == "schism" or other.kind == "colony"
        end
    end
    for _, quarrel in ipairs(index.warsOf[id] or {}) do fought = fought + #quarrel.list end
    local most, year = 0, nil
    for _, count in ipairs(faction.census or {}) do
        if count.systems > most then most, year = count.systems, count.year end
    end
    local born = faction.foundingEvent and model.events[faction.foundingEvent]
    local rulers = Past.rulers(model, id, e.id)
    local rule = rulers[#rulers]
    sheet.fall = {
        -- One lost long before is not the last station.
        place = last and e.year - last.year <= 1 and model.systems[last.place].name or nil,
        by = last and model.factions[last.actors[1]].name, most = most, year = year, governed = governed or most > 0,
        wars = fought, from = born and born.kind == "schism" and born.actors[2] and model.factions[born.actors[2]].name or nil,
        led = rule and e.year - rule.from or nil,
    }
    sheet.K = sheet.K or rule and person(model, rule.id, sheet.now) or nil
end

---What a fight of the running game cost, and the name people gave it.
---@param sheet NewsSheet
---@param model CivModel
---@param e CivEvent
local function fight(sheet, model, e)
    local lost = e.lost or { e.magnitude, 0 }
    sheet.lostA, sheet.lostB, sheet.times = lost[1] or 0, lost[2] or 0, e.times
    local legend = e.legend and model.legends and model.legends[e.legend]
    sheet.battle = legend and legend.name and legend.name:gsub("^The ", "the ") or nil
end

---The war two realms are fighting now; nil when they are at peace.
---@param model CivModel
---@param a integer|nil
---@param b integer|nil
---@return integer|nil
function Sheets.warNow(model, a, b)
    if not a or not b or not model:atWar(a, b) then return nil end
    local quarrel = Past.index(model).wars[Past.pair(a, b)]
    return quarrel and quarrel.list[#quarrel.list].id
end

---The other events of the same story, short.
local function short(model, e, now)
    local function name(id) return id and model.factions[id].name end
    return {
        kind = e.kind, outcome = e.outcome, magnitude = e.magnitude, a = name(e.actors[1]), b = name(e.actors[2]),
        c = name(e.actors[3]), place = e.place and model.systems[e.place].name,
        who = person(model, e.figures[1], now),
    }
end

---@class NewsSheet
---@field id integer|string The event's id
---@field event string What kind of story it is: the desk that writes it
---@field outcome string|nil
---@field year integer
---@field now number The year it is written in
---@field magnitude number|nil
---@field A NewsRealm|nil The realm that acts
---@field B NewsRealm|nil The realm it happens to
---@field C NewsRealm|nil
---@field K NewsPerson|nil The person of the story
---@field F NewsPerson|nil The person beside them: the one before, or the one suspected
---@field RA NewsPerson|nil Who leads A
---@field RB NewsPerson|nil Who leads B
---@field P NewsPlace|nil
---@field war NewsWarSheet|nil
---@field wars table[]|nil The wars between A and B
---@field century integer|nil How many of them began in the last hundred years
---@field lastPeace number|nil How long the peace before the last one held
---@field near integer|nil Jumps from home to the nearest system of A or B
---@field dist integer|nil Jumps from home to the story
---@field also table[] The other events of the story
---@field fall table|nil What is known of a realm that is gone (`downfall`)
---@field named string|nil What people call the place of a deed since
---@field who string|nil The player whose deed it was
---@field lostA number|nil Ships A lost in the battle
---@field lostB number|nil
---@field times integer|nil How often it happened this year
---@field cause NewsCause|nil Why it happened
---@field battle string|nil The name people gave the battle

---The sheet of an event.
---@param model CivModel
---@param e CivEvent
---@param others CivEvent[]|nil The other events of its story
---@param now number The year it is written in
---@param jumps table<integer, integer>|nil Jumps from the reader's home (`Sheets.jumps`)
---@return NewsSheet
function Sheets.event(model, e, others, now, jumps)
    local a, b = e.actors[1], e.actors[2]
    local rulerA, rulerB = a and model.factions[a].ruler, b and model.factions[b].ruler
    local war = Sheets.warOf(model, e)
    if e.kind == "battle" or e.kind == "stationLost" then war = Sheets.warNow(model, a, b) end
    local sheet = {
        id = e.id, event = e.kind, outcome = e.outcome, year = math.floor(e.year), now = now, magnitude = e.magnitude,
        A = realm(model, a), B = realm(model, b), C = realm(model, e.actors[3]),
        K = person(model, e.figures[1], now), F = person(model, e.figures[2], now),
        RA = person(model, rulerA, now), RB = person(model, rulerB, now), P = place(model, e.place, jumps),
        cause = Causes.of(model, e),
        war = war and warSheet(model, war, now, e.id), wars = a and b and wars(model, a, b) or nil, also = {},
    }
    if sheet.wars then
        sheet.century = 0
        for _, x in ipairs(sheet.wars) do
            if now - x.year <= CENTURY then sheet.century = sheet.century + 1 end
        end
        local last = sheet.wars[#sheet.wars - 1]
        sheet.lastPeace = last and last.ended and sheet.wars[#sheet.wars].year - last.ended or nil
    end
    if e.kind == "succession" or e.kind == "coup" or e.kind == "assassination" or e.kind == "fallen" then
        leadership(sheet, model, e)
    elseif e.kind == "warDeclared" then
        outbreak(sheet, model, e)
    elseif e.kind == "battle" then
        fight(sheet, model, e)
    elseif e.kind == "extinction" then
        downfall(sheet, model, e)
    end
    sheet.who, sheet.station, sheet.good = e.who, e.site, e.good
    local named = e.who and e.legend and model.legends and model.legends[e.legend]
    sheet.named = named and named.notable and named.name:gsub("^The ", "the ") or nil
    if jumps then
        for _, system in ipairs(model.systems) do
            local away = system.owner and (system.owner == a or system.owner == b) and jumps[system.id]
            if away and (not sheet.near or away < sheet.near) then sheet.near = away end
        end
        sheet.dist = e.place and jumps[e.place] or sheet.near
    end
    for _, other in ipairs(others or {}) do
        if other.id < e.id or other.id > e.id and not LATER[other.kind] then sheet.also[#sheet.also + 1] = short(model, other, now) end
    end
    return sheet
end

---The sheet of something that happened in the running game and has no entry in the history.
---@param model CivModel
---@param facts { event: string, id: string, a: integer|nil, b: integer|nil, place: integer|nil, [string]: any } What
---the desk of `event` tells (`Desks.Live`); `a` and `b` are the realms, `place` the system
---@param now number
---@param jumps table<integer, integer>|nil
---@return NewsSheet
function Sheets.live(model, facts, now, jumps)
    local a, b = facts.a, facts.b
    local sheet = {}
    for key, value in pairs(facts) do sheet[key] = value end
    sheet.a, sheet.b, sheet.place = nil, nil, nil
    sheet.year, sheet.now, sheet.also = math.floor(now), now, {}
    sheet.A, sheet.B, sheet.P = realm(model, a), realm(model, b), place(model, facts.place, jumps)
    sheet.RA = person(model, a and model.factions[a].ruler, now)
    sheet.RB = person(model, b and model.factions[b].ruler, now)
    local war = Sheets.warNow(model, a, b)
    sheet.war = war and warSheet(model, war, now)
    sheet.dist = facts.place and jumps and jumps[facts.place] or nil
    return sheet
end

return Sheets

-- Design: doc/script/news.md ("What a story is made of")

---What the history knows about a realm, a person, a place or a quarrel, put together from its events, figures,
---remnants and legends. Everything is read up to one event (`upTo`), so a piece made again later tells the same
---past. Reads the model and changes nothing in it but its own index.
---@class NewsPast
local Past = {}

-- The events by which a commander takes a system or drives an enemy out of it.
local TAKES = { seizure = true, conquest = true }
-- The events that give a realm a new leader.
local RISES = { founding = true, schism = true, charter = true, succession = true, coup = true }
-- A battlefield that has not grown for this long is settled: its number will not change any more (years).
local SETTLED = 5

local function put(lists, key, value)
    if not key then return end
    local list = lists[key]
    if not list then
        list = {}
        lists[key] = list
    end
    list[#list + 1] = value
end

---The key of two realms, whichever is named first.
---@param a integer
---@param b integer
---@return string
function Past.pair(a, b) return math.min(a, b) .. ":" .. math.max(a, b) end

---@class NewsPastIndex
---@field order { a: integer, b: integer, list: CivEvent[] }[] All quarrels, the oldest first
---@field actor table<integer, CivEvent[]> A realm's events
---@field place table<integer, CivEvent[]> A system's events
---@field wars table<string, { a: integer, b: integer, list: CivEvent[] }> The wars of two realms, by their pair
---@field warsOf table<integer, { a: integer, b: integer, list: CivEvent[] }[]> A realm's quarrels, by its enemy
---@field ends table<integer, CivEvent> How a war ended, by the war
---@field taken table<integer, CivEvent[]> What changed hands in a war
---@field joined table<integer, CivEvent[]> The realms that joined a war
---@field suspected table<integer, CivEvent[]> The murders a person was suspected of
---@field births table<integer, CivEvent[]> The realms that broke away at a system
---@field battle table<integer, CivRemnant[]> A war's battlefields
---@field fieldAt table<integer, CivRemnant[]> A system's battlefields
---@field fieldsOf table<integer, CivRemnant[]> A realm's battlefields
---@field legend table<integer, Legend[]> A war's battles with a name
---@field legendAt table<integer, Legend[]> A system's battles with a name

---@param idx NewsPastIndex
---@param e CivEvent
local function addEvent(idx, e)
    for _, realm in ipairs(e.actors) do put(idx.actor, realm, e) end
    put(idx.place, e.place, e)
    if e.kind == "warDeclared" then
        local key = Past.pair(e.actors[1], e.actors[2])
        local quarrel = idx.wars[key]
        if not quarrel then
            quarrel = { a = math.min(e.actors[1], e.actors[2]), b = math.max(e.actors[1], e.actors[2]), list = {} }
            idx.wars[key] = quarrel
            idx.order[#idx.order + 1] = quarrel
            put(idx.warsOf, quarrel.a, quarrel)
            put(idx.warsOf, quarrel.b, quarrel)
        end
        quarrel.list[#quarrel.list + 1] = e
    elseif TAKES[e.kind] then
        put(idx.taken, e.cause, e)
    elseif (e.kind == "treaty" or e.kind == "warEnded") and e.cause then
        idx.ends[e.cause] = e
    elseif e.kind == "schism" and not e.outcome then
        put(idx.births, e.place, e)
    elseif e.kind == "allegiance" and e.outcome == "joined" then
        put(idx.joined, e.cause, e)
    elseif e.kind == "assassination" then
        put(idx.suspected, e.figures[2], e)
    end
end

-- Entries the index takes in between two pauses.
local SLICE = 200

---The model's index, brought up to its last event, remnant and legend. Kept with the model, never saved.
---@param model CivModel
---@param pause fun()|nil Called now and then, so that the first index of a long history can be made in slices;
---another caller may go on with it meanwhile
---@return NewsPastIndex
function Past.index(model, pause)
    local idx = model.past
    local legends = model.legends or {}
    if not idx or idx.events > #model.events or idx.from ~= model.legends then
        idx = {
            from = model.legends, events = 0, remnants = 0, legends = 0, order = {}, actor = {}, place = {}, wars = {},
            warsOf = {}, ends = {}, taken = {}, births = {}, joined = {}, suspected = {}, battle = {}, fieldAt = {},
            fieldsOf = {}, legend = {}, legendAt = {},
        }
        model.past = idx
    end
    while idx.events < #model.events do
        idx.events = idx.events + 1
        addEvent(idx, model.events[idx.events])
        if pause and idx.events % SLICE == 0 then pause() end
    end
    while idx.remnants < #model.remnants do
        idx.remnants = idx.remnants + 1
        local field = model.remnants[idx.remnants]
        if field.kind == "battlefield" then
            put(idx.battle, field.cause, field)
            put(idx.fieldAt, field.system, field)
            put(idx.fieldsOf, field.faction, field)
            if field.other ~= field.faction then put(idx.fieldsOf, field.other, field) end
        end
        if pause and idx.remnants % SLICE == 0 then pause() end
    end
    for id = idx.legends + 1, #legends do
        local legend = legends[id]
        if legend.kind == "battle" then
            put(idx.legend, legend.war, legend)
            put(idx.legendAt, legend.system, legend)
        end
    end
    idx.legends = #legends
    return idx
end

---Whether a realm was gone by the time the piece was made.
---@param model CivModel
---@param realm integer
---@param upTo integer
---@return boolean
function Past.gone(model, realm, upTo)
    local fell = model.factions[realm].fell
    return fell ~= nil and fell <= model.events[upTo].year
end

---The battlefields of a list that no longer grow.
---@param model CivModel
---@param fields CivRemnant[]|nil
---@param upTo integer
---@return CivRemnant[]
function Past.settled(model, fields, upTo)
    local out, now = {}, model.events[upTo].year
    for _, field in ipairs(fields or {}) do
        if field.last <= now - SETTLED then out[#out + 1] = field end
    end
    return out
end

---The largest battlefield of a list; nil when there is none.
---@param fields CivRemnant[]|nil
---@return CivRemnant|nil
function Past.largest(fields)
    local best
    for _, field in ipairs(fields or {}) do
        if not best or field.amount > best.amount then best = field end
    end
    return best
end

---The systems a realm held in a year: its last census at or before it.
---@param model CivModel
---@param realm integer
---@param year number
---@return integer|nil systems, integer|nil year The census year
function Past.held(model, realm, year)
    local systems, at
    for _, count in ipairs(model.factions[realm].census or {}) do
        if count.year <= year then systems, at = count.systems, count.year end
    end
    return systems, at
end

---The systems a realm holds today.
---@param model CivModel
---@param realm integer
---@return integer
function Past.now(model, realm)
    local n = 0
    for _, system in ipairs(model.systems) do
        if system.owner == realm then n = n + 1 end
    end
    return n
end

---A realm's place by size in a census year: 1 is the largest. `known` keeps the counts for the next call.
---@param model CivModel
---@param realm integer
---@param year integer
---@param known table<integer, integer[]>|nil The realms' sizes by census year, filled on the first call
---@return integer
function Past.rank(model, realm, year, known)
    known = known or {}
    if not next(known) then
        for _, faction in ipairs(model.factions) do
            for _, count in ipairs(faction.census or {}) do put(known, count.year, count.systems) end
        end
    end
    local mine, above = Past.held(model, realm, year) or 0, 0
    for _, systems in ipairs(known[year] or {}) do
        if systems > mine then above = above + 1 end
    end
    return above + 1
end

---@class NewsRule
---@field id integer The leader
---@field from number The year it began
---@field to number|nil The year it ended
---@field how string "founding", "schism", "charter", "coup" or the succession's outcome ("heir", …)
---@field event CivEvent

---A realm's leaders in order.
---@param model CivModel
---@param realm integer
---@param upTo integer
---@return NewsRule[]
function Past.rulers(model, realm, upTo)
    local out = {}
    for _, e in ipairs(Past.index(model).actor[realm] or {}) do
        if e.id <= upTo and e.actors[1] == realm and RISES[e.kind] and e.figures and e.figures[1] then
            out[#out + 1] = {
                id = e.figures[1], from = e.year, how = e.kind == "succession" and e.outcome or e.kind, event = e,
            }
        end
    end
    for i, rule in ipairs(out) do rule.to = out[i + 1] and out[i + 1].from or model.factions[realm].fell end
    return out
end

---@class NewsWar
---@field id integer
---@field from number
---@field to number|nil The year it ended; nil while it goes on
---@field by integer The realm that declared it
---@field over string|nil The goods it was fought over
---@field lost table<integer, number> Ships lost, by realm
---@field ships number Ships lost by both
---@field why string|nil Why it began (`Reasons.Why`)
---@field took CivEvent[] Systems conquered
---@field drove CivEvent[] Enemies driven out
---@field fields CivRemnant[]
---@field signed integer[]|nil The leaders who signed the peace

---The wars between two realms with their ends, their losses and what changed hands.
---@param model CivModel
---@param a integer
---@param b integer
---@param upTo integer
---@return NewsWar[]
function Past.wars(model, a, b, upTo)
    local idx, out = Past.index(model), {}
    local quarrel = idx.wars[Past.pair(a, b)]
    for _, e in ipairs(quarrel and quarrel.list or {}) do
        if e.id <= upTo then
            local war = {
                id = e.id, from = e.year, by = e.actors[1], over = e.outcome, why = e.why, lost = {}, ships = 0,
                took = {}, drove = {}, fields = {},
            }
            for _, t in ipairs(idx.taken[e.id] or {}) do
                local list = t.kind == "conquest" and war.took or war.drove
                list[#list + 1] = t
            end
            local ending = idx.ends[e.id]
            -- A war still on has no bill yet: its losses would grow after the piece is written.
            if ending and ending.id <= upTo then
                war.to = ending.year
                war.signed = ending.kind == "treaty" and ending.figures or nil
                war.fields = idx.battle[e.id] or {}
                for _, field in ipairs(war.fields) do
                    war.lost[field.faction] = (war.lost[field.faction] or 0) + (field.lostA or 0)
                    if field.other then war.lost[field.other] = (war.lost[field.other] or 0) + (field.lostB or 0) end
                end
                war.ships = (war.lost[a] or 0) + (war.lost[b] or 0)
            end
            out[#out + 1] = war
        end
    end
    return out
end

---@class NewsCommander
---@field id integer
---@field n integer Victories
---@field took integer Systems conquered
---@field capitals integer Capitals among them

---The people who won the most for a realm, the best first.
---@param model CivModel
---@param realm integer
---@param upTo integer
---@return NewsCommander[]
function Past.commanders(model, realm, upTo)
    local by, list = {}, {}
    for _, e in ipairs(Past.index(model).actor[realm] or {}) do
        if e.id <= upTo and TAKES[e.kind] and e.actors[1] == realm and e.figures[1] then
            local who = by[e.figures[1]]
            if not who then
                who = { id = e.figures[1], n = 0, took = 0, capitals = 0 }
                by[who.id] = who
                list[#list + 1] = who
            end
            who.n = who.n + 1
            if e.kind == "conquest" then
                who.took = who.took + 1
                if e.outcome == "capital" then who.capitals = who.capitals + 1 end
            end
        end
    end
    table.sort(list, function(p, q)
        if p.took ~= q.took then return p.took > q.took end
        if p.n ~= q.n then return p.n > q.n end
        return p.id < q.id
    end)
    return list
end

---@class NewsLife
---@field fights CivEvent[] Systems taken and enemies driven out
---@field took CivEvent[] Systems conquered
---@field foes table<integer, integer> Victories by the realm they were won against
---@field foeList integer[] Those realms, in the order they were met
---@field served integer[] The leaders whose wars the person fought in
---@field wars CivEvent[] Wars declared as leader
---@field deals CivEvent[] Treaties signed
---@field deeds CivEvent[] All of it
---@field rule NewsRule|nil The person's time as leader
---@field before NewsRule|nil The leader before
---@field after NewsRule|nil The leader after

---A person's life: what they led, whom they served, how they came to power and left it.
---@param model CivModel
---@param id integer
---@param upTo integer
---@return NewsLife
function Past.life(model, id, upTo)
    local person = model.figures[id]
    local life = {
        fights = {}, took = {}, foes = {}, foeList = {}, served = {}, wars = {}, deals = {}, deeds = {},
    }
    for _, deed in ipairs(person.deeds) do
        local e = model.events[deed]
        if e and e.id <= upTo then
            life.deeds[#life.deeds + 1] = e
            if TAKES[e.kind] and e.figures[1] == id then
                life.fights[#life.fights + 1] = e
                if e.kind == "conquest" then life.took[#life.took + 1] = e end
                local foe = e.actors[2]
                if not life.foes[foe] then life.foeList[#life.foeList + 1] = foe end
                life.foes[foe] = (life.foes[foe] or 0) + 1
            elseif e.kind == "warDeclared" and e.figures[1] == id then
                life.wars[#life.wars + 1] = e
            elseif e.kind == "warDeclared" and e.figures[2] == id then
                if life.served[#life.served] ~= e.figures[1] then
                    life.served[#life.served + 1] = e.figures[1]
                end
            elseif e.kind == "treaty" then
                life.deals[#life.deals + 1] = e
            end
        end
    end
    local rulers = Past.rulers(model, person.faction, upTo)
    for i, rule in ipairs(rulers) do
        if rule.id == id then life.rule, life.before, life.after = rule, rulers[i - 1], rulers[i + 1] end
    end
    return life
end

---@class NewsHand
---@field year number
---@field who integer The realm that held the system from then on
---@field from integer|nil The realm it had belonged to
---@field how "capital"|"war"|"born"|"settled"|"haven"|"outgrown"
---@field e CivEvent

---Who held a system, from the events that say so. Gaps in the record are left as gaps.
---@param model CivModel
---@param system integer
---@param upTo integer
---@return NewsHand[]
function Past.hands(model, system, upTo)
    local out = {}
    for _, e in ipairs(Past.index(model).place[system] or {}) do
        if e.id > upTo then break end
        local how
        if e.kind == "conquest" then
            how = e.outcome == "capital" and "capital" or "war"
        elseif e.kind == "schism" and e.outcome == nil then
            how = "born"
        elseif e.kind == "colony" and e.outcome == nil and out[1] and out[#out].who ~= e.actors[1] then
            how = "settled" -- again, after its first owner was gone
        elseif e.kind == "haven" and e.outcome == "realm" then
            how = "haven"
        elseif e.kind == "dominance" then
            how = "outgrown"
        end
        if how then
            local from = (how ~= "settled" and how ~= "haven") and e.actors[2] or nil
            out[#out + 1] = { year = e.year, who = e.actors[1], from = from, how = how, e = e }
        end
    end
    return out
end

---Whether a system changed hands by force.
---@param hand NewsHand
---@return boolean
function Past.byForce(hand) return hand.how == "capital" or hand.how == "war" end

return Past

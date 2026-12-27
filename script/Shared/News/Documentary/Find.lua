local Past = require("Shared.News.Past")

-- Design: doc/script/news.md ("Documentaries")

---Which subjects of a galaxy are worth a documentary: those with a beginning, a turn, a cost, and something left of
---it today. A subject's score is a plain sum, so a galaxy's best stories come out on top without being chosen by
---hand.
---@class NewsSubject
---@field kind "feud"|"realm"|"life"|"place"
---@field a integer The realm, person or system
---@field b integer|nil A feud's second realm
---@field score number
---@field arc string The shape of its story ("feud.kin", "life.seized", …): two alike are not told close together

local Find = {}

-- A quarrel needs this many wars, a realm this many systems, a person this many deeds and victories.
local FEUD_WARS, REALM_SYSTEMS, LIFE_DEEDS, LIFE_FIGHTS = 4, 12, 8, 5
-- What a story gets for each thing that makes it one.
local KIN, ALIVE, ONE_ALIVE, COUP, FATE = 6, 6, 2, 7, 5

---@param model CivModel
---@param upTo integer
---@param pause fun() Called between subjects: the search runs in slices
---@return NewsSubject[]
local function feuds(model, upTo, pause)
    local out = {}
    for _, quarrel in ipairs(Past.index(model).order) do
        if #quarrel.list >= FEUD_WARS then
            pause()
            local a, b = quarrel.a, quarrel.b
            local first, second = model.factions[a], model.factions[b]
            local wars = Past.wars(model, a, b, upTo)
            local took, ships, capitals = { [a] = 0, [b] = 0 }, 0, 0
            for _, war in ipairs(wars) do
                ships = ships + war.ships
                for _, e in ipairs(war.took) do
                    took[e.actors[1]] = took[e.actors[1]] + 1
                    if e.outcome == "capital" then capitals = capitals + 1 end
                end
            end
            local kin = first.foundingEvent and model.events[first.foundingEvent].actors[2] == b
                or second.foundingEvent and model.events[second.foundingEvent].actors[2] == a
            local over = Past.gone(model, a, upTo) or Past.gone(model, b, upTo)
            local left = first.alive and second.alive and ALIVE or (first.alive or second.alive) and ONE_ALIVE or 0
            out[#out + 1] = {
                kind = "feud", a = a, b = b, arc = kin and "feud.kin" or over and "feud.over" or "feud.alive",
                score = math.min(took[a], took[b]) * 1.5 + math.max(took[a], took[b]) * 0.5 + capitals * 2
                    + math.min(6, ships / 1200) + (kin and KIN or 0) + left - (#wars > 45 and 1 or 0),
            }
        end
    end
    return out
end

local function realms(model, upTo, pause)
    local out, sizes = {}, {}
    for _, realm in ipairs(model.factions) do
        local peak, year = 0, 0
        for _, count in ipairs(realm.census or {}) do
            if count.systems > peak then peak, year = count.systems, count.year end
        end
        if realm.fell and peak >= REALM_SYSTEMS then
            pause()
            local split = realm.foundingEvent and model.events[realm.foundingEvent].kind == "schism"
            local kids = 0
            for _, e in ipairs(Past.index(model).actor[realm.id]) do
                if e.kind == "schism" and e.actors[2] == realm.id and model.factions[e.actors[1]].alive then
                    kids = kids + 1
                end
            end
            out[#out + 1] = {
                kind = "realm", a = realm.id, arc = split and "realm.split" or "realm.first",
                score = peak * 0.35 + (split and 5 or 0) + (Past.rank(model, realm.id, year, sizes) == 1 and 4 or 0)
                    + math.min(4, kids * 2) + math.min(4, (realm.fell - realm.founded) / 300)
                    + (year - realm.founded > 150 and 3 or 0)
                    + ((Past.held(model, realm.id, realm.founded + 25) or 0) <= 4 and 1 or 0),
            }
        end
    end
    return out
end

local function lives(model, upTo, pause)
    local out = {}
    for _, person in ipairs(model.figures) do
        local life
        if person.died and #person.deeds >= LIFE_DEEDS then
            pause()
            life = Past.life(model, person.id, upTo)
        end
        if life and #life.fights >= LIFE_FIGHTS then
            local capitals = 0
            for _, e in ipairs(life.took) do
                if e.outcome == "capital" then capitals = capitals + 1 end
            end
            local rule, fate = life.rule, person.fate or ""
            local coup = rule and rule.how == "coup"
            local again = life.after and life.after.how == "coup"
            local violent = fate == "assassinated" or fate:find("^killed") or fate:find("^fell with")
            local years = rule and (rule.to or person.died) - rule.from or 0
            out[#out + 1] = {
                kind = "life", a = person.id,
                arc = not rule and "life.admiral" or not coup and "life.chosen" or again and "life.twice"
                    or "life.seized",
                score = math.min(6, #life.took) + capitals * 1.5 + math.min(5, #life.fights * 0.3)
                    + (coup and COUP or 0) + (violent and FATE or 0) + (coup and again and 3 or 0)
                    + math.min(3, years / 4),
            }
        end
    end
    return out
end

local function places(model, upTo, pause)
    local out = {}
    for _, system in ipairs(model.systems) do
        local hands = system.name and Past.hands(model, system.id, upTo)
        if hands and #hands > 0 then
            pause()
            local born, lost, ships, worst, home = 0, 0, 0, 0, {}
            for _, hand in ipairs(hands) do
                if hand.how == "born" then
                    born = born + 1
                    home[hand.who] = true
                end
                if hand.how == "capital" and home[hand.from] then lost = lost + 1 end
            end
            for _, field in ipairs(Past.index(model).fieldAt[system.id] or {}) do
                ships = ships + field.amount
                worst = math.max(worst, field.amount)
            end
            out[#out + 1] = {
                kind = "place", a = system.id, arc = born >= 3 and "place.born" or "place.many",
                score = math.min(8, #hands) * 0.8 + born * 2 + lost * 2 + math.min(6, ships / 400)
                    + math.min(6, worst / 150),
            }
        end
    end
    return out
end

---A galaxy's best subjects, at most `top` of each kind, the best of a kind first.
---@param model CivModel
---@param upTo integer The last event the pieces may know
---@param top integer
---@param pause fun()|nil Called between subjects, so that a long search can run in slices
---@return NewsSubject[]
function Find.all(model, upTo, top, pause)
    Past.index(model, pause)
    pause = pause or function() end
    local all = {}
    for _, search in ipairs({ feuds, realms, lives, places }) do
        local found = search(model, upTo, pause)
        table.sort(found, function(p, q)
            if p.score ~= q.score then return p.score > q.score end
            if p.a ~= q.a then return p.a < q.a end
            return (p.b or 0) < (q.b or 0)
        end)
        for i = 1, math.min(top, #found) do all[#all + 1] = found[i] end
    end
    return all
end

return Find

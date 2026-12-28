local Past = require("Shared.News.Past")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("Documentaries")

---A system and all who held it: the first people, the realms born and lost there, its worst day, and who lives
---there now.
local Place = {}

local whole, several = math.floor, Words.several

local BIRTHS = 3 -- realms founded here from which on the place is told as a cradle
local FIELD_SHIPS = 25 -- wrecks: below it a battle is not told
local PLAGUE = 0.3 -- millions dead: below it a plague is not told

---How rare it is that so many realms were founded in one place, as the start of a sentence.
local function rarity(model, system, births, upTo)
    local n = 0
    for place, list in pairs(Past.index(model).births) do
        if place ~= system then
            local seen = 0
            for _, e in ipairs(list) do
                if e.id <= upTo then seen = seen + 1 end
            end
            if seen >= births then n = n + 1 end
        end
    end
    if n == 0 then return "No other place has seen as many" end
    if n == 1 then return "Only one other place has seen as many" end
    if n <= 12 then return "Only " .. Words.num(n) .. " other places have seen as many" end
    return "Not many places can say that"
end

---Every realm the record knows as an owner of the system: those who took it, those who lost it, its settlers, and
---whose people a plague killed there.
---@param events CivEvent[] The system's own
---@return integer
local function ownersOf(story, events, upTo)
    local seen, n = {}, 0
    local function add(realm)
        if realm and not seen[realm] then seen[realm], n = true, n + 1 end
    end
    for _, hand in ipairs(story.hands) do
        add(hand.who)
        add(hand.from)
    end
    for _, e in ipairs(events) do
        if e.id <= upTo and (e.kind == "plague" or e.kind == "colony" and not e.outcome) then add(e.actors[1]) end
    end
    return n
end

---Who was born here, who lost it, and who took it most often.
local function hands(model, story)
    local born, lostTo, wins = {}, {}, {}
    story.born, story.lost, story.bornAt = born, {}, {}
    story.takers, story.taken, story.wins = 0, 0, 0
    local gone = {}
    for _, hand in ipairs(story.hands) do
        local who = hand.who
        if hand.how == "born" then
            born[#born + 1] = hand
            story.bornAt[who] = hand
        end
        if Past.byForce(hand) then
            story.taken = story.taken + 1
            if not wins[who] then story.takers = story.takers + 1 end
            wins[who] = (wins[who] or 0) + 1
            if wins[who] > story.wins then story.top, story.wins = who, wins[who] end
            -- A realm that lost its birthplace twice lost it once in this telling.
            if story.bornAt[hand.from] and not gone[hand.from] then
                gone[hand.from] = true
                story.lost[#story.lost + 1] = hand
                lostTo[who] = (lostTo[who] or 0) + 1
                if lostTo[who] > (lostTo[story.killer] or 0) or lostTo[who] == lostTo[story.killer]
                    and who < story.killer then
                    story.killer = who
                end
            end
        end
    end
    story.killed = story.killer and lostTo[story.killer] or 0
end

---@param model CivModel
---@param subject NewsSubject
---@param upTo integer
local function gather(model, subject, upTo)
    local id = subject.a
    local system, index = model.systems[id], Past.index(model)
    local story = { id = id, system = system, upTo = upTo, hands = Past.hands(model, id, upTo), plagues = {} }
    hands(model, story)
    story.flags = ownersOf(story, index.place[id] or {}, upTo)
    local first = story.hands[1]
    for _, e in ipairs(index.place[id] or {}) do
        if e.id > upTo then break end
        -- A second world settled here, or a system settled again after it was held, is not its beginning.
        local early = not story.colony and not (first and first.year < e.year)
        if e.kind == "colony" and not e.outcome and early then story.colony = e end
        if e.kind == "haven" and e.outcome == "rose" and early and not story.den then story.den = e end
        if e.kind == "plague" then
            story.plagues[#story.plagues + 1] = e
            if not story.plague or e.magnitude > story.plague.magnitude then story.plague = e end
        end
    end
    story.fields = Past.settled(model, index.fieldAt[id], upTo)
    story.field = Past.largest(story.fields)
    local ships = 0
    for _, field in ipairs(story.fields) do ships = ships + field.amount end
    story.facts = { X = id, taken = story.taken, born = #story.born, ships = Words.about(ships) }
    story.heads = { X = system.name, born = Words.words(#story.born) }
    return story
end

local function opening(t, story)
    local facts, field, births = story.facts, story.field, #story.born
    local great = field and field.amount >= 100 and field.faction and field.other and #story.hands >= 3
    local cold = t:cold(facts, great, "place.cold", great
        and { y = whole(field.year), n = Words.about(field.amount), P = field.faction, Q = field.other })
    story.cold = cold ~= nil
    if cold then return cold end
    local haven = story.hands[1] and story.hands[1].how == "haven"
    local open = t:para(facts)
    if births >= BIRTHS then
        open:add(haven, "place.open.haven")
        open:add(not haven, "place.open.born", { rare = rarity(t.model, story.id, births, story.upTo) })
    else
        open:add(story.taken >= 3, "place.open")
        open:add(story.taken < 3, "place.open.quiet")
    end
    return open
end

---The first people, and the first time it changed hands.
local function beginning(t, story, chapters)
    local colony, den, first = story.colony, story.den, story.hands[1]
    local haven = first and first.how == "haven"
    local start = t:para(story.facts)
    if colony then
        start:add(colony.actors[1], "place.first", { F = colony.actors[1], y = whole(colony.year) })
    elseif den then
        start:add(haven, "place.first.haven",
            { y = whole(den.year), y2 = first and whole(first.year), W = first and first.who })
        start:add(not haven, "place.first.den", { y = whole(den.year) })
    else
        start:add(true, "place.first.none")
    end
    local change = haven and story.hands[2] or not haven and first or nil
    if change and colony and change.year - colony.year > 40 then
        -- "Nothing happened": only when no other event of the place lies between.
        local quiet = true
        for _, e in ipairs(Past.index(t.model).place[story.id]) do
            if e.id > colony.id and e.id < change.e.id then quiet = false end
        end
        start:add(quiet, "place.quiet", { n = whole(change.year - colony.year) })
    end
    local after = t:para(story.facts)
    if change then
        local more = {
            W = change.who, V = change.from, y = whole(change.year), K = change.e.figures and change.e.figures[1],
        }
        after:add(change.how == "born", "place.h1.born", more)
        after:add(Past.byForce(change), "place.h1.war", more)
        after:add(change.how == "outgrown", "place.h1.out", more)
    end
    t.chapter(chapters, t:head("place.c1", story.heads), { start, after })
end

---The realms founded here that lost it again, as a pattern.
local function pattern(t, story, para)
    local lost, born = story.lost, #story.born
    local short
    for _, hand in ipairs(lost) do
        local birth = story.bornAt[hand.from]
        local n = hand.year - birth.year
        if not short or n < short.n then short = { n = n, who = hand.from, by = hand.who, y = birth.year } end
    end
    local killed = story.killed
    local always = killed >= 3 and killed == #lost
    local more = {
        e = #lost, b = born, T = story.killer, k = killed, S1 = short.who, by = short.by, y = whole(short.y),
        n = Words.years(math.max(1, short.n)),
    }
    para:add(#lost == born, "place.pattern.all", more)
    para:add(#lost < born, "place.pattern", more)
    para:add(always, "place.killer.all", more)
    para:add(killed >= 2 and not always, "place.killer", more)
    para:add(true, "place.short", more)
    return short.who
end

---One of the realms born here in full: the one that held it longest and still lost it. Not the one `told` already.
local function tale(t, story, told)
    local best
    for _, hand in ipairs(story.lost) do
        local birth = story.bornAt[hand.from]
        local n = hand.year - birth.year
        if hand.from ~= told and (not best or n > best.n) then
            best = { n = n, who = hand.from, birth = birth, lost = hand }
        end
    end
    local para = t:para(story.facts)
    if not best then return para end
    story.tale = best
    local birth, lost = best.birth, best.lost
    local fell = Past.gone(t.model, best.who, story.upTo) and t.model.factions[best.who].fell
    local wait = fell and fell - lost.year
    local more = {
        R1 = best.who, y = whole(birth.year), K = birth.e.figures[1], V = birth.from, n = whole(best.n),
        z = whole(lost.year), Z = lost.e.figures[1], T = lost.who, late = wait and math.max(2, whole(wait + 0.5)),
        lifetime = best.n >= 80,
    }
    para:add(true, "place.tale", more)
    para:add(true, "place.tale.end", more)
    para:add(wait and wait < 1.5, "place.tale.fell", more)
    para:add(wait and wait >= 1.5, "place.tale.late", more)
    return para
end

---Whether a plague between two changes names an owner the record of changes doesn't know.
---@param from NewsHand
---@param to NewsHand
---@return boolean
local function anotherOwner(story, from, to)
    for _, e in ipairs(story.plagues) do
        if e.year >= from.year and e.year < to.year and e.actors[1] ~= from.who then return true end
    end
    return false
end

---The longest time in one hand that ended, unless it was told already.
local function longPeace(t, story)
    local all, para, best = story.hands, t:para(story.facts), nil
    for i = 1, #all - 1 do
        local n = all[i + 1].year - all[i].year
        if (not best or n > best.n) and not anotherOwner(story, all[i], all[i + 1]) then
            best = { n = n, who = all[i].who, from = all[i].year, to = all[i + 1].year }
        end
    end
    para:add(best and best.n >= 100 and #all >= 4 and not (story.tale and best.who == story.tale.who), "place.long",
        best and { a = whole(best.from), b = whole(best.to), n = whole(best.n) })
    return para
end

local function middle(t, story, chapters)
    local main, told = t:para(story.facts), nil
    local cradle = #story.lost >= 2
    local one
    if cradle then
        told = pattern(t, story, main)
        one = tale(t, story, told)
    elseif story.taken >= 3 then
        main:add(story.wins >= 2, "place.taken", { T = story.top, k = story.wins })
        main:add(story.wins < 2, "place.taken.each", { n = story.takers })
    end
    local peace = longPeace(t, story)
    t.chapter(chapters, t:head(cradle and "place.c2" or "place.c2b", story.heads), { main, one or t:para({}), peace })
end

---How many flags it has seen, whose came most often, and the last one who took it by force.
local function flags(t, story, chapters)
    local para = t:para(story.facts)
    para:add(story.flags >= 4, "place.flags", { n = story.flags })
    if story.wins >= 3 then
        local first, last
        for _, hand in ipairs(story.hands) do
            if hand.who == story.top and Past.byForce(hand) then first, last = first or hand, hand end
        end
        para:add(true, "place.top",
            { T = story.top, k = story.wins, a = whole(first.year), b = whole(last.year) })
    end
    local all = story.hands
    local last, before = all[#all], all[#all - 1]
    local told = story.tale and story.tale.lost == last
    if #all >= 3 and Past.byForce(last) and not told and last.e.figures and last.e.figures[1] then
        local held = whole(last.year - before.year)
        local more = { y = whole(last.year), K = last.e.figures[1], W = last.who, V = last.from, n = held }
        para:add(true, "place.last", more)
        para:add(before.who == last.from and held >= 2, "place.last.held", more)
    end
    t.chapter(chapters, t:head("place.c25", story.heads), { para })
end

---The largest battle fought here, and the worst plague.
local function worstDay(t, story, chapters)
    local battle, sick, field = t:para(story.facts), t:para(story.facts), story.field
    if field and field.amount >= FIELD_SHIPS then
        local legend
        for _, l in ipairs(Past.index(t.model).legendAt[story.id] or {}) do
            if l.remnant == field.id and l.name then legend = l end
        end
        local lostA, lostB = field.lostA or 0, field.lostB or 0
        local short = field.last - field.year < 1.5
        local more = {
            A = field.faction, B = field.other, y = whole(field.year), y2 = whole(field.last),
            n = Words.about(field.amount), big = lostA >= lostB and field.faction or field.other,
            more = Words.about(math.max(lostA, lostB)), wars = #story.fields,
            battle = legend and legend.name:gsub("^The ", "the ") or nil,
        }
        battle:add(story.cold, "place.battle.cold", more)
        battle:add(not story.cold and short, "place.battle", more)
        battle:add(not story.cold and not short, "place.battle.long", more)
        battle:add(legend, "place.battle.name", more)
        battle:add(math.max(lostA, lostB) >= field.amount * 0.55, "place.battle.side", more)
        battle:add(#story.fields >= 5, "place.battle.all", more)
    end
    local plague = story.plague
    sick:add(plague and plague.magnitude >= PLAGUE, "place.plague",
        plague and { y = whole(plague.year), n = Words.people(plague.magnitude) })
    t.chapter(chapters, t:head("place.c3", story.heads), { battle, sick })
end

---What became of the realms born here.
local function children(t, story, para)
    local model, births = t.model, #story.born
    if births < BIRTHS then return end
    local alive, one = 0, nil
    for _, hand in ipairs(story.born) do
        if model.factions[hand.who].alive then alive, one = alive + 1, one or hand.who end
    end
    if alive == 1 then
        local n = Past.now(model, one)
        local here = "but this is not one of them"
        if story.system.owner == one then here = n == 1 and "and this is it" or "and this is one of them" end
        para:add(true, "place.now.one", { b = births, N = one, n = several(n, "system", "systems"), here = here })
    end
    para:add(alive == 0, "place.now.dead", { b = births })
    para:add(alive > 1, "place.now.alive", { b = births, a = alive })
end

---Who lives here now, in the galaxy of today.
local function today(t, story, chapters)
    local model, system, para = t.model, story.system, t:para(story.facts)
    local owner, last = system.owner, story.hands[#story.hands]
    para:add(owner, "place.now", owner and {
        O = owner, n = several(whole(system.stations + 0.5), "station", "stations"), pop = Words.people(system.pop),
    })
    para:add(not owner, "place.now.none")
    if owner and last and last.who == owner then
        local since = model.year - last.year
        local more = { y = whole(last.year), n = whole(since) }
        para:add(since >= 40, "place.now.since", more)
        para:add(since < 40, "place.now.new", more)
    end
    children(t, story, para)
    para:add(story.wins >= 3 and not model.factions[story.top].alive, "place.top.gone", { T = story.top })
    -- What stands on record is the battle, not the wrecks: say only that the place can be seen.
    para:add(story.field and story.field.amount >= FIELD_SHIPS, "place.now.field")
    t.chapter(chapters, t:head("place.c4", story.heads), { para })
end

---@param t NewsTeller
---@param subject NewsSubject
---@param upTo integer
---@return NewsPiece
function Place.tell(t, subject, upTo)
    local story, chapters = gather(t.model, subject, upTo), {}
    local title = t:head(#story.born >= BIRTHS and "place.title.born" or "place.title", story.heads)
    local open = opening(t, story)
    beginning(t, story, chapters)
    middle(t, story, chapters)
    flags(t, story, chapters)
    worstDay(t, story, chapters)
    t.last = true
    today(t, story, chapters)
    return { title = title, open = open:text(), chapters = chapters, place = story.id, realms = {} }
end

return Place

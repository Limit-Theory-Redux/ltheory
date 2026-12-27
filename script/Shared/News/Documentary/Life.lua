local Past = require("Shared.News.Past")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("Documentaries")

---The life of an admiral or a leader who is dead: the first command, the great day, power, the end, and what is
---left. The history knows no gender: a name, "the admiral", or the title.
local Life = {}

local whole, several = math.floor, Words.several

---@param model CivModel
---@param subject NewsSubject
---@param upTo integer
local function gather(model, subject, upTo)
    local id = subject.a
    local person = model.figures[id]
    local life = Past.life(model, id, upTo)
    local story = {
        id = id, person = person, life = life, realm = person.faction, upTo = upTo, rule = life.rule, caps = {},
        ended = 0, served = {}, knew = {}, rank = 1,
    }
    -- A coup in the history follows a leader's death: with no heir, someone takes power by force.
    story.seized = life.rule and life.rule.how == "coup"
    story.again = life.after and life.after.how == "coup"
    for _, e in ipairs(life.took) do
        if e.outcome == "capital" then
            story.caps[#story.caps + 1] = e
            local fell = model.factions[e.actors[2]].fell
            if fell and fell >= e.year - 0.01 and fell - e.year < 1.5 then story.ended = story.ended + 1 end
            if not story.cap or e.magnitude > story.cap.magnitude then story.cap = e end
        end
    end
    for _, who in ipairs(Past.commanders(model, person.faction, upTo)) do
        if who.n > #life.fights then story.rank = story.rank + 1 end
    end
    for _, ruler in ipairs(life.served) do
        if ruler ~= id and not story.knew[ruler] then
            story.knew[ruler] = true
            story.served[#story.served + 1] = ruler
        end
    end
    story.facts = {
        K = id, R = person.faction, born = whole(person.born), died = whole(person.died),
        title = Words.leader(model.factions[person.faction].name), age = whole(person.died - person.born),
    }
    local caps = Words.num(#story.caps)
    story.heads = {
        K = person.given .. " " .. person.family, F = person.family, caps = caps, Caps = Words.cap(caps),
        ruled = life.rule ~= nil,
    }
    return story
end

local function ageIn(story, year) return whole(year - story.person.born) end

---@param story table
---@return string
local function titleSlot(story)
    if story.seized then return story.again and "life.title.both" or "life.title.seized" end
    return #story.caps >= 2 and "life.title.caps" or "life.title"
end

local function opening(t, story)
    local cap, fights = story.cap, story.life.fights
    local cold = t:cold(story.facts, cap, "life.cold", cap
        and { y = whole(cap.year), X = cap.place, F = cap.actors[2] })
    story.cold = cold ~= nil
    if cold then return cold end
    local more = { n = #fights }
    if story.seized then
        more.years = #fights > 0 and math.max(1, whole(story.rule.from - fights[1].year)) or 0
        return t:para(story.facts):add(true, "life.open.seized", more)
    end
    return t:para(story.facts):add(true, story.rule and "life.open.led" or "life.open.adm", more)
end

---The realm's wars in the person's years, and how many of them the person won something in.
local function warsShared(t, story, from, to)
    local wars, own, seen = 0, 0, {}
    for _, quarrel in ipairs(Past.index(t.model).warsOf[story.realm] or {}) do
        for _, e in ipairs(quarrel.list) do
            if e.year >= from - 1 and e.year <= to then wars = wars + 1 end
        end
    end
    for _, e in ipairs(story.life.fights) do
        if e.cause and not seen[e.cause] then
            seen[e.cause] = true
            own = own + 1
        end
    end
    return wars, own
end

local function firstCommand(t, story, chapters)
    local fights = story.life.fights
    local first, last = fights[1], fights[#fights]
    local start, career = t:para(story.facts), t:para(story.facts)
    local size = Past.held(t.model, story.realm, story.person.born)
    start:add(size, "life.born", size and { n = several(size, "system", "systems") })
    start:add(true, "life.silent",
        { X = first.place, y = whole(first.year), a = ageIn(story, first.year), F = first.actors[2] })
    career:add(true, "life.many", {
        span = math.max(1, whole(last.year - first.year)), n = #fights - 1,
        k = several(#story.life.took, "system", "systems"),
    })
    local rank = story.rank
    career:add(rank == 1, "life.top")
    career:add(rank >= 2 and rank <= 5, "life.top5",
        { b = rank == 2 and "one commander" or Words.num(rank - 1) .. " commanders" })
    local wars, own = warsShared(t, story, first.year, last.year)
    career:add(wars >= 4 and own >= 2, "life.wars", { n = wars })
    career:add(last.year > first.year + 5, "life.last",
        { X = last.place, y = whole(last.year), a = ageIn(story, last.year) })
    t.chapter(chapters, t:head("life.c1", story.heads), { start, career })
end

---The greatest victory: a capital taken.
local function greatDay(t, story)
    local model, cap, para = t.model, story.cap, t:para(story.facts)
    if not cap then return para end
    local foe = model.factions[cap.actors[2]]
    local fell = foe.fell and foe.fell >= cap.year - 0.01 and foe.fell - cap.year < 1.5
    local leader -- the enemy's leader, when they died with it
    for i = cap.id, math.min(#model.events, cap.id + 80) do
        local e = model.events[i]
        if e.cause == cap.id and e.kind == "fallen" and e.outcome == "leader" then leader = e.figures[1] end
    end
    local more = { y = whole(cap.year), X = cap.place, F = cap.actors[2], a = ageIn(story, cap.year) }
    para:add(story.cold, "life.cap.cold", more)
    para:add(not story.cold, "life.cap", more)
    para:add(fell, "life.cap.fell", { F = cap.actors[2], n = foe.fell and whole(foe.fell - foe.founded) })
    para:add(not fell and leader, "life.cap.leader", { J = leader })
    para:add(not fell and not leader, "life.cap.moved", { F = cap.actors[2] })
    local others = story.ended - (fell and 1 or 0)
    para:add(#story.caps >= 2, "life.cap.more", { k = #story.caps })
    para:add(#story.caps >= 2 and others >= 1, "life.cap.ended", { n = story.ended })
    return para
end

---Whom the person fought most, and for whom.
local function enemies(t, story)
    local life, para = story.life, t:para(story.facts)
    local foe, most = nil, 0
    for _, realm in ipairs(life.foeList) do
        if life.foes[realm] > most then foe, most = realm, life.foes[realm] end
    end
    para:add(most >= 3 and #life.foeList >= 2, "life.foe", { F = foe, n = most })
    para:add(#life.foeList >= 4, "life.foes", { k = #life.foeList })
    para:add(#story.served >= 2, "life.served", { n = #story.served })
    return para
end

---What the victories were worth: how long each prize was kept, as far as the record shows who took it next.
local function worth(t, story)
    local para, took = t:para(story.facts), story.life.took
    local short, long
    for _, e in ipairs(took) do
        for _, hand in ipairs(Past.hands(t.model, e.place, story.upTo)) do
            if hand.e.id > e.id then
                if hand.from == story.realm then
                    local kept = { n = hand.year - e.year, e = e, next = hand }
                    if not short or kept.n < short.n then short = kept end
                    if not long or kept.n > long.n then long = kept end
                end
                break
            end
        end
    end
    if #took < 2 or not short or short.n < 1 then return para end
    local seen = short.next.year < story.person.died
    local more = {
        X = short.e.place, n = Words.years(math.max(1, short.n)), T = short.next.who, y = whole(short.next.year),
        y0 = whole(short.e.year),
    }
    para:add(seen, "life.worth", more)
    para:add(not seen, "life.worth.later", more)
    para:add(long.e.place ~= short.e.place and long.n >= 60, "life.worth.long", { X = long.e.place, n = whole(long.n) })
    return para
end

---How the person came to lead the realm.
local function toPower(t, story)
    local rule, before, para = story.rule, story.life.before, t:para(story.facts)
    local more = {
        y = whole(rule.from), a = ageIn(story, rule.from), J = before and before.id,
        len = before and Words.years(math.max(1, rule.from - before.from)),
    }
    if not story.seized then return para:add(true, "life.chosen", more) end
    local cap = story.cap
    para:add(before, "life.seize", more)
    para:add(cap and whole(cap.year) == whole(rule.from), "life.seize.year", { X = cap and cap.place })
    para:add(before and story.knew[before.id], "life.seize.knew", more)
    para:add(before and before.how == "coup", "life.seize.old", more)
    return para
end

---What the person did with it.
local function inPower(t, story)
    local rule, life, para = story.rule, story.life, t:para(story.facts)
    local wars, deals, broke = 0, 0, nil
    for _, e in ipairs(life.wars) do wars = wars + (e.year >= rule.from and 1 or 0) end
    for _, e in ipairs(life.deals) do deals = deals + (e.year >= rule.from and 1 or 0) end
    for _, e in ipairs(life.deeds) do
        if e.kind == "schism" and e.figures[2] == story.id then broke = broke or e end
    end
    local more = {
        n = deals, w = wars == 1 and "one war" or Words.num(wars) .. " wars",
        len = Words.years(math.max(1, (rule.to or story.person.died) - rule.from)),
    }
    para:add(deals >= 3 and wars == 0, "life.rule.peace", more)
    para:add(deals >= 2 and wars > 0, "life.rule.both", more)
    para:add(deals < 2 and wars >= 2, "life.rule.war", more)
    para:add(deals < 3 and wars == 0 or deals < 2 and wars == 1, "life.rule.quiet", more)
    para:add(broke, "life.rule.left", broke and { y = whole(broke.year), X = broke.place })
    local now = Past.held(t.model, story.realm, rule.from)
    local before = Past.held(t.model, story.realm, life.fights[1].year)
    if now and before then
        para:add(true, now == before and "life.rule.size.same" or "life.rule.size",
            { p = before, q = several(now, "system", "systems") })
    end
    return para
end

---The death, and who came next.
local function ending(t, story)
    local model, fate, after, para = t.model, story.person.fate or "", story.life.after, t:para(story.facts)
    local killed, fell = fate:match("^killed at (.+)"), fate:find("^fell with")
    local natural = not killed and not fell and fate ~= "assassinated"
    para:add(killed, "life.killed", { place = killed })
    para:add(fell, "life.fell")
    para:add(fate == "assassinated", "life.murdered")
    para:add(natural and #story.life.fights >= 4, "life.died")
    para:add(natural and #story.life.fights < 4, "life.died2")
    if not after then return para end
    local years = after.to and after.to - after.from
    local more = { N = after.id, n = years and Words.years(math.max(1, years)) }
    if story.again then
        local own = false
        for _, ruler in ipairs(Past.life(model, after.id, story.upTo).served) do own = own or ruler == story.id end
        para:add(story.seized, "life.again", more)
        para:add(not story.seized, "life.again1", more)
        para:add(own, "life.again.own", more)
        para:add(years and math.max(1, whole(years)) <= 6, "life.again.short",
            { N = after.id, n = years and Words.years(math.max(1, whole(years))) })
    else
        para:add(after.how == "heir", "life.heir", more)
        para:add(years and years >= 1 and whole(after.to) <= whole(model.events[story.upTo].year), "life.heir.years",
            more)
    end
    return para
end

---What is left of the realm, the prizes and the enemies, in the galaxy of today.
local function today(t, story)
    local model, para = t.model, t:para(story.facts)
    local realm, life = model.factions[story.realm], story.life
    local gone = realm.fell and realm.fell - story.person.died
    if gone then
        para:add(gone >= 0.5 and gone <= 150, "life.now.gone",
            { n = Words.years(math.max(1, gone)), y = whole(realm.fell) })
        para:add(gone > 150, "life.now.gone2", { n = whole(gone), y = whole(realm.fell) })
    end
    if realm.alive then
        para:add(true, "life.now.alive", { n = several(Past.now(model, story.realm), "system", "systems") })
    end
    local prizes, kept = #life.took, 0
    for _, e in ipairs(life.took) do
        if model.systems[e.place].owner == story.realm then kept = kept + 1 end
    end
    if realm.alive and prizes >= 2 then
        local more = { k = prizes, n = kept, are = kept == 1 and "is" or "are" }
        para:add(kept == 0, "life.now.none", more)
        para:add(kept == prizes, "life.now.all", more)
        para:add(kept >= 1 and kept < prizes, "life.now.kept", more)
    end
    local still = 0
    for _, foe in ipairs(life.foeList) do
        if model.factions[foe].alive then still = still + 1 end
    end
    if #life.foeList >= 3 then
        local more = { k = #life.foeList, n = still, are = still == 1 and "is" or "are" }
        para:add(still >= 1, "life.now.foes", more)
        para:add(still == 0, "life.now.foes0", more)
    end
    local show = story.cap or life.took[1] or life.fights[1]
    local owner = model.systems[show.place].owner
    local more = { X = show.place, O = owner }
    para:add(owner and owner ~= story.realm, "life.now.place", more)
    para:add(owner == story.realm, "life.now.place2", more)
    para:add(not owner, "life.now.place3", more)
    story.place = show.place
    return para
end

---@param t NewsTeller
---@param subject NewsSubject
---@param upTo integer
---@return NewsPiece
function Life.tell(t, subject, upTo)
    t.hero = subject.a
    local story, chapters = gather(t.model, subject, upTo), {}
    local title = t:head(titleSlot(story), story.heads)
    local open = opening(t, story)
    firstCommand(t, story, chapters)
    t.chapter(chapters, t:head(story.cap and "life.c2" or "life.c2.none", story.heads),
        { greatDay(t, story), enemies(t, story), worth(t, story) })
    if story.rule then
        t.chapter(chapters, t:head("life.c3", story.heads), { toPower(t, story), inPower(t, story) })
    end
    local death = ending(t, story)
    t.last = true
    t.chapter(chapters, t:head("life.c4", story.heads), { death, today(t, story) })
    return {
        title = title, open = open:text(), chapters = chapters, place = story.place, realms = { story.realm },
    }
end

return Life

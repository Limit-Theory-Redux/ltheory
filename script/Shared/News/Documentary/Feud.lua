local Past = require("Shared.News.Past")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("Documentaries")

---A quarrel between two realms: how it began, how often it came back, the place both wanted, the worst war, the
---turn, the bill, and what is left of it.
local Feud = {}

local whole, several, times = math.floor, Words.several, Words.times

-- A quarrel this large in one place, or this old, is a chapter of its own.
local SPOT_FIGHTS = 4
local LONG_SPAN = 150 -- years
local WAR_SHIPS = 60 -- ships lost: below it a war is not called the worst
local FIELD_SHIPS = 25 -- wrecks: below it nothing is left to see

---The realm that broke away from the other, and the other; nil when neither did.
local function childOf(model, a, b)
    for _, p in ipairs({ { a, b }, { b, a } }) do
        local founding = model.factions[p[1]].foundingEvent
        local e = founding and model.events[founding]
        if e and e.kind == "schism" and e.actors[2] == p[2] then return p[1], p[2] end
    end
end

-- What a war was about when it was no good (`Reasons.Why`).
local REASONS = {
    lost = "a system it had lost and wanted back", border = "the border between them", sworn = "an oath of loyalty",
    grudge = "an old score between the leaders", word = "a broken oath", free = "a freedom only just won",
}

---Adds up the wars: who began them, what they took, and where they were fought.
local function sum(model, story)
    local a, b, wars = story.a, story.b, story.wars
    local by, took, signers = { [a] = 0, [b] = 0 }, { [a] = 0, [b] = 0 }, { [a] = {}, [b] = {} }
    local spots, spotOf, taken, fields, gaps, ships, overGoods, reasons = {}, {}, {}, {}, {}, 0, 0, 0
    for i, war in ipairs(wars) do
        by[war.by] = by[war.by] + 1
        ships = ships + war.ships
        if not story.worst or war.ships > story.worst.ships then story.worst, story.worstAt = war, i end
        if war.over then overGoods = overGoods + 1 end
        reasons = reasons + ((war.over or war.why) and 1 or 0)
        for _, field in ipairs(war.fields) do fields[#fields + 1] = field end
        for _, e in ipairs(war.took) do
            took[e.actors[1]] = took[e.actors[1]] + 1
            taken[#taken + 1] = e
        end
        for _, list in ipairs({ war.took, war.drove }) do
            for _, e in ipairs(list) do
                local spot = spotOf[e.place]
                if not spot then
                    spot = { id = e.place, n = 0, [a] = 0, [b] = 0 }
                    spotOf[e.place] = spot
                    spots[#spots + 1] = spot
                end
                spot.n = spot.n + 1
                spot[e.actors[1]] = spot[e.actors[1]] + 1
            end
        end
        for _, who in ipairs(war.signed or {}) do
            local signed = signers[model.figures[who].faction]
            if signed then signed[who] = true end
        end
        if wars[i + 1] and war.to then gaps[#gaps + 1] = wars[i + 1].from - war.to end
    end
    table.sort(taken, function(p, q) return p.id < q.id end)
    table.sort(gaps)
    table.sort(spots, function(p, q)
        if p.n ~= q.n then return p.n > q.n end
        return p.id < q.id
    end)
    story.by, story.took, story.signers = by, took, signers
    story.spot, story.taken, story.fields, story.gaps = spots[1], taken, fields, gaps
    story.ships, story.overGoods, story.reasons = ships, overGoods, reasons
    story.rich = took[a] >= took[b] and a or b
    story.poor = story.rich == a and b or a
end

---How it ended, when one of the two is gone: the realm that fell first, the one that stayed, and the battle that
---ended it when the other won it.
local function ending(model, story, upTo)
    local a, b = story.a, story.b
    local gone = Past.gone(model, b, upTo) and b or Past.gone(model, a, upTo) and a or nil
    if gone == b and Past.gone(model, a, upTo) and model.factions[a].fell < model.factions[b].fell then gone = a end
    if not gone then return end
    story.gone, story.alive = gone, gone == a and b or a
    for i = #story.taken, 1, -1 do
        local e = story.taken[i]
        if e.actors[2] == gone and math.abs(e.year - model.factions[gone].fell) < 1.5 then
            story.final = e
            return
        end
    end
end

---The realm that attacked most and won nothing.
local function inVain(story)
    local n = #story.wars
    for _, p in ipairs({ { story.a, story.b }, { story.b, story.a } }) do
        local began = story.by[p[1]]
        if n >= 5 and began >= n * 0.6 and began < 100 and story.took[p[1]] == 0 and story.took[p[2]] >= 3 then
            return p[1]
        end
    end
end

---@param model CivModel
---@param subject NewsSubject
---@param upTo integer
local function gather(model, subject, upTo)
    local a, b = subject.a, subject.b
    local child, mother = childOf(model, a, b)
    if child then a, b = child, mother end
    local wars = Past.wars(model, a, b, upTo)
    local story = {
        a = a, b = b, child = child, mother = mother, wars = wars, first = wars[1], last = wars[#wars],
    }
    sum(model, story)
    ending(model, story, upTo)
    story.vain = inVain(story)
    local first, last = story.first, story.last
    story.facts = {
        A = a, B = b, n = #wars, y0 = whole(first.from), yn = whole(last.from),
        span = whole(last.from) - whole(first.from),
    }
    story.heads = {
        A = Words.stem(model.factions[a].name),
        B = Words.stem(model.factions[b].name),
        n = #wars > 3 and #wars < 100 and Words.words(#wars) or nil,
        k = story.vain and Words.words(story.by[story.vain]) or nil,
        wars = several(#wars, "war", "wars"),
    }
    return story
end

local function titleSlot(story)
    if story.final and story.child and story.gone == story.mother then return "feud.title.child" end
    if story.final then return "feud.title.final" end
    if story.vain then return "feud.title.vain" end
    if #story.wars > 12 and not story.gone then return "feud.title.alive" end
    return "feud.title"
end

local function opening(t, story, upTo)
    local facts, worst, at, n = story.facts, story.worst, story.worstAt, #story.wars
    local great = n >= 4 and worst.ships >= 200 and worst.to and at > 1 and at < n
    local cold = t:cold(facts, great, "feud.cold",
        { y = whole(worst.from), ships = Words.about(worst.ships), nth = Words.ord(at) })
    story.cold = cold ~= nil
    if cold then return cold end
    local long = facts.span > LONG_SPAN
    local open = t:para(facts)
    open:add(story.child, "feud.open.child")
    open:add(not story.child, "feud.open")
    open:add(not story.gone and long, "feud.open.old", { ago = whole(t.model.events[upTo].year) - facts.y0 })
    open:add(story.gone and long, "feud.open.gone")
    return open
end

---How the realm that broke away began.
local function birth(t, story)
    local model, first = t.model, story.first
    local e = model.events[model.factions[story.a].foundingEvent]
    local held = Past.held(model, story.b, e.year) or 0
    local wait = first.from - e.year
    local more = {
        K = e.figures[1], L = e.figures[2], X = e.place, y = whole(e.year), wait = whole(wait), held = held,
        systems = several(whole(e.magnitude + 0.5) - 1, "system", "systems"),
        title = Words.leader(model.factions[story.b].name),
    }
    local para = t:para(story.facts)
    para:add(true, "feud.birth", more)
    para:add(held >= 6, "feud.birth.size", more)
    para:add(e.figures[2], "feud.birth.why", more)
    para:add(wait >= 1.5, "feud.birth.wait", more)
    para:add(wait < 1.5, "feud.birth.now", more)
    return para
end

---How two strangers met.
local function meeting(t, story)
    local met
    for _, e in ipairs(Past.index(t.model).actor[story.a]) do
        if e.kind == "firstContact" and (e.actors[1] == story.b or e.actors[2] == story.b) then
            met = e
            break
        end
    end
    local first = story.first
    local more = {
        y = met and whole(met.year), wait = met and whole(first.from - met.year), F = first.by,
        G = first.by == story.a and story.b or story.a, over = first.over and Words.goods(first.over),
        reason = first.why and REASONS[first.why],
    }
    local para = t:para(story.facts)
    para:add(met and more.wait >= 2, "feud.met", more)
    para:add(met and more.wait < 2, "feud.met.now", more)
    para:add(not met, "feud.unmet", more)
    para:add(first.over, "feud.over", more)
    para:add(not first.over and not more.reason, "feud.nocause", more)
    para:add(not first.over and more.reason, "feud.because", more)
    return para
end

local function beginning(t, story, chapters)
    local start = story.child and birth(t, story) or meeting(t, story)
    local war = t:para(story.facts)
    local first = story.first
    if first.to then
        local taken = first.took[1]
        local len = Words.years(math.max(1, first.to - first.from))
        war:add(taken, "feud.first", taken and { len = len, X = taken.place, F = taken.actors[1] })
        war:add(not taken, "feud.first.none", { len = len })
    end
    t.chapter(chapters, t:head(story.child and "feud.c1.child" or "feud.c1", story.heads), { start, war })
end

---How often it came back, and who began it.
local function habit(t, story, chapters)
    local n, gaps, by = #story.wars, story.gaps, story.by
    if n < 5 then return end
    local mid = gaps[math.ceil(#gaps / 2)] or 0
    local shortest, longest, like = gaps[1] or 1e9, gaps[#gaps] or 0, 0
    for _, gap in ipairs(gaps) do
        if math.abs(gap - mid) <= 5 then like = like + 1 end
    end
    local more = by[story.a] >= by[story.b] and story.a or story.b
    local less = more == story.a and story.b or story.a
    local facts = {
        mid = whole(mid / 5 + 0.5) * 5, long = whole(longest), short = whole(shortest), M = more, L = less,
        k = by[more], l = by[less], overN = story.overGoods, rest = n - story.overGoods,
        avg = whole(story.facts.span / (n - 1) + 0.5),
    }
    local rhythm = t:para(story.facts)
    if whole(shortest) == whole(longest) then
        rhythm:add(true, #gaps == 1 and "feud.habit.single" or "feud.habit.equal", facts)
    else
        local usual = mid >= 25 and mid <= 40
        rhythm:add(shortest >= 20 and longest <= 45, "feud.habit", facts)
        rhythm:add(usual and longest > 45 and like > #gaps / 2, "feud.habit.mostly", facts)
        rhythm:add(not usual and (shortest < 20 or longest > 45), "feud.habit.uneven", facts)
    end
    local who = t:para(story.facts)
    who:add(by[more] == n, "feud.who.all", facts)
    who:add(by[more] < n and by[more] >= n * 0.62, "feud.who", facts)
    who:add(by[more] < n * 0.62 and by[more] > by[less], "feud.who.even", facts)
    local some = story.overGoods >= 2 and story.overGoods < n
    who:add(some and story.reasons == story.overGoods, "feud.why", facts)
    who:add(some and story.reasons == n, "feud.whys", facts)
    story.heads.thirty = shortest >= 28 and longest <= 45 or nil
    t.chapter(chapters, t:head("feud.c2", story.heads), { rhythm, who })
end

---The place they could not leave alone, and the worst of the wars.
local function battles(t, story, chapters)
    local spot, worst = story.spot, story.worst
    local often = spot and spot.n >= SPOT_FIGHTS
    local place, war = t:para(story.facts), t:para(story.facts)
    if often then
        local up = spot[story.a] >= spot[story.b] and story.a or story.b
        local down = up == story.a and story.b or story.a
        local more = {
            X = spot.id, U = up, D = down, u = times(spot[up]), d = times(spot[down]), n3 = spot.n,
            back = times(spot[up] - 1),
        }
        place:add(spot[down] > 0, "feud.spot", more)
        place:add(spot[down] == 0, "feud.spot.one", more)
    end
    local legend
    for _, l in ipairs(Past.index(t.model).legend[worst.id] or {}) do
        local lost = (l.lost[1] or 0) + (l.lost[2] or 0)
        if not legend or lost > (legend.lost[1] or 0) + (legend.lost[2] or 0) then legend = l end
    end
    story.legend = legend
    local more = {
        y = whole(worst.from), ships = Words.about(worst.ships), nth = Words.ord(story.worstAt), F = worst.by,
        G = worst.by == story.a and story.b or story.a,
        len = worst.to and Words.years(math.max(1, worst.to - worst.from)),
        systems = several(#worst.took, "system", "systems"),
        battle = legend and legend.name:gsub("^The ", "the ") or nil,
        X = legend and legend.system,
        bships = legend and Words.about((legend.lost[1] or 0) + (legend.lost[2] or 0)),
    }
    local large = worst.ships >= WAR_SHIPS
    war:add(story.cold, "feud.worst.cold", more)
    war:add(large and not story.cold, "feud.worst", more)
    war:add(large and legend, "feud.worst.battle", more)
    war:add(large and worst.to and #worst.took == 0, "feud.worst.none", more)
    war:add(large and worst.to and #worst.took > 0, "feud.worst.took", more)
    t.chapter(chapters, t:head(often and "feud.c3" or "feud.c4", story.heads), { place, war })
end

---The side that was nearly gone and came back, told at the end of the chapter before.
local function lowPoint(t, story, chapters)
    local low
    for _, id in ipairs({ story.a, story.b }) do
        local census, before = t.model.factions[id].census or {}, 0
        for i, count in ipairs(census) do
            if count.year > story.first.from and count.year < story.last.from then
                local later = 0
                for k = i + 1, #census do
                    if census[k].year < story.last.from then later = math.max(later, census[k].systems) end
                end
                local n = count.systems
                if n <= 3 and before >= 6 and later >= n + 4 and (not low or n < low.n) then
                    low = { id = id, n = n, y = count.year, b = before, l = later }
                end
                before = math.max(before, n)
            end
        end
    end
    if not low then return end
    local para = t:para(story.facts):add(true, "feud.low",
        { Z = low.id, y = low.y, k = several(low.n, "system", "systems"), b = low.b, l = low.l })
    local paras = chapters[#chapters].paras
    paras[#paras + 1] = para:text()
end

---The day the winning side changed: the conquest after which the other one took more. nil when it never did.
local function turningPoint(story)
    local taken, best, split = story.taken, 0, nil
    if #taken < 4 then return nil end
    local all = 0
    for _, e in ipairs(taken) do all = all + (e.actors[1] == story.a and 1 or -1) end
    local before = 0
    for i = 1, #taken - 1 do
        before = before + (taken[i].actors[1] == story.a and 1 or -1)
        local after = all - before
        local worth = math.min(math.abs(before), math.abs(after)) * 10 + math.abs(before - after)
        if before * after < 0 and math.abs(before) >= 2 and worth > best then
            best, split = worth, { at = i, up = before > 0 and story.a or story.b }
        end
    end
    return split
end

local function turn(t, story, chapters)
    local change, finish = t:para(story.facts), t:para(story.facts)
    local split = turningPoint(story)
    if split then
        local up, down = split.up, split.up == story.a and story.b or story.a
        local lead, back = 0, 0
        for i, e in ipairs(story.taken) do
            if i <= split.at and e.actors[1] == up then lead = lead + 1 end
            if i > split.at and e.actors[1] == down then back = back + 1 end
        end
        local e = story.taken[split.at + 1]
        local more = {
            U = up, D = down, lead = several(lead, "system", "systems"), y = whole(e.year), X = e.place, back = back,
            K = e.figures[1], y2 = whole(story.taken[split.at].year),
        }
        change:add(true, "feud.turn", more)
        change:add(true, "feud.turn2", more)
        change:add(back >= 2, "feud.turn3", more)
    end
    local final = story.final
    if final then
        local realm, y = t.model.factions[story.gone], whole(final.year)
        local more = {
            G = story.gone, V = story.alive, y = y, X = final.place, K = final.figures[1],
            life = whole(realm.fell - realm.founded), title = Words.leader(realm.name),
            -- The year is said once when the last war began and ended in the same one.
            When = y == story.facts.yn and "In the same year" or "In " .. (y < 100 and "the year " or "") .. y,
        }
        final = final.outcome == "capital"
        finish:add(final, "feud.final", more)
        finish:add(not final, "feud.final.system", more)
        finish:add(story.gone == story.mother, "feud.final.child", more)
    elseif story.gone then
        finish:add(true, "feud.end",
            { G = story.gone, V = story.alive, y = whole(t.model.factions[story.gone].fell) })
    end
    t.chapter(chapters, t:head(story.final and "feud.c5.final" or "feud.c5", story.heads), { change, finish })
end

local function bill(t, story)
    local took, rich, poor = story.took, story.rich, story.poor
    local all, signs = took[rich] + took[poor], 0
    for _ in pairs(story.signers[rich]) do signs = signs + 1 end
    local more = {
        ships = Words.about(story.ships), k = all, P = rich, Q = poor, p = took[rich], q = took[poor], signs = signs,
        per = Words.about(story.ships / math.max(1, all)),
    }
    local para = t:para(story.facts)
    para:add(true, "feud.bill", more)
    para:add(all >= 2 and took[poor] > 0, "feud.bill.took", more)
    para:add(all >= 2 and took[poor] == 0, "feud.bill.one", more)
    para:add(all == 0, "feud.bill.none", more)
    para:add(story.vain, "feud.bill.vain", { V = story.vain, k = story.vain and story.by[story.vain] })
    para:add(signs >= 5, "feud.bill.signed", more)
    return para
end

---Both realms are still there: how large, and at peace or at war.
local function bothAlive(t, story, para)
    local model, last = t.model, story.last
    local function size(id) return several(Past.now(model, id), "system", "systems") end
    para:add(true, "feud.now", { na = size(story.a), nb = size(story.b) })
    if model:atWar(story.a, story.b) then
        para:add(true, "feud.now.war")
    elseif last.to then
        local since, longest = whole(model.year - last.to), story.gaps[#story.gaps] or 0
        local more = { since = since, long = whole(longest) }
        local many = #story.wars >= 5
        para:add(many and since > longest * 2, "feud.now.long", more)
        para:add(many and since <= longest * 2, "feud.now.peace", more)
        para:add(not many and since < 2, "feud.now.fresh")
        para:add(not many and since >= 2, "feud.now.quiet", more)
    end
end

---What is left, in the galaxy of today.
local function today(t, story)
    local model, para = t.model, t:para(story.facts)
    local field = Past.largest(story.fields)
    local alive, final = story.alive, story.final
    if not story.gone then
        bothAlive(t, story, para)
    elseif not model.factions[alive].alive then
        para:add(true, "feud.now.neither", { V = alive, y = whole(model.factions[alive].fell) })
    else
        para:add(true, "feud.now.one", { V = alive, na = several(Past.now(model, alive), "system", "systems") })
        if final then
            local owner = model.systems[final.place].owner
            para:add(owner == alive, "feud.now.prize", { X = final.place })
            para:add(owner and owner ~= alive, "feud.now.lost", { X = final.place, O = owner })
            para:add(not owner, "feud.now.empty", { X = final.place })
        end
    end
    if field and field.amount >= FIELD_SHIPS then
        local known = story.legend and field.system == story.legend.system
        local more = {
            X = field.system, ships = Words.about(field.amount),
            y = field.cause and whole(model.events[field.cause].year),
        }
        para:add(known, "feud.field.known", more)
        para:add(not known, "feud.field", more)
    end
    story.place = field and field.system or story.spot and story.spot.id
    return para
end

---@param t NewsTeller
---@param subject NewsSubject
---@param upTo integer
---@return NewsPiece
function Feud.tell(t, subject, upTo)
    local story, chapters = gather(t.model, subject, upTo), {}
    local title = t:head(titleSlot(story), story.heads)
    local open = opening(t, story, upTo)
    beginning(t, story, chapters)
    habit(t, story, chapters)
    battles(t, story, chapters)
    lowPoint(t, story, chapters)
    turn(t, story, chapters)
    local cost = bill(t, story)
    t.last = true
    t.chapter(chapters, t:head("feud.c6", story.heads), { cost, today(t, story) })
    return {
        title = title, open = open:text(), chapters = chapters, place = story.place, realms = { story.a, story.b },
    }
end

return Feud

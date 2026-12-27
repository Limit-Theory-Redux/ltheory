local Quotes = require("Shared.News.Quotes")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The text program")

---The sentences that several kinds of story share: what a war has cost, who is larger, what the two did to each
---other before, what somebody says. Each takes the story's facts (`NewsSheet`) and the writer at work, and gives a
---clause for `NewsWriter:sentences`, or nil when the facts don't hold it.
local Clauses = {}

local GOOD = {
    ore = "ore",
    metals = "metals",
    fuel = "fuel",
    food = "food",
    goods = "manufactured goods",
    arms = "arms",
}
local MANY = { metals = true, goods = true, arms = true }

---What a war is about, as people call it; nil when there is no word for it.
---@param over string|nil
---@return string|nil
function Clauses.good(over) return over and GOOD[over] end

---@param over string
---@return string
function Clauses.them(over) return MANY[over] and "them" or "it" end

function Clauses.has(list, x)
    for _, v in ipairs(list or {}) do
        if v == x then return true end
    end
    return false
end

function Clauses.others(list, ...)
    local out = {}
    for _, n in ipairs(list or {}) do
        if not Clauses.has({ ... }, n) then out[#out + 1] = n end
    end
    return out
end

function Clauses.also(s, kind, test)
    local out = {}
    for _, o in ipairs(s.also) do
        if o.kind == kind and (not test or test(o)) then out[#out + 1] = o end
    end
    return out
end

function Clauses.add(t, c)
    if c then t[#t + 1] = c end
end

function Clauses.uniq(list)
    local seen, out = {}, {}
    for _, v in ipairs(list) do
        if not seen[v] then
            seen[v] = true
            out[#out + 1] = v
        end
    end
    return out
end

-- A paper that belongs to a side quotes its own people only; the independent ones let both speak.
function Clauses.voices(w, a, b)
    if w.side == "A" then
        return { a or nil }
    elseif w.side == "B" then
        return { b or nil }
    end
    local out = {}
    if a then out[1] = a end
    if b then out[#out + 1] = b end
    return out
end

-- How many systems a side has lost in this war so far.
function Clauses.lostBy(s, name)
    local n = 0
    for _, x in ipairs(s.war and s.war.took or {}) do
        if x.from == name then n = n + 1 end
    end
    return n
end

-- A leader whose realm lost three places in the war, or its capital, does not shrug.
function Clauses.lossMoment(s)
    return (Clauses.lostBy(s, s.B.name) >= 3 or s.outcome == "capital") and "heavy" or "loss"
end

---A quote by someone alive, told by who they are.
function Clauses.quote(s, w, who, moment, intro)
    if not who or who.dead then return nil end
    local over, list, slot = Clauses.good(s.war and s.war.over), nil, nil
    if moment == "attack" and over and w:pick("overQuote", { "no", "yes" }) == "yes" then
        list, slot = Quotes.attackOver.any, "attackthe war's reason: " .. s.war.over
    else
        for _, trait in ipairs(who.traits) do
            if Quotes[moment][trait] then
                list, slot = Quotes[moment][trait], moment .. "character: " .. trait .. " (" .. moment .. ")"
                break
            end
        end
    end
    if not list then return nil end
    local said = w:pick("quote" .. slot, list)
    local by = intro or w:pick("said", { "said {Q}.", "{Q} said." })
    return { "“" .. said:gsub("%.$", ",") .. "” " .. by, x = { Q = who, good = over } }
end

-- ---- facts several kinds of story share --------------------------------------------------------------------------

---What the war has cost, the outlet's enemy first.
function Clauses.losses(s, w)
    local war = s.war
    if not war or war.lostA + war.lostB < 3 then return nil end
    local a, b, na, nb = war.a, war.b, war.lostA, war.lostB
    if w.paper.realm == a then a, b, na, nb = b, a, nb, na end
    local x = { X = a, Y = b, nx = Words.about(na), ny = Words.about(nb) }
    if na < 1.5 or nb < 1.5 then
        if na < nb then x.X, x.nx = b, Words.about(nb) end
        return {
            w:pick("loss1", { "The war has cost {X} {:nx} ships so far.", "{X} has lost {:nx} ships in it so far." }),
            x = x,
        }
    end
    if math.min(na, nb) / math.max(na, nb) > 0.85 or Words.about(na) == Words.about(nb) then
        x.n = Words.about((na + nb) / 2)
        return {
            w:pick("loss2", {
                "Each side has lost {:n} ships so far.",
                "The losses are even: {:n} ships on each side.",
            }),
            x = x,
        }
    end
    return {
        w:pick("loss3", {
            "{X} has lost {:nx} ships in the war, {Y} {:ny}.",
            "The fighting has cost {X} {:nx} ships and {Y} {:ny}.",
            "So far {:nx} ships of {X} and {:ny} of {Y} are gone.",
        }),
        x = x,
    }
end

function Clauses.sizes(s, w)
    local a, b = s.A, s.B
    if not a or not b or a.systems == 0 or b.systems == 0 then return nil end
    local big, small = a, b
    if b.systems > a.systems then big, small = b, a end
    local x = {
        X = big,
        Y = small,
        nx = big.systems,
        ny = small.systems,
        sx = Words.plural(big.systems, "system"),
        sy = Words.plural(small.systems, "system"),
    }
    if big.systems == small.systems then
        return {
            w:pick("size0", {
                "The two are of equal size, with {:nx} {:sx} each.",
                "On the map they are equals: each holds {:nx} {:sx}.",
            }),
            x = x,
        }
    end
    if big.systems >= small.systems * 2.5 then
        return {
            w:pick("size1", {
                "It is an uneven match: {X} holds {:nx} {:sx}, {Y} only {:ny}.",
                "{X} is far larger, with {:nx} systems to {:ny}.",
                "{Y} holds {:ny} {:sy}, {X} {:nx}.",
            }),
            x = x,
        }
    end
    return {
        w:pick("size2", {
            "{X} holds {:nx} {:sx}, {Y} {:ny}.",
            "{X} is the larger of the two, with {:nx} systems to {:ny}.",
        }),
        x = x,
    }
end

---The wars the two fought before this one.
function Clauses.before(s, w, skipLast)
    local list = {}
    for _, x in ipairs(s.wars or {}) do
        if not (skipLast and s.war and x.id == s.war.id) then list[#list + 1] = x end
    end
    local last = list[#list]
    if not last then return nil end
    local x = {
        y1 = tostring(math.floor(last.year)),
        y2 = last.ended and tostring(math.floor(last.ended)),
        X = last.by,
        W = last.winner,
        n = Words.years(s.now - last.year),
    }
    if s.now - last.year > 200 then
        return {
            w:pick("before0", { "The two had not been at war for {:n}.", "The last war between them was {:n} ago." }),
            x = { n = Words.about(s.now - (last.ended or last.year)) .. " years" },
        }
    elseif last.ended and last.winner then
        return {
            w:pick("before1", {
                "Their last war, from {:y1} to {:y2}, ended on terms set by {W}.",
                "The two last fought from {:y1} to {:y2}, and {W} dictated the peace.",
            }),
            x = x,
        }
    elseif last.ended then
        return {
            w:pick("before2", {
                "Their last war began in {:y1} and ended with a treaty in {:y2}.",
                "The two last fought from {:y1} to {:y2}. That war ended in a treaty.",
            }),
            x = x,
        }
    end
    return nil
end

function Clauses.helpers(s)
    local war = s.war
    if not war or #war.helpers == 0 then return nil end
    local by = {}
    for _, h in ipairs(war.helpers) do
        if not (s.event == "warDeclared" and Clauses.has(s.A.wars, h.name)) then
            by[h.with] = by[h.with] or {}
            table.insert(by[h.with], h.name)
        end
    end
    local out = {}
    for _, side in ipairs({ war.a, war.b }) do
        if by[side] then
            local names = {}
            for i, n in ipairs(by[side]) do
                if i <= 3 then names[i] = "{H" .. string.char(64 + i) .. "}" end
            end
            local x = { X = side }
            for i, n in ipairs(by[side]) do x["H" .. string.char(64 + i)] = n end
            out[#out + 1] = {
                Words.list(names) .. (#names == 1 and " fights" or " fight") .. " on the side of {X}.",
                x = x,
            }
        end
    end
    return out
end

---Where else this war was fought this year.
function Clauses.elsewhere(s, w)
    local out = {}
    -- After a declaration of war the sentences before are about older wars, so this one says when.
    local fresh = s.event == "warDeclared"
    local by = {}
    for _, o in ipairs(s.also) do
        if (o.kind == "seizure" or o.kind == "conquest") and o.a and o.b and o.place ~= (s.P and s.P.name) then
            local k = o.a .. "|" .. o.b
            by[k] = by[k] or { a = o.a, b = o.b, places = {}, capital = nil }
            table.insert(by[k].places, o.place)
        end
    end
    local keys = {}
    for k in pairs(by) do keys[#keys + 1] = k end
    table.sort(keys)
    for i, k in ipairs(keys) do
        if i > 2 then break end
        local g = by[k]
        local places = Clauses.uniq(g.places)
        local shown = {}
        for j = 1, math.min(3, #places) do shown[j] = places[j] end
        local x = { X = g.a, Y = g.b, at = Words.list(shown), n = Words.num(#places) }
        if #places > 3 then
            out[#out + 1] = {
                fresh and "In this war, {X} has already driven {Y} out of {:n} systems, among them {:at}."
                    or "{X} also drove {Y} out of {:n} other systems, among them {:at}.",
                x = x,
            }
        else
            out[#out + 1] = {
                fresh and "In this war, {X} has already driven {Y} out of {:at}." or w:pick("else", {
                    "{X} also drove {Y} out of {:at}.",
                    "In the same year {Y} lost its stations at {:at} to {X}.",
                    "{X} beat {Y} at {:at} as well.",
                }),
                x = x,
            }
        end
    end
    local raids = Clauses.also(s, "raid", function(o) return o.a and o.b end)
    if #raids > 0 and #out < 2 then
        local r = raids[1]
        out[#out + 1] = {
            w:pick("raid", { "{X} raided the stations of {Y} at {:at}.", "At {:at}, {X} raided stations of {Y}." }),
            x = { X = r.a, Y = r.b, at = r.place },
        }
    end
    return out
end

function Clauses.placeFacts(s, w)
    local p = s.P
    if not p then return nil end
    local out = {}
    local x = { st = Words.num(p.stations), pp = Words.people(p.pop), S = Words.plural(p.stations, "station") }
    if p.stations >= 1 and p.pop >= 0.1 then
        Clauses.add(out, {
            w:pick("place", {
                "{P} has {:st} {:S} and {:pp} people.",
                "{:pp} people live in {P}, which has {:st} {:S}.",
                "{P} is home to {:pp} people, and has {:st} {:S}.",
            }),
            x = x,
        })
    end
    return out
end

function Clauses.handed(s, w)
    local c = s.P and s.P.changes or {}
    local prev = c[#c - 1]
    if s.event ~= "conquest" or not prev or s.now - prev.year > 150 then return nil end
    local recent, from = 0, nil
    for _, h in ipairs(c) do
        if s.now - h.year <= 100 then
            recent = recent + 1
            from = from or h.year
        end
    end
    if recent >= 3 then
        return {
            "The system has changed hands {:t} times since {:y}.",
            x = { t = Words.num(recent), y = tostring(math.floor(from)) },
        }
    end
    return {
        w:pick("handed", {
            "It last changed hands in {:y}, when {X} took it from {Y}.",
            "{X} had taken it from {Y} in {:y}.",
        }),
        x = { X = prev.to, Y = prev.from, y = tostring(math.floor(prev.year)) },
    }
end

function Clauses.stillWar(s, w)
    local war = s.war
    if not war then return nil end
    if s.event == "conquest" and #Clauses.also(s, "collapse") > 0 then
        return {
            w:pick("over", {
                "The war ends with it: there is no enemy left to fight.",
                "With {B} gone, the war is over.",
            }),
        }
    end
    if war.on then
        if war.years < 1 then return nil end
        return {
            w:pick("on", {
                "The war, now in its {:o} year, goes on.",
                "The war is in its {:o} year, and no treaty is in sight.",
                "After {:n} of war there is still no peace.",
            }),
            x = { o = Words.ord(math.floor(war.years) + 1), n = Words.years(war.years) },
        }
    end
end

function Clauses.career(s, w)
    local k = s.K
    if not k or k.wins < 2 then return nil end
    local list = {}
    for i = #k.places - 1, math.max(1, #k.places - 3), -1 do list[#list + 1] = k.places[i] end
    list = Clauses.others(Clauses.uniq(list), s.P and s.P.name)
    if #list == 0 then return nil end
    if #list == 1 then
        return {
            w:pick("career1", { "{K,} had won at {:list} before.", "An earlier victory of {K,} was at {:list}." }),
            x = { list = list[1] },
        }
    end
    return {
        w:pick("career", {
            "{K,} had already won at {:list}.",
            "Earlier victories of {K,} were at {:list}.",
            "Before this, {K,} took {:list}.",
        }),
        x = { list = Words.list(list) },
    }
end

---How two leaders stand in this: what became of them.
function Clauses.leaders(s, w)
    if s.rivals and s.RA and s.RB then
        return {
            w:pick("rivals", {
                "{RA} and {RB} have fought each other before: both already led their realms in the last war.",
                "For {RA} and {RB}, it is not the first war against each other.",
            }),
        }
    end
end

---The realm's wars as a list, for "at war with …"; nil when it is at peace.
function Clauses.atWar(s)
    return #s.A.wars > 0 and { l = Words.list(s.A.wars), n = Words.num(#s.A.wars), O = s.A.wars[1] } or nil
end

---A desk like another, with its own angles and some parts of its own.
---@param base table
---@param angles NewsAngle[]
---@param more table|nil
---@return NewsDesk
function Clauses.desk(base, angles, more)
    local desk = {}
    for part, make in pairs(base) do desk[part] = make end
    for part, make in pairs(more or {}) do desk[part] = make end
    desk.angles = angles
    return desk
end

return Clauses

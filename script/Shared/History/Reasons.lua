local Goods = require("Shared.History.Civ.MarketProcess").Goods
local Needs = require("Shared.History.Needs")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/history.md ("Every event says why")

---Why something happened. The process that decides writes the strongest reason it has into the event at that
---moment: one short word (`CivEvent.why`, a `Reasons.Why`) and what it is about (`CivEvent.whyOf`, an id whose
---kind goes by the word). It only reads the model and never draws, so a history is the same with it. An
---event without a reason is told without one.
---@class HistoryReasons
local Reasons = {}

Reasons.Why = {
    -- A war: a system the attacker lost to the other, which still holds it. Of: the event it was lost in.
    Lost = "lost",
    -- A war: a good the attacker is short of. Of: its place in the market's `Goods`; `outcome` names it.
    Good = "good",
    -- A war: the systems they share. Of: the one that matters most.
    Border = "border",
    -- A war: the two leaders are rivals. Of: the other side's leader (a figure).
    Grudge = "grudge",
    -- A war: an oath. Of: the liege.
    Sworn = "sworn",
    -- A war: the other broke its oath or broke away. Of: the event it did so in.
    Word = "word",
    -- A war: the attacker broke free of the other not long ago. Of: that event.
    Free = "free",

    -- A peace: one side lost half of what it went to war with. Of: the war.
    Systems = "systems", Ships = "ships",
    -- A peace: one side runs short of a good. Of: the good.
    Hunger = "hunger",
    -- A peace: the war went on for long enough. Of: the war.
    Weary = "weary",
    -- A peace: the war it was joined for is over. Of: the liege whose war it was.
    Joined = "joined",

    -- An oath broken or changed: what weighed most. Of: the liege it was about, or for `Oath` the year it was sworn.
    Levy = "levy", Grown = "grown", Poor = "poor", Stranger = "stranger", Wars = "wars", Oath = "oath",
    Quarrel = "quarrel",
    -- An oath given: to one of its own kind, or to a far stronger one. Of: the new liege.
    Kin = "kin", Shelter = "shelter", Strong = "strong",
    -- An oath kept: it stood by its liege. Of: the liege.
    Loyal = "loyal",

    -- A breakaway: far from the capital (of: that system), or cut off from all its own.
    Far = "far", CutOff = "cutOff",
    -- A coup: war, an empty treasury, or a cruel leader. Of: the leader who is gone.
    AtWar = "atWar", Broke = "broke", Cruel = "cruel",

    -- An agreement: a good one side is short of and the other makes, brings for it, or brought before. Of: the good.
    Need = "need", Goods = "goods", Helped = "helped",
    -- An agreement: they live off each other's trade, are neighbours, or the other kept its word before.
    Ties = "ties", Near = "near", Kept = "kept",
    -- An agreement: against the same enemy. Of: that realm. Or it was paid for. Of: the credits.
    Foe = "foe", Paid = "paid",
    -- A truce: one side is tired of the war, has lost much in it, or the other is far stronger.
    Tired = "tired", Beaten = "beaten", Weaker = "weaker",
}
local Why = Reasons.Why

-- How long a lost system or a broken oath is a reason, years.
local LOST_FOR, OATH_FOR = 100, 60
-- What each weighs when it is fresh, against a good that is as short as can be (`GOOD`).
local LOST, OATH, GOOD = 2, 1.5, 3
-- How short a realm must be of something for it to be a reason to make peace.
local HUNGRY = 0.5

-- The outcomes of an allegiance's change that leave the liege.
local LEFT = { independent = true, switched = true, defected = true }

---What passed between two realms that one could go to war for: the last system `first` lost to `second` that
---`second` still holds, and the last time either left the other.
---@param model CivModel
---@param first integer
---@param second integer
---@return CivEvent|nil lost, CivEvent|nil left By `second`, CivEvent|nil freed By `first`
local function past(model, first, second)
    local Kind, events = model.Kind, model.events
    local lost, left, freed
    for i = #events, 1, -1 do
        local e = events[i]
        local age = model.year - e.year
        if age > LOST_FOR then break end
        local a, b = e.actors[1], e.actors[2]
        if (a == first and b == second) or (a == second and b == first) then
            if not lost and a == second and (e.kind == Kind.Conquest or e.kind == Kind.Dominance)
                and model.systems[e.place].owner == second then
                lost = e
            elseif age <= OATH_FOR and (e.kind == Kind.Allegiance and LEFT[e.outcome]
                    or e.kind == Kind.Schism and e.outcome ~= "loyal" and e.outcome ~= "vassal") then
                if a == second then left = left or e else freed = freed or e end
            end
        end
    end
    return lost, left, freed
end

---The system two realms' border runs through that matters most: one `second` holds next to one of `first`'s or
---with stations of `first`'s in it, the one with the most stations; then the other way round, then one both only have
---stations in.
---@param model CivModel
---@param first integer
---@param second integer
---@return integer|nil
local function borderAt(model, first, second)
    for _, pair in ipairs({ { first, second }, { second, first } }) do
        local own, other = pair[1], pair[2]
        local best, most = nil, -1
        for _, s in ipairs(model.systems) do
            if s.owner == other and s.stations > most then
                local h = model:holding(s, own)
                local touches = h ~= nil and h.stations > 0
                if not touches then
                    for _, id in ipairs(Ways.from(s)) do touches = touches or model.systems[id].owner == own end
                end
                if touches then best, most = s.id, s.stations end
            end
        end
        if best then return best end
    end
    -- Or one a third holds, with stations of both.
    for _, s in ipairs(model.systems) do
        local a, b = model:holding(s, first), model:holding(s, second)
        if a and b and a.stations > 0 and b.stations > 0 then return s.id end
    end
    return nil
end

---Why `first` goes to war with `second`, before the war is written down.
---@param model CivModel
---@param first CivFaction
---@param second CivFaction
---@param by { want: number, good: integer|nil, grudge: number, pull: number } What drove it: how much it covets a good
---of the other's, what the leaders' rivalry adds to the tension a year, and what the border does
---@return string why, integer|nil of
function Reasons.war(model, first, second, by)
    if first.liege == second.id or second.liege == first.id then
        return Why.Sworn, first.liege == second.id and second.id or first.id
    end
    local lost, left, freed = past(model, first.id, second.id)
    local why, of, most = Why.Border, nil, 0
    local function weigh(weight, word, id)
        if weight > most then why, of, most = word, id, weight end
    end
    if lost then weigh(LOST * (1 - (model.year - lost.year) / LOST_FOR) + 0.01, Why.Lost, lost.id) end
    if left then weigh(OATH * (1 - (model.year - left.year) / OATH_FOR) + 0.01, Why.Word, left.id) end
    if freed then weigh(OATH * (1 - (model.year - freed.year) / OATH_FOR) + 0.01, Why.Free, freed.id) end
    if by.good then weigh(GOOD * by.want, Why.Good, by.good) end
    if by.grudge > 0 and second.ruler then
        weigh(math.min(LOST, by.grudge / math.max(1e-6, by.pull)), Why.Grudge, second.ruler)
    end
    if why == Why.Border then of = borderAt(model, first.id, second.id) end
    return why, of
end

---Why two at war make peace.
---@param model CivModel
---@param r table Their relation (`CivModel:relation`)
---@param a CivFaction
---@param b CivFaction
---@param sued CivFaction|nil The side that sues for peace
---@param lostSystems boolean Whether it did for the systems it lost; else for its ships
---@return string why, integer|nil of
function Reasons.peace(model, r, a, b, sued, lostSystems)
    if sued then return lostSystems and Why.Systems or Why.Ships, r.warEvent end
    if r.joined and not model.activeWars[r.joined] then
        local first, second = model.pairOf(r.joined)
        return Why.Joined, (first == a.id or first == b.id) and second or first
    end
    local worst, good = HUNGRY, nil
    for _, f in ipairs({ a, b }) do
        for g, lack in ipairs(f.needs or {}) do
            if lack > worst then worst, good = lack, g end
        end
    end
    if good then return Why.Hunger, good end
    return Why.Weary, r.warEvent
end

---What weighs most on a sub-faction's loyalty, by what each takes from it (`CivAllegianceProcess:target`).
---@param model CivModel
---@param sub CivFaction
---@param liege CivFaction
---@param ratio number Its strength against its liege's
---@param rules { fade: number, fadeYears: number }
---@return string why, integer|nil of
function Reasons.unrest(model, sub, liege, ratio, rules)
    local since = sub.swornAt or model.year
    local why, of, most = Why.Oath, math.floor(since), 0
    local function weigh(weight, word)
        if weight > most then why, of, most = word, liege.id, weight end
    end
    most = rules.fade * math.max(0, math.min(1, (model.year - since) / rules.fadeYears))
    weigh(0.8 * math.max(0, math.min(1, (ratio - 0.6) / 1.4)), Why.Grown)
    weigh(0.5 * (sub.levyShare or 0), Why.Levy)
    weigh(sub.brokeYears > 0 and 0.15 or 0, Why.Poor)
    weigh(model:sameOrigin(sub, liege) and 0 or 0.1, Why.Stranger)
    weigh(0.05 * math.min(liege.wars, 3), Why.Wars)
    weigh(0.2 * math.min(1, model:relation(sub.id, liege.id).tension / model.rates.warAt), Why.Quarrel)
    return why, of
end

---Why a leader was overthrown, from what makes a coup possible (`CivPeopleProcess:succeed`).
---@param model CivModel
---@param faction CivFaction
---@param ruler CivFigure The leader who is gone
---@return string why, integer of
function Reasons.coup(model, faction, ruler)
    return model:hasTrait(ruler, "cruel") and Why.Cruel or faction.brokeYears > 0 and Why.Broke or Why.AtWar, ruler.id
end

---Whether the reason of a war still stands: the system lost is still the other's, the good still lacking, the
---oath still in question. The others stand as long as the war does.
---@param model CivModel
---@param e CivEvent
---@return boolean
function Reasons.stands(model, e)
    if e.why == Why.Lost then
        local lost = model.events[e.whyOf]
        return lost ~= nil and model.systems[lost.place].owner == e.actors[2]
    elseif e.why == Why.Good then
        local needs = model.factions[e.actors[1]].needs
        return not needs or (needs[e.whyOf] or 0) > 0
    elseif e.why == Why.Border then
        local s = e.whyOf and model.systems[e.whyOf]
        return s ~= nil and (s.owner == e.actors[1] or s.owner == e.actors[2])
    end
    return e.why ~= nil
end

local function years(n)
    n = math.max(1, math.floor(n + 0.5))
    return n == 1 and "a year" or n .. " years"
end

local function realm(m, id) return id and m.factions[id] and m.factions[id].name end
local function system(m, id)
    local s = id and m.systems[id]
    return s and (s.name or "system " .. s.id)
end

-- What follows an event's line, by its reason: from the model, the event and the realm that tells it (nil:
-- no one's telling). Nothing where the fact is not known.
local PHRASES = {
    [Why.Lost] = function(m, e)
        local lost = m.events[e.whyOf]
        return lost and string.format(" to win back %s, lost %s ago", system(m, lost.place), years(e.year - lost.year))
    end,
    [Why.Good] = function(_, e) return Goods[e.whyOf] and " over " .. Goods[e.whyOf].name end,
    [Why.Border] = function(m, e)
        return e.whyOf and " over the border at " .. system(m, e.whyOf) or " over the border they share"
    end,
    [Why.Grudge] = function(m, e)
        local f = m.figures[e.whyOf]
        return f and string.format(" to settle an old score with %s %s", f.given, f.family)
    end,
    [Why.Sworn] = function(m, e, us)
        if e.whyOf == e.actors[2] then return us == e.whyOf and " to be free of us" or " to be free of it" end
        if e.whyOf == e.actors[1] then return us == e.actors[2] and " to keep us sworn" or " to keep it sworn" end
        local whose = us == e.actors[1] and ", our liege" or ", its liege"
        return realm(m, e.whyOf) and " for " .. realm(m, e.whyOf) .. whose
    end,
    [Why.Word] = function(m, e, us)
        local broke = m.events[e.whyOf]
        if not broke then return nil end
        local ago = years(e.year - broke.year)
        return us == e.actors[2] and " for the oath we broke " .. ago .. " ago" 
            or string.format(", which broke with %s %s ago", us and "us" or "it", ago)
    end,
    [Why.Free] = function(m, e, us)
        local freed = m.events[e.whyOf]
        return freed and string.format(" to keep the freedom %s won %s ago", us == e.actors[1] and "we" or "it",
            years(e.year - freed.year))
    end,
    [Why.Systems] = function(_, e, us)
        return us == e.actors[2] and ", with half our systems lost" or ", which has lost half its systems"
    end,
    [Why.Ships] = function(_, e, us)
        return us == e.actors[2] and ", with half our ships lost" or ", which has lost half its ships"
    end,
    [Why.Hunger] = function(_, e, us)
        return Goods[e.whyOf]
            and string.format(", as the war leaves %s short of %s", us and "us" or "them", Goods[e.whyOf].name)
    end,
    [Why.Weary] = function(m, e)
        local war = m.events[e.whyOf]
        return war and string.format(", tired after %s of war", years(e.year - war.year))
    end,
    [Why.Joined] = function(m, e)
        return realm(m, e.whyOf) and string.format(", as the war of %s is over", realm(m, e.whyOf))
    end,
    [Why.Levy] = function() return ", tired of its levies" end,
    [Why.Grown] = function() return ", which it has outgrown" end,
    [Why.Poor] = function() return ", its treasury empty" end,
    [Why.Stranger] = function() return ", which never shared its ways" end,
    [Why.Wars] = function() return ", tired of its wars" end,
    [Why.Oath] = function(_, e) return string.format(", an oath of %s", years(e.year - e.whyOf)) end,
    [Why.Quarrel] = function() return ", after quarrels over their border" end,
    [Why.Kin] = function() return ", which shares its ways" end,
    [Why.Shelter] = function() return " for shelter" end,
    [Why.Strong] = function(_, e) return e.outcome == "defected" and " and the stronger side" or ", the stronger" end,
    [Why.Loyal] = function() return ", true to its oath" end,
    [Why.Far] = function(m, e) return system(m, e.whyOf) and ", too far from " .. system(m, e.whyOf) end,
    [Why.CutOff] = function() return ", cut off from home" end,
    [Why.AtWar] = function() return ", in the middle of a war" end,
    [Why.Broke] = function() return ", with the treasury empty" end,
    [Why.Cruel] = function() return ", whom the people had come to hate" end,
    [Why.Need] = function(_, e)
        return Goods[e.whyOf] and string.format(", one short of %s and the other making it", Goods[e.whyOf].name)
    end,
    [Why.Goods] = function(_, e) return Goods[e.whyOf] and " in return for " .. Goods[e.whyOf].name end,
    [Why.Helped] = function(_, e)
        return Goods[e.whyOf] and string.format(", grateful for %s in a time of need", Goods[e.whyOf].name)
    end,
    [Why.Ties] = function() return ", as they live off each other's trade" end,
    [Why.Near] = function() return ", as neighbours" end,
    [Why.Kept] = function() return ", on a word kept before" end,
    [Why.Foe] = function(m, e) return realm(m, e.whyOf) and " against " .. realm(m, e.whyOf) end,
    [Why.Paid] = function() return ", for money" end,
    [Why.Tired] = function() return ", tired of the war" end,
    [Why.Beaten] = function() return ", after heavy losses" end,
    [Why.Weaker] = function() return ", one far stronger than the other" end,
}

---What to add to an event's line for its reason: " to win back Orn, lost 40 years ago"; "" for one without.
---@param model CivModel
---@param e CivEvent
---@param us integer|nil The realm that tells it
---@return string
function Reasons.phrase(model, e, us)
    local phrase = e.why and PHRASES[e.why]
    return phrase and phrase(model, e, us) or ""
end

---What a war is about, short, for a list: " over food", " over Orn"; "" where a list has no room for it.
---@param model CivModel
---@param e CivEvent
---@return string
function Reasons.about(model, e)
    local place = e.why == Why.Lost and model.events[e.whyOf].place or e.why == Why.Border and e.whyOf
    if place then return " over " .. system(model, place) end
    return e.why == Why.Good and Goods[e.whyOf] and " over " .. Goods[e.whyOf].name or ""
end

return Reasons

local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")

-- Design: doc/script/diplomacy.md ("Agreements")

---The agreements two parties of the history have (`model.accords`), and what a word given is worth: who signed what
---with whom, until when, and who kept or broke theirs. Plain data, saved with the history.
---
---Time is told in **spans**. One is an hour while the game is played (`play`) and a few years of the history before,
---so an agreement runs as many spans and a broken word is felt for as many at either speed, by the same rules.
---@class DiploAccords
local Accords = {}

---@alias DiploKind "truce"|"trade"|"passage"|"stand"|"protect"|"swear"

---@class DiploTerm One agreement of a deal
---@field kind DiploKind
---@field against integer|nil Whom two stand together against
---@field by integer|nil Who protects, or who swears
---@field share number|nil The part of their income the protected pay
---@field oath DiploOath|nil What the one who swears swears to

---@class DiploOath
---@field levy number How high the levy is, against the liege's usual one
---@field wars "all"|"none" Whose wars they join
---@field deals boolean Whether they make their own agreements

---@class DiploGift
---@field credits number|nil
---@field good integer|nil `CivMarketProcess.Goods`
---@field n number|nil Units of the good
---@field join integer|nil Whom they go to war with

---@class DiploDeal
---@field from integer Who offers
---@field to integer Who answers
---@field terms DiploTerm[]
---@field give DiploGift What `from` gives
---@field take DiploGift What `to` gives

---@class DiploAccord
---@field id integer
---@field kind DiploKind
---@field a integer
---@field b integer
---@field since number The year it was signed
---@field till number The year it runs out
---@field against integer|nil
---@field by integer|nil
---@field share number|nil
---@field signed table<integer, any> Party -> who signed for it (`leader`)
---@field notice integer|nil Who gave notice
---@field renew table<integer, boolean> Party -> whether they would go on with it; a truce's: whether they want peace
---@field warned boolean|nil The player was told that it runs out
---@field event integer|nil The chronicle's entry

---@class DiploOffer What a leader offers the player
---@field from integer
---@field deal DiploDeal
---@field till number The year it lapses
---@field heard number|nil The year the player was told

---The years a span is worth: an hour of play, and what stands for one in the history before it.
Accords.PLAY = 1 / 8766
Accords.PAST = 3
---The spans an agreement runs, a truce does, and between notice and the end.
Accords.RUNS, Accords.TRUCE, Accords.NOTICE = 10, 2, 1
---The spans an offer to the player stays open.
Accords.OPEN = 1 / 3
---What the agreements are called, and what they do in a line.
---@type table<DiploKind, { name: string, does: string }>
Accords.KINDS = {
    truce = { name = "Truce", does = "Nobody shoots. It can become peace" },
    trade = { name = "Trade rights", does = "Traders of both sides pay the home tax instead of double" },
}
---The kinds in the order they are listed.
---@type DiploKind[]
Accords.ORDER = { "truce", "trade" }

---@param model CivModel
---@return table
function Accords.of(model)
    local state = model.accords
    if not state then
        state = { list = {}, words = {}, memory = {}, asked = {}, mute = {}, offers = {}, told = {}, nextId = 1 }
        model.accords = state
    end
    return state
end

---@param model CivModel
---@return number years
function Accords.span(model)
    return Accords.of(model).playing and Accords.PLAY or Accords.PAST
end

---The time now: the history's year, and while the game is played what passed since its last step (`ahead`).
---@param model CivModel
---@return number year
function Accords.now(model)
    return model.year + (model.accords and model.accords.ahead or 0)
end

---The game is played from here on: what runs keeps the spans it has left, and what is remembered fades as far on.
---@param model CivModel
function Accords.play(model)
    local state = Accords.of(model)
    if state.playing then return end
    state.playing = true
    local now, k = Accords.now(model), Accords.PLAY / Accords.PAST
    local function moved(year) return year and now + (year - now) * k end
    for _, accord in ipairs(state.list) do accord.since, accord.till = moved(accord.since), moved(accord.till) end
    for _, word in pairs(state.words) do word.at = moved(word.at) end
    for _, list in pairs(state.memory) do for _, m in ipairs(list) do m.at = moved(m.at) end end
    for key, year in pairs(state.asked) do state.asked[key] = moved(year) end
    for key, year in pairs(model.truces or {}) do model.truces[key] = moved(year) end
end

---Who speaks for a party: its leader; for the player alone, the player's name.
---@param model CivModel
---@param id integer
---@return integer|string|nil
function Accords.leader(model, id)
    local party = Standing.party(model, id)
    return party and (party.ruler or party.who) or nil
end

-- What is told the player at most, before the running game reads it.
local TOLD_MOST = 8

---Tells the player's side that one of its agreements is over (`told`, which the running game reads and empties).
---@param model CivModel
---@param accord DiploAccord
---@param how "ran out"|"notice"|"broken"|"gone"|"peace"
---@param by integer|nil Who ended it
local function tell(model, accord, how, by)
    local you = Standing.playerId(model)
    if not model.player or accord.a ~= you and accord.b ~= you then return end
    local told = Accords.of(model).told
    if #told < TOLD_MOST then
        told[#told + 1] = { kind = accord.kind, realm = Accords.other(accord, you), how = how, by = by }
    end
end

---What a party has, keeps in mind and gave its word on is another's from now on: the player alone founds a faction.
---@param model CivModel
---@param from integer
---@param to integer
function Accords.move(model, from, to)
    local state = model.accords
    if not state then return end
    for _, accord in ipairs(state.list) do
        if accord.a == from or accord.b == from then
            local other = Accords.other(accord, from)
            if model.truces and accord.kind == "truce" then
                model.truces[model.pairKey(from, other)] = nil
                model.truces[model.pairKey(to, other)] = accord.till
            end
            if accord.a == from then accord.a = to else accord.b = to end
            accord.signed[to], accord.signed[from] = accord.signed[from], nil
            accord.renew[to], accord.renew[from] = accord.renew[from], nil
            if accord.by == from then accord.by = to end
            if accord.notice == from then accord.notice = to end
        end
    end
    state.words[to], state.words[from] = state.words[from], nil
    for _, list in pairs(state.memory) do
        for _, m in ipairs(list) do if m.about == from then m.about = to end end
    end
    for _, offer in ipairs(state.offers) do
        if offer.deal.to == from then offer.deal.to = to end
    end
    model:changed()
end

---A party is someone else now, who promised nothing: its agreements are over, and nobody holds the old ones against it.
---@param model CivModel
---@param id integer
function Accords.forget(model, id)
    local state = model.accords
    if not state then return end
    for _, accord in ipairs(Accords.list(model, id)) do Accords.finish(model, accord, "gone") end
    state.words[id] = nil
    for _, list in pairs(state.memory) do
        for i = #list, 1, -1 do if list[i].about == id then table.remove(list, i) end end
    end
    -- Whoever it is now has heard of none of it.
    state.told, state.offers = {}, {}
end

---The agreement of a kind two parties have, or nil.
---@param model CivModel
---@param a integer
---@param b integer
---@param kind DiploKind
---@return DiploAccord|nil
function Accords.find(model, a, b, kind)
    if not model.accords then return nil end
    for _, accord in ipairs(model.accords.list) do
        if accord.kind == kind and (accord.a == a and accord.b == b or accord.a == b and accord.b == a) then
            return accord
        end
    end
    return nil
end

---@param accord DiploAccord
---@param id integer
---@return integer other
function Accords.other(accord, id) return accord.a == id and accord.b or accord.a end

---A party's agreements, the oldest first; with `with`, those with that party.
---@param model CivModel
---@param id integer
---@param with integer|nil
---@return DiploAccord[]
function Accords.list(model, id, with)
    local out = {}
    for _, accord in ipairs(model.accords and model.accords.list or {}) do
        if (accord.a == id or accord.b == id) and (not with or Accords.other(accord, id) == with) then
            out[#out + 1] = accord
        end
    end
    return out
end

-- Words ---------------------------------------------------------------------------------------------

---What a party's word is worth: how many agreements it kept and broke, and when it broke the last.
---@param model CivModel
---@param id integer
---@return { kept: integer, broke: integer, at: number|nil, by: any }
function Accords.word(model, id)
    return model.accords and model.accords.words[id] or { kept = 0, broke = 0 }
end

local function wordOf(model, id)
    local words = Accords.of(model).words
    words[id] = words[id] or { kept = 0, broke = 0 }
    return words[id]
end

---What a party remembers of another, for `Standing.FADES` spans.
---@param model CivModel
---@param me integer
---@param about integer
---@param key string A line of `Told`
---@param w number
---@param more table|nil As a `DiploReason`
function Accords.remember(model, me, about, key, w, more)
    local memory = Accords.of(model).memory
    memory[me] = memory[me] or {}
    local list = memory[me]
    for i = #list, 1, -1 do
        local old = list[i]
        if old.about == about and old.key == key or Accords.fresh(model, old.at) <= 0 then table.remove(list, i) end
    end
    local kept = more or {}
    kept.about, kept.key, kept.w, kept.at = about, key, w, Accords.now(model)
    list[#list + 1] = kept
end

---How much of something remembered is left, 1 (new) to 0.
---@param model CivModel
---@param at number
---@return number
function Accords.fresh(model, at)
    return math.max(0, 1 - (Accords.now(model) - at) / (Standing.FADES * Accords.span(model)))
end

table.insert(Standing.sources, function(model, me, you, add)
    local state = model.accords
    if not state then return end
    local word = state.words[you]
    if word then
        -- A word is its giver's: who leads now has their own to give.
        if word.at and word.by == Accords.leader(model, you) then
            add("brokeWord", -0.6 * Accords.fresh(model, word.at), { n = word.broke })
        end
        if word.kept > 0 then add("keptWord", math.min(0.2, 0.04 * word.kept), { n = word.kept }) end
    end
    for _, m in ipairs(state.memory[me] or {}) do
        if m.about == you then
            add(m.key, m.w * Accords.fresh(model, m.at), { good = m.good, who = m.who, n = m.n })
        end
    end
end)

-- Signing and ending --------------------------------------------------------------------------------

---What signing one agreement does besides standing in the list: `sign[kind](model, accord, deal)`.
---@type table<DiploKind, fun(model: CivModel, accord: DiploAccord|DiploTerm, deal: DiploDeal)>
Accords.onSign = {
    truce = function(model, accord)
        model.truces = model.truces or {}
        model.truces[model.pairKey(accord.a, accord.b)] = accord.till
        model:changed()
    end,
}
---And what its end does: `finish[kind](model, accord, how)`.
---@type table<DiploKind, fun(model: CivModel, accord: DiploAccord, how: "ran out"|"notice"|"broken"|"gone"|"peace")>
Accords.onEnd = {
    truce = function(model, accord)
        if model.truces then model.truces[model.pairKey(accord.a, accord.b)] = nil end
        model:changed()
    end,
}

---Whether an agreement is worth a line in the chronicle: in the history before the game only the ones that move
---ships are; while it is played, each one is.
local WEIGHTY = { truce = true, stand = true, protect = true }

---@param model CivModel
---@param outcome "signed"|"ended"|"broken"|"refused" The event's is the kind for one signed, else "trade broken"
---@param accord DiploAccord|DiploTerm
---@param a integer
---@param b integer
---@param more { cause: integer|nil, why: string|nil, whyOf: integer|nil }|nil
---@return integer|nil event
function Accords.record(model, outcome, accord, a, b, more)
    if a == Standing.ALONE or b == Standing.ALONE then return nil end
    if not Accords.of(model).playing and not WEIGHTY[accord.kind] and outcome ~= "broken" then return nil end
    local fa, fb = model.factions[a], model.factions[b]
    return model:record(model.Kind.Accord, { actors = { a, b, accord.against }, figures = { fa.ruler, fb.ruler },
        outcome = outcome == "signed" and accord.kind or accord.kind .. " " .. outcome, magnitude = 1,
        cause = more and more.cause, why = more and more.why, whyOf = more and more.whyOf,
        who = fa.player and fa.name or fb.player and fb.name or nil })
end

---Puts a deal both agreed to into force: its agreements, and in the history what is paid (the running game pays the
---player's part itself).
---@param model CivModel
---@param deal DiploDeal
---@param cause { who: integer, why: string|nil, whyOf: integer|nil }|nil Whose reason it was, and which (`Weigh.cause`)
---@return DiploAccord[] signed
function Accords.sign(model, deal, cause)
    local state, signed = Accords.of(model), {}
    local span = Accords.span(model)
    for _, term in ipairs(deal.terms) do
        local old = Accords.find(model, deal.from, deal.to, term.kind)
        if old then Accords.remove(model, old) end
        local accord = { id = state.nextId, kind = term.kind, a = deal.from, b = deal.to, since = Accords.now(model),
            till = Accords.now(model) + (term.kind == "truce" and Accords.TRUCE or Accords.RUNS) * span,
            against = term.against, by = term.by, share = term.share, renew = {},
            signed = { [deal.from] = Accords.leader(model, deal.from), [deal.to] = Accords.leader(model, deal.to) } }
        state.nextId = state.nextId + 1
        local act = Accords.onSign[term.kind]
        if term.kind ~= "swear" then
            state.list[#state.list + 1] = accord
            signed[#signed + 1] = accord
            local first = cause and cause.who or deal.from
            accord.event = Accords.record(model, "signed", accord, first, first == deal.from and deal.to or deal.from,
                cause)
        end
        if act then act(model, term.kind == "swear" and term or accord, deal) end
    end
    Accords.pay(model, deal)
    return signed
end

---What the two give each other, in the history: money changes hands, and either remembers what they got.
---@param model CivModel
---@param deal DiploDeal
function Accords.pay(model, deal)
    for _, way in ipairs({ { deal.from, deal.to, deal.give }, { deal.to, deal.from, deal.take } }) do
        local giver, taker, gift = way[1], way[2], way[3] or {}
        local g, t = Standing.party(model, giver), Standing.party(model, taker)
        if gift.credits and gift.credits > 0 then
            if not g.player then g.treasury = math.max(0, g.treasury - gift.credits) end
            if not t.player then t.treasury = t.treasury + gift.credits end
        end
        if gift.good then Accords.remember(model, taker, giver, "gaveGoods", 0.2, { good = gift.good }) end
        if gift.join and Accords.join then Accords.join(model, giver, gift.join, taker) end
    end
end

---Takes an agreement off the list, with no word kept or broken.
---@param model CivModel
---@param accord DiploAccord
function Accords.remove(model, accord)
    local list = Accords.of(model).list
    for i, other in ipairs(list) do if other == accord then table.remove(list, i) break end end
end

---An agreement ends as agreed: both kept their word.
---@param model CivModel
---@param accord DiploAccord
---@param how "ran out"|"notice"|"gone"|"peace"
function Accords.finish(model, accord, how)
    Accords.remove(model, accord)
    tell(model, accord, how, accord.notice)
    if how ~= "gone" then
        for _, id in ipairs({ accord.a, accord.b }) do
            local word = wordOf(model, id)
            word.kept = word.kept + 1
        end
        if how == "notice" then
            Accords.record(model, "ended", accord, accord.notice, Accords.other(accord, accord.notice),
                { cause = accord.event })
        end
    end
    local act = Accords.onEnd[accord.kind]
    if act then act(model, accord, how) end
end

---A party breaks an agreement: everyone hears of it.
---@param model CivModel
---@param accord DiploAccord
---@param who integer
---@return integer|nil event
function Accords.breakWord(model, accord, who)
    Accords.remove(model, accord)
    local word, other = wordOf(model, who), Accords.other(accord, who)
    word.broke, word.at, word.by = word.broke + 1, Accords.now(model), Accords.leader(model, who)
    Accords.remember(model, other, who, "brokeOurs", -0.4)
    tell(model, accord, "broken", who)
    local event = Accords.record(model, "broken", accord, who, other, { cause = accord.event })
    local act = Accords.onEnd[accord.kind]
    if act then act(model, accord, "broken") end
    return event
end

---One goes to war with another: what the two agreed on is broken by the one who starts it.
---@param model CivModel
---@param first CivFaction The aggressor
---@param second CivFaction
---@param war integer The war's event
function Accords.onWar(model, first, second, war)
    local mine = Accords.list(model, first.id, second.id)
    for _, accord in ipairs(mine) do
        accord.event = accord.event or war
        Accords.breakWord(model, accord, first.id)
    end
end

---Two stop fighting for good: the history's war ends in a treaty, and a quarrel with the player is over (the running
---game reads `settled`).
---@param model CivModel
---@param a integer
---@param b integer
function Accords.makePeace(model, a, b)
    local key = model.pairKey(a, b)
    if model.activeWars[key] then model:process("diplomacy"):makePeace(model, key) end
    local you = Standing.playerId(model)
    if a ~= you and b ~= you then return end
    local realm = a == you and b or a
    local state = Accords.of(model)
    state.settled = state.settled or {}
    state.settled[realm] = true
    if model.player and model.player.hostile then model.player.hostile[realm] = nil end
end

---Whether an agreement can be ended with notice now.
---@param model CivModel
---@param accord DiploAccord
---@return boolean, string|nil why
function Accords.canEnd(model, accord)
    if accord.notice then return false, "notice is given" end
    if accord.kind == "stand" and accord.against
        and (model:atWar(accord.a, accord.against) or model:atWar(accord.b, accord.against)) then
        return false, "not during the war"
    end
    return true
end

---A party gives notice: the agreement ends a span later, with no word broken.
---@param model CivModel
---@param accord DiploAccord
---@param who integer
---@return boolean
function Accords.giveNotice(model, accord, who)
    if not Accords.canEnd(model, accord) then return false end
    accord.notice = who
    accord.till = math.min(accord.till, Accords.now(model) + Accords.NOTICE * Accords.span(model))
    return true
end

---How long an agreement still runs, in spans.
---@param model CivModel
---@param accord DiploAccord
---@return number
function Accords.left(model, accord)
    return math.max(0, (accord.till - Accords.now(model)) / Accords.span(model))
end

-- Asking --------------------------------------------------------------------------------------------

local function askedKey(from, to, kind) return string.format("%d>%d:%s", from, to, kind) end

---Whether a party may ask another for something again: not for `Standing.FADES` spans after a no.
---@param model CivModel
---@param from integer
---@param to integer
---@param kind DiploKind
---@return boolean
function Accords.mayAsk(model, from, to, kind)
    local state = Accords.of(model)
    if state.mute[from] and to == Standing.playerId(model) then return false end
    local at = state.asked[askedKey(from, to, kind)]
    return not at or Accords.now(model) - at >= Standing.FADES * Accords.span(model)
end

---A party was told no.
---@param model CivModel
---@param from integer
---@param to integer
---@param kind DiploKind
function Accords.refused(model, from, to, kind)
    Accords.of(model).asked[askedKey(from, to, kind)] = Accords.now(model)
end

-- Offers -------------------------------------------------------------------------------------------

---What a realm offers the player now, or nil.
---@param model CivModel
---@param from integer|nil Any realm's, the oldest, without it
---@return DiploOffer|nil offer, integer|nil index
function Accords.offered(model, from)
    for i, offer in ipairs(model.accords and model.accords.offers or {}) do
        if not from or offer.from == from then return offer, i end
    end
    return nil
end

---An offer to the player is over: taken, refused, or lapsed. Unless it was taken, they don't ask for it again soon.
---@param model CivModel
---@param offer DiploOffer
---@param how "taken"|"refused"|"lapsed"
function Accords.closeOffer(model, offer, how)
    local offers = Accords.of(model).offers
    for i, other in ipairs(offers) do if other == offer then table.remove(offers, i) break end end
    if how == "taken" then return end
    for _, term in ipairs(offer.deal.terms) do
        Accords.refused(model, offer.from, offer.deal.to, term.kind)
        if how == "refused" then Accords.record(model, "refused", term, offer.deal.to, offer.from) end
    end
end

---How much calmer two are for what they agreed on: what a year's tension between them is times.
---@param model CivModel
---@param a integer
---@param b integer
---@return number
function Accords.calm(model, a, b)
    local calm = 1
    for _, accord in ipairs(model.accords and model.accords.list or {}) do
        if accord.a == a and accord.b == b or accord.a == b and accord.b == a then
            calm = calm * (Accords.CALM[accord.kind] or 1)
        end
    end
    return calm
end
Accords.CALM = { trade = 0.8, passage = 0.9, stand = 0.5, protect = 0.4 }

-- Words for it --------------------------------------------------------------------------------------

---@param n number
local function often(n)
    local words = { "once", "twice", "three times", "four times", "five times" }
    return words[n] or n .. " times"
end

Told.LINES.brokeWord = function(who, r, you)
    return string.format("%s broke %s word %s", Told.cap(who), you and "your" or "their", often(r.n or 1))
end
Told.LINES.keptWord = function(who, r, you)
    return string.format("%s kept %s word %s", Told.cap(who), you and "your" or "their", often(r.n or 1))
end
Told.LINES.brokeOurs = function(who, _, you)
    return string.format("%s broke %s word to them", Told.cap(who), you and "your" or "their")
end
Told.LINES.gaveGoods = function(who, r)
    return string.format("%s brought them %s when they needed it", Told.cap(who), Told.good(r.good))
end

return Accords

local Goods = require("Shared.History.Civ.MarketProcess").Goods
local Character = require("Shared.History.Character")
local Accords = require("Shared.Diplomacy.Accords")
local Needs = require("Shared.History.Needs")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")

-- Design: doc/script/diplomacy.md ("Would they sign?")

---What a leader says to a deal (`DiploDeal`), and why. Every reason has a weight and words; the deal is signed when
---they add up to nothing or more and none of them stands in the way. Nothing is drawn, so what is shown before asking
---is the answer that comes, and a leader answers the player as they answer another leader.
---@class DiploWeigh
local Weigh = {}

-- How much what the two are to each other counts in a deal, and a bond between a liege and one sworn to it.
local TOWARD, BOND = 0.8, 0.4
-- What everything given can weigh at most, and the spans of a realm's tax a gift of about two thirds of that takes.
local GIFT, GIFT_SPANS = 0.7, 8
-- A good weighs up to this many times its price to who runs short of it.
local SHORT = 3
-- How far from signing a deal may be for one more thing to make it, and the most units of a good asked for.
local ALMOST, MOST_UNITS = 0.8, 5000

---@class DiploMissing One more thing that would make them sign
---@field give DiploGift|nil Given on top
---@field without DiploKind|nil An agreement to leave out
---@field oath DiploOath|nil Softer terms
---@field text string

---@class DiploAnswer
---@field answer "yes"|"almost"|"no"
---@field score number
---@field reasons DiploReason[] The weightiest first
---@field missing DiploMissing[] Each alone would do
---@field main DiploReason|nil The one that stands most in the way
---@field never boolean|nil Nothing would change it

---What makes a leader say yes or no to a kind of agreement: `add` a reason for each thing.
---@alias DiploAdd fun(key: string, w: number, more: table|nil)
---@alias DiploTermWeigh fun(model: CivModel, me: integer, you: integer, term: DiploTerm, add: DiploAdd, deal: DiploDeal)

---@type table<DiploKind, DiploTermWeigh>
Weigh.terms = {}

local L = Told.LINES

---@param model CivModel
---@param me integer
---@return table<string, number>
local function characterOf(model, me) return Standing.character(model, me) end

---How many times as strong `you` are as `me`.
function Weigh.ratio(model, me, you)
    return Standing.power(model, you) / math.max(0.5, Standing.power(model, me))
end

---The part of what a faction went to its war with that it has lost, 0..1.
---@param model CivModel
---@param me integer
---@param you integer
---@return number
local function lost(model, me, you)
    local r = model.relations[model.pairKey(me, you)]
    local start = r and r.start and r.start[me]
    if not start then return 0 end
    local fleet = start.fleet > 1 and 1 - model.factions[me].fleet / start.fleet or 0
    local _, owned = model:territory()
    local systems = start.systems > 0 and 1 - #(owned[me] or {}) / start.systems or 0
    return math.max(0, math.min(1, math.max(fleet, systems)))
end

Weigh.terms.truce = function(model, me, you, term, add)
    local tie = Standing.tie(model, me, you)
    if tie ~= "war" and not (term.peace and tie == "truce") then
        return add("noFight", -1, { block = true })
    end
    add("stopNow", -0.25)
    local r = model.relations[model.pairKey(me, you)]
    if r and r.war then
        add("tired", 0.6 * math.min(1, r.weariness / model.rates.peaceAt))
        add("lost", 0.9 * lost(model, me, you), { n = lost(model, me, you) })
        add("winning", -0.5 * lost(model, you, me))
        for _, accord in ipairs(Accords.list(model, me)) do
            if accord.kind == "stand" and accord.against == you and model:atWar(Accords.other(accord, me), you) then
                add("notAlone", -1, { who = Accords.other(accord, me), block = true })
            end
        end
    end
    local ratio = Weigh.ratio(model, me, you)
    if ratio >= 1.3 then
        add("youStronger", math.min(0.4, 0.2 * (ratio - 0.8)), { n = ratio })
    elseif ratio < 0.4 then
        add("noDanger", -0.15)
    end
    local bold = Character.boldness(characterOf(model, me))
    if bold > 0.2 then add("bold", -0.2 * bold) elseif bold < -0.2 then add("careful", -0.2 * bold) end
end
L.noFight = function() return "There is no fight to stop between you" end
L.stopNow = function() return "They would have to call their ships back" end
L.tired = function() return "They are tired of this war" end
L.lost = function(_, r)
    return r.n >= 0.6 and "They have lost most of their ships and space" or r.n >= 0.3
        and "They have lost a good part of their ships and space" or "They have lost ships in this war"
end
L.winning = function() return "They are winning" end
L.notAlone = function(_, r, _, model)
    return "They promised " .. Told.name(model, r.who) .. " not to make peace alone"
end
L.youStronger = function(who, r) return Told.cap(who) .. " are " .. Told.times(r.n) .. " they are" end
L.noDanger = function(who, _, you) return Told.cap(who) .. (you and " are" or " is") .. " no danger to them" end
L.bold = function() return "Bold: they would rather fight" end
L.careful = function() return "Careful: they would rather not fight" end

Weigh.terms.trade = function(model, me, you, _, add)
    if Accords.find(model, me, you, "trade") then
        local accord = Accords.find(model, me, you, "trade")
        if Accords.left(model, accord) > Accords.RUNS / 2 then return add("already", -1, { block = true }) end
    end
    add("lessTax", -0.18)
    if Standing.adjoin(model, me, you) then add("neighbours", 0.1) end
end
L.already = function() return "You have that already" end
L.lessTax = function() return "They would take less tax from your traders" end
L.neighbours = function() return "You are neighbours" end

---What a unit of a good is worth to a faction, in credits: more when it is short of it.
---@param model CivModel
---@param id integer
---@param good integer
---@return number
function Weigh.worthOf(model, id, good)
    local faction = model.factions[id]
    local lack = faction and faction.needs and faction.needs[good] or 0
    return Goods[good].base * (1 + SHORT * lack)
end

---The credits that weigh on a faction: some spans of its tax.
---@param model CivModel
---@param id integer
---@return number
function Weigh.purse(model, id)
    local stations = 0
    for _, entry in ipairs(model:holdingsByFaction()[id] or {}) do stations = stations + entry[2].stations end
    return math.max(2, stations) * model.rates.stationTax * Accords.span(model) * GIFT_SPANS
end

---What a gift is worth to a faction, in credits.
---@param model CivModel
---@param id integer
---@param gift DiploGift|nil
---@return number
function Weigh.gift(model, id, gift)
    local sum = gift and gift.credits or 0
    if gift and gift.good and gift.n then sum = sum + gift.n * Weigh.worthOf(model, id, gift.good) end
    return sum
end

---The weight of credits, for one with a purse.
local function weightOf(credits, purse) return GIFT * (1 - math.exp(-credits / purse)) end

---Whom two of a deal are to `me`: the other one, what they give and what I give.
local function sides(deal, me)
    if deal.from == me then return deal.to, deal.take, deal.give end
    return deal.from, deal.give, deal.take
end

---Every reason a faction has for and against a deal.
---@param model CivModel
---@param deal DiploDeal
---@param me integer
---@return DiploReason[]
function Weigh.reasons(model, deal, me)
    local you, get, pay = sides(deal, me)
    local out, kinds = {}, {}
    for _, term in ipairs(deal.terms) do kinds[term.kind] = true end
    local function add(key, w, more)
        if math.abs(w) < 0.02 then return end
        local reason = more or {}
        reason.key, reason.w = key, w
        for i, other in ipairs(out) do
            if other.key == key and other.who == reason.who then
                -- The same said twice counts once, as the stronger.
                if math.abs(w) > math.abs(other.w) then out[i] = reason end
                return
            end
        end
        out[#out + 1] = reason
    end
    for _, reason in ipairs(Standing.reasons(model, me, you)) do
        local w = reason.w * TOWARD
        if reason.key == "atWar" then
            w = 0
            if not kinds.truce then add("atWar", -1, { block = true }) end
        elseif reason.key == "liege" or reason.key == "sworn" then
            w = reason.w * BOND
        elseif reason.key == "need" and not kinds.trade then
            w = 0
        elseif reason.key == "need" then
            w = reason.w * 1.25
        end
        reason.w, reason.open = w, true
        if math.abs(w) >= 0.02 then out[#out + 1] = reason end
    end
    for _, term in ipairs(deal.terms) do Weigh.terms[term.kind](model, me, you, term, add, deal) end
    if #deal.terms == 0 and not (pay and (pay.credits or pay.good or pay.join)) then add("gift", 0.05) end
    local purse = Weigh.purse(model, me)
    local got, paid = Weigh.gift(model, me, get), Weigh.gift(model, me, pay)
    if got > 0 then add("youGive", weightOf(got, purse), { good = get.good, n = got }) end
    if paid > 0 then
        local faction = model.factions[me]
        add("theyGive", -1.1 * weightOf(paid, purse), { good = pay.good, n = paid })
        if (pay.credits or 0) > faction.treasury * 0.5 then add("cannotPay", -1, { block = true }) end
    end
    if get and get.join then add("youJoin", 0.45, { who = get.join }) end
    if pay and pay.join then Weigh.joining(model, me, you, pay.join, add) end
    table.sort(out, function(a, b)
        if (a.block or false) ~= (b.block or false) then return a.block == true end
        local wa, wb = math.abs(a.w), math.abs(b.w)
        if wa ~= wb then return wa > wb end
        if a.key ~= b.key then return a.key < b.key end
        return (a.who or 0) < (b.who or 0)
    end)
    return out
end
L.gift = function() return "A gift costs them nothing" end
L.youGive = function(who, r, you)
    return r.good and string.format("%s would bring them %s", Told.cap(who), Told.good(r.good))
        or string.format("%s %s for it", Told.cap(who), you and "pay" or "pays")
end
L.theyGive = function() return "They would have to pay for it" end
L.cannotPay = function() return "They do not have that much" end
L.youJoin = function(who, r, _, model) return Told.cap(who) .. " would fight " .. Told.name(model, r.who) end

---What going to war for another weighs on a faction.
function Weigh.joining(model, me, you, foe, add)
    if model:atWar(me, foe) then return add("alreadyFights", -1, { who = foe, block = true }) end
    if model.factions[me].liege == foe or model.factions[foe].liege == me then
        return add("ownRealm", -1, { who = foe, block = true })
    end
    add("aWar", -0.6, { who = foe })
    local ratio = Standing.power(model, foe) / math.max(0.5, Standing.power(model, me) + Standing.power(model, you))
    if ratio > 0.8 then
        add("strongFoe", -0.4 * math.min(2, ratio - 0.3), { who = foe, n = Weigh.ratio(model, me, foe) })
    end
    local feared, fear = Standing.fear(model, me)
    if feared == foe then add("fear", 0.4 * fear, { who = foe, n = Weigh.ratio(model, me, foe) }) end
end
L.alreadyFights = function(_, r, _, model) return "They fight " .. Told.name(model, r.who) .. " already" end
L.ownRealm = function(_, r, _, model) return "They are of one realm with " .. Told.name(model, r.who) end
L.aWar = function(_, r, _, model) return "A war with " .. Told.name(model, r.who) .. " costs ships" end
L.strongFoe = function(_, r, _, model)
    return Told.cap(Told.name(model, r.who)) .. " is " .. Told.times(r.n) .. " they are"
end
L.fear = L.strongFoe

---@param reasons DiploReason[]
---@return number sum, DiploReason|nil block
local function total(reasons)
    local sum = 0
    for _, reason in ipairs(reasons) do
        if reason.block then return -1, reason end
        sum = sum + reason.w
    end
    return sum, nil
end

---Whether a faction would sign, and how much it likes it.
---@param model CivModel
---@param deal DiploDeal
---@param me integer
---@return boolean, number
function Weigh.signs(model, deal, me)
    local sum, block = total(Weigh.reasons(model, deal, me))
    return not block and sum >= 0, sum
end

---A copy of a deal to change.
---@param deal DiploDeal
---@return DiploDeal
function Weigh.copy(deal)
    local function flat(t)
        local out = {}
        for k, v in pairs(t or {}) do out[k] = v end
        return out
    end
    local out = { from = deal.from, to = deal.to, give = flat(deal.give), take = flat(deal.take), terms = {} }
    for i, term in ipairs(deal.terms) do
        out.terms[i] = flat(term)
        if term.oath then out.terms[i].oath = flat(term.oath) end
    end
    return out
end

---A number of credits or units as one names it.
local function round(n)
    local step = 10 ^ math.max(1, math.floor(math.log10(math.max(n, 1))) - 1)
    return math.ceil(n / step) * step
end
Weigh.round = round

---What more `you` would have to give for `short` more weight: credits.
---@return number|nil
local function creditsFor(short, given, purse)
    local want = weightOf(given, purse) + short + 1e-4
    if want >= GIFT * 0.98 then return nil end
    return -purse * math.log(1 - want / GIFT) - given
end

---The oath's softer forms, for a deal with one.
---@type fun(deal: DiploDeal, me: integer): { deal: DiploDeal, text: string, oath: DiploOath }[]
Weigh.softer = function() return {} end

---What a faction says to a deal.
---@param model CivModel
---@param deal DiploDeal
---@param me integer
---@return DiploAnswer
function Weigh.answer(model, deal, me)
    local reasons = Weigh.reasons(model, deal, me)
    local sum, block = total(reasons)
    local out = { answer = "yes", score = sum, reasons = reasons, missing = {} }
    if not block and sum >= 0 then return out end
    out.main = block
    for _, reason in ipairs(reasons) do
        if not out.main and reason.w < 0 then out.main = reason end
    end
    local you, get = sides(deal, me)
    local gives = deal.from == me and "take" or "give"
    -- Each way out is weighed as the deal it makes: only one that would be signed is offered.
    local function try(changed, entry)
        if Weigh.signs(model, changed, me) then out.missing[#out.missing + 1] = entry end
    end
    if not block and sum > -ALMOST then
        local purse = Weigh.purse(model, me)
        local more = creditsFor(-sum, Weigh.gift(model, me, get), purse)
        local short = Standing.goodsOf(model, me)
        local good = get and get.good or short[1]
        if more and good then
            local n = round(more / Weigh.worthOf(model, me, good))
            local changed = Weigh.copy(deal)
            changed[gives].good, changed[gives].n = good, (changed[gives].n or 0) + n
            if changed[gives].n <= MOST_UNITS then
                try(changed, { give = { good = good, n = n }, text = string.format("%s %s%s", Told.number(n),
                    get and get.good and "more " or "", Told.good(good)) })
            end
        end
        if more then
            local credits = round(more)
            local changed = Weigh.copy(deal)
            changed[gives].credits = (changed[gives].credits or 0) + credits
            try(changed, { give = { credits = credits }, text = Told.number(credits)
                .. (get and get.credits and " cr more" or " cr") })
        end
    end
    for i, term in ipairs(#deal.terms > 1 and deal.terms or {}) do
        local changed = Weigh.copy(deal)
        table.remove(changed.terms, i)
        try(changed, { without = term.kind, text = "without " .. Accords.KINDS[term.kind].name })
    end
    for _, form in ipairs(Weigh.softer(deal, me)) do
        try(form.deal, { oath = form.oath, text = form.text })
    end
    out.answer = #out.missing > 0 and "almost" or "no"
    out.never = block ~= nil and #out.missing == 0
    out.you = you
    return out
end

---A leader who keeps things to themselves (careful, or ruthless) hides what stands most in the way after the first
---reason. Which one, or nil when nothing is hidden, or it is known (`model.accords.known`). What they think of the
---other anyway (`DiploReason.open`) is no secret.
---@param model CivModel
---@param me integer
---@param reasons DiploReason[]
---@return integer|nil index
function Weigh.hidden(model, me, reasons)
    local character = characterOf(model, me)
    if character.fairness > 0.3 and character.caution < 0.8 then return nil end
    local known = model.accords and model.accords.known
    if known and known[me] == Accords.leader(model, me) then return nil end
    local seen = false
    for i, reason in ipairs(reasons) do
        if reason.w < 0 and not reason.block then
            if seen and not reason.open then return i end
            seen = true
        end
    end
    return nil
end

---Whether a side would rather have peace when a truce ends.
---@param model CivModel
---@param accord DiploAccord
---@param me integer
---@return boolean, DiploReason[] reasons
function Weigh.wantsPeace(model, accord, me)
    local deal = { from = accord.a, to = accord.b, terms = { { kind = "truce", peace = true } }, give = {}, take = {} }
    return (Weigh.signs(model, deal, me)), Weigh.reasons(model, deal, me)
end

local Why = require("Shared.History.Reasons").Why
-- A reason for a deal as the chronicle keeps it.
---@type table<string, fun(r: DiploReason): string, integer|nil>
local CHRONICLE = {
    need = function(r) return Why.Need, r.good end,
    trade = function() return Why.Ties, nil end,
    sameEnemy = function(r) return Why.Foe, r.who end,
    keptWord = function() return Why.Kept, nil end,
    gaveGoods = function(r) return Why.Helped, r.good end,
    youGive = function(r) if r.good then return Why.Goods, r.good end return Why.Paid, r.n end,
    tired = function() return Why.Tired, nil end,
    lost = function() return Why.Beaten, nil end,
    youStronger = function() return Why.Weaker, nil end,
    neighbours = function() return Why.Near, nil end,
}

---Why a deal is made: the weightiest reason for it either side has, for the chronicle. Asked before it is signed.
---@param model CivModel
---@param deal DiploDeal
---@return { who: integer, why: string|nil, whyOf: integer|nil }
function Weigh.cause(model, deal)
    local out, most = { who = deal.from }, 0
    for _, me in ipairs({ deal.from, deal.to }) do
        local party = Standing.party(model, me)
        for _, reason in ipairs(party and not party.player and Weigh.reasons(model, deal, me) or {}) do
            local told = CHRONICLE[reason.key]
            if told and reason.w > most then
                most, out.who = reason.w, me
                out.why, out.whyOf = told(reason)
            end
        end
    end
    return out
end

---A deal the player or a realm could offer for one agreement, with nothing given.
---@param from integer
---@param to integer
---@param term DiploTerm|DiploKind
---@return DiploDeal
function Weigh.plain(from, to, term)
    if rawtype(term) == "string" then term = { kind = term } end
    return { from = from, to = to, terms = { term }, give = {}, take = {} }
end

return Weigh

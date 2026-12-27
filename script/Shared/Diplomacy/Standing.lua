local Character = require("Shared.History.Character")
local Goods = require("Shared.History.Civ.MarketProcess").Goods
local Needs = require("Shared.History.Needs")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/diplomacy.md ("Reasons")

---What two parties of the history are to each other, read from the model: how strong they are, whom they border,
---whom they fear, what they lack, and the reasons one thinks well or badly of the other. The same facts give the
---same reasons, for the player as for any realm; nothing is drawn.
---
---A party is a faction's id, or `ALONE`: the player without a faction of their own.
---@class DiploStanding
local Standing = {}

---The player without a faction.
Standing.ALONE = 0

---@class DiploReason
---@field key string What it is about; `Told.reason` has its words
---@field w number How much it counts, for (above 0) or against
---@field who integer|nil Another party it is about
---@field good integer|nil A good (`CivMarketProcess.Goods`)
---@field n number|nil A number to tell
---@field text string|nil Its words, where it brings its own (a memory)
---@field block boolean|nil Nothing outweighs it
---@field open boolean|nil It is what they think of the other anyway, not of the deal

-- A pair on their border counts as this many links, for each system both hold stations in.
local SHARED = 2
-- A word broken, or help given, is felt this many spans (`Accords.span`), less and less.
Standing.FADES = 20

---The party itself: a faction, or what the model keeps of the player alone.
---@param model CivModel
---@param id integer
---@return table|nil
function Standing.party(model, id)
    if id ~= Standing.ALONE then return model.factions[id] end
    local player = model.player
    if not player then return nil end
    player.alone = player.alone or { id = Standing.ALONE, name = "you", alive = true, player = true, fleet = 0,
        treasury = 0, wars = 0 }
    return player.alone
end

---Whom the player deals as: their own faction, or `ALONE`.
---@param model CivModel
---@return integer
function Standing.playerId(model)
    local id = model.player and model.player.faction
    local faction = id and model.factions[id]
    return faction and faction.alive and id or Standing.ALONE
end

---What a party weighs by itself: its stations, and its ships as a holding's are weighed (`CivModel:influence`).
---@param model CivModel
---@param id integer
---@return number
function Standing.strength(model, id)
    local party = Standing.party(model, id)
    if not party then return 0 end
    local sum = (party.fleet or 0) * 0.5 / model.rates.fleetPerStation
    for _, entry in ipairs(model:holdingsByFaction()[id] or {}) do sum = sum + entry[2].stations end
    return sum
end

---What a party can count on: itself, and those sworn to it.
---@param model CivModel
---@param id integer
---@return number
function Standing.power(model, id)
    local cache = model.cache
    if cache.powerAt ~= model.version or cache.powerYear ~= model.year then
        cache.power, cache.powerAt, cache.powerYear = {}, model.version, model.year
        cache.sworn = nil
    end
    local known = cache.power[id]
    if known then return known end
    if not cache.sworn then
        local by = {}
        for _, f in ipairs(model.factions) do
            if f.alive and f.liege then
                by[f.liege] = by[f.liege] or {}
                table.insert(by[f.liege], f.id)
            end
        end
        cache.sworn = by
    end
    local sum = Standing.strength(model, id)
    for _, sub in ipairs(id ~= Standing.ALONE and cache.sworn[id] or {}) do
        sum = sum + Standing.strength(model, sub)
    end
    cache.power[id] = sum
    return sum
end

---The borders between factions, by `pairKey`: the ways between their systems, and more for a system both are in.
---@param model CivModel
---@return table<number, number>
function Standing.borders(model)
    local cache = model.cache
    if cache.borders and cache.bordersAt == model.version then return cache.borders end
    local borders = {}
    for _, s in ipairs(model.systems) do
        if s.owner then
            for _, id in ipairs(Ways.from(s)) do
                local o = model.systems[id].owner
                if o and o ~= s.owner then
                    local key = model.pairKey(s.owner, o)
                    borders[key] = (borders[key] or 0) + 1
                end
            end
        end
        local list = s.holdings
        for i = 1, #list - 1 do
            for j = i + 1, #list do
                if list[i].stations > 0 and list[j].stations > 0 then
                    local key = model.pairKey(list[i].faction, list[j].faction)
                    borders[key] = (borders[key] or 0) + SHARED
                end
            end
        end
    end
    cache.borders, cache.bordersAt, cache.near = borders, model.version, nil
    return borders
end

---The living factions a faction borders, in id order.
---@param model CivModel
---@param id integer
---@return integer[]
function Standing.neighbours(model, id)
    local borders = Standing.borders(model)
    local near = model.cache.near
    if not near then
        near = {}
        for key in pairs(borders) do
            local a, b = model.pairOf(key)
            near[a], near[b] = near[a] or {}, near[b] or {}
            table.insert(near[a], b)
            table.insert(near[b], a)
        end
        for _, list in pairs(near) do table.sort(list) end
        model.cache.near = near
    end
    local out = {}
    for _, other in ipairs(near[id] or {}) do
        local f = model.factions[other]
        if f and f.alive then out[#out + 1] = other end
    end
    return out
end

---Whether two parties border each other.
function Standing.adjoin(model, a, b)
    return (Standing.borders(model)[model.pairKey(a, b)] or 0) > 0
end

---The faction a faction fears most, 0..1 how much, and how many times as strong it is. Those of its own realm, and
---those it is bound to by a promise to fight, are no one to fear.
---@param model CivModel
---@param id integer
---@return integer|nil who, number fear, number ratio
function Standing.fear(model, id)
    local me = model.factions[id]
    if not me then return nil, 0, 0 end
    local own = Standing.power(model, id)
    local liege = me.liege and model.factions[me.liege]
    if liege and liege.alive then own = math.max(own, Standing.power(model, me.liege)) end
    own = math.max(own, 0.5)
    local who, most, times = nil, 0, 0
    for _, other in ipairs(Standing.neighbours(model, id)) do
        local f = model.factions[other]
        if not f.player and f.liege ~= id and me.liege ~= other and not (me.liege and f.liege == me.liege) then
            local ratio = Standing.power(model, other) / own
            local r = model.relations[model.pairKey(id, other)]
            local strained = r and (r.war and 1 or math.min(1, r.tension / model.rates.warAt)) or 0
            local fear = math.min(1, math.max(0, (ratio - 0.6) / 2.4)) * (0.35 + 0.65 * strained)
            if fear > most + 1e-9 then who, most, times = other, fear, ratio end
        end
    end
    return who, most, times
end

---A party's worst enemy: the strongest it is at war with, or nil.
---@param model CivModel
---@param id integer
---@return integer|nil
function Standing.enemy(model, id)
    local best, most = nil, -1
    local keys = {}
    for key in pairs(model.activeWars) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local a, b = model.pairOf(key)
        local other = a == id and b or b == id and a or nil
        local power = other and Standing.power(model, other)
        if power and power > most then best, most = other, power end
    end
    return best
end

---What a party runs short of that the other makes, 0..1, and which good.
---@param model CivModel
---@param id integer
---@param other integer
---@return number, integer|nil
function Standing.supplies(model, id, other)
    local me, them = model.factions[id], Standing.party(model, other)
    if not me or not them then return 0, nil end
    local best, good = 0, nil
    for _, entry in ipairs(model:holdingsByFaction()[other] or {}) do
        if entry[2].stations > 0 then
            local worth, g = Needs.worth(model, me, entry[1].id)
            if worth > best then best, good = worth, g end
        end
    end
    -- What the player's own stations and ships bring counts by what they are known to make.
    for _, g in ipairs(them.makes or {}) do
        local lack = me.needs and me.needs[g] or 0
        if lack > best then best, good = lack, g end
    end
    return best, good
end

---What a faction runs short of, the worst first, and what it has plenty of.
---@param model CivModel
---@param id integer
---@return integer[] short, integer[] plenty
function Standing.goodsOf(model, id)
    local short, plenty = {}, {}
    local faction, market, n = model.factions[id], model.market, #Goods
    local needs = faction and faction.needs or {}
    local made, used = {}, {}
    for _, entry in ipairs(market and market.made and model:holdingsByFaction()[id] or {}) do
        local base = (entry[1].id - 1) * n
        for g = 1, n do
            made[g] = (made[g] or 0) + (market.made[base + g] or 0)
            used[g] = (used[g] or 0) + (market.used[base + g] or 0)
        end
    end
    for g = 1, n do
        if (needs[g] or 0) >= 0.08 then
            short[#short + 1] = g
        elseif (made[g] or 0) > (used[g] or 0) * 1.1 then
            plenty[#plenty + 1] = g
        end
    end
    table.sort(short, function(a, b)
        if needs[a] ~= needs[b] then return needs[a] > needs[b] end
        return a < b
    end)
    return short, plenty
end

---How a faction's leader is, as values from 0 to 1 (`Character`).
---@param model CivModel
---@param id integer
---@return table<string, number>
function Standing.character(model, id)
    local faction = model.factions[id]
    local ruler = faction and faction.ruler and model.figures[faction.ruler]
    return Character.values(ruler and ruler.traits)
end

---How a party stands to another in the model's terms.
---@param model CivModel
---@param me integer
---@param you integer
---@return "war"|"truce"|"liege"|"sworn"|"realm"|"peace"
function Standing.tie(model, me, you)
    local a, b = Standing.party(model, me), Standing.party(model, you)
    local key = model.pairKey(me, you)
    if model.activeWars[key] then return model:atWar(me, you) and "war" or "truce" end
    -- A fight of the running game's, which is no war of the history's.
    local hostile = model.player and model.player.hostile
    if b and b.player and hostile and hostile[me] then
        return model.truces and model.truces[key] and "truce" or "war"
    end
    if a and a.liege == you and you ~= Standing.ALONE then return "liege" end
    if b and b.liege == me then return "sworn" end
    if a and b and a.liege and a.liege == b.liege then return "realm" end
    return "peace"
end

---The reasons a faction thinks well or badly of another party, the weightiest first.
---@param model CivModel
---@param me integer A faction
---@param you integer A party
---@return DiploReason[]
function Standing.reasons(model, me, you)
    local out = {}
    local mine, yours = model.factions[me], Standing.party(model, you)
    if not mine or not yours then return out end
    local function add(key, w, more)
        if math.abs(w) < 0.02 then return end
        local reason = more or {}
        reason.key, reason.w = key, w
        out[#out + 1] = reason
    end
    local tie = Standing.tie(model, me, you)
    if tie == "war" or tie == "truce" then add("atWar", -0.6) end
    if tie == "liege" then add("liege", 0.3) elseif tie == "sworn" then add("sworn", 0.3) end
    if tie == "realm" then add("sameLiege", 0.15) end
    -- What the player did, which the model keeps apart; what realms did to each other is their tension.
    if yours.player then
        local standing = model.player and model.player.standing and model.player.standing[me] or 0
        add(standing >= 0 and "goodDeeds" or "badDeeds", 0.6 * standing)
    end
    local r = you ~= Standing.ALONE and model.relations[model.pairKey(me, you)]
    if r and tie == "peace" then
        local strain = math.min(1, r.tension / model.rates.warAt)
        if strain > 0.25 then add("borderTrouble", -0.4 * strain) end
        if r.warEvent and model.year - r.treaty < 60 then
            add("oldWar", -0.2 * (1 - (model.year - r.treaty) / 60), { n = model.year - r.treaty })
        end
        local ra, rb = model.figures[mine.ruler], model.figures[yours.ruler]
        if ra and rb and (ra.rival == rb.id or rb.rival == ra.id) then add("rivals", -0.2) end
    end
    local lack, good = Standing.supplies(model, me, you)
    add("need", 0.4 * lack, { good = good })
    if you ~= Standing.ALONE then add("trade", 0.3 * Needs.tie(model, me, you)) end
    -- Whom each is against: my enemy is yours, or your friend.
    local enemy = Standing.enemy(model, me)
    local feared = Standing.fear(model, me)
    for _, foe in ipairs({ enemy or feared, feared ~= enemy and enemy and feared or nil }) do
        if foe ~= you then
            if model:atWar(you, foe) then
                add("sameEnemy", 0.25, { who = foe })
            elseif you ~= Standing.ALONE and Needs.tie(model, you, foe) > 0.15 then
                add("tradesWithEnemy", -0.15, { who = foe })
            end
        end
    end
    for _, source in ipairs(Standing.sources) do source(model, me, you, add) end
    table.sort(out, function(a, b)
        local wa, wb = math.abs(a.w), math.abs(b.w)
        if wa ~= wb then return wa > wb end
        if a.key ~= b.key then return a.key < b.key end
        return (a.who or 0) < (b.who or 0)
    end)
    return out
end

---More that makes reasons: `source(model, me, you, add)`.
---@type fun(model: CivModel, me: integer, you: integer, add: fun(key: string, w: number, more: table|nil))[]
Standing.sources = {}

---How a faction stands toward a party, in a word, from its reasons.
---@param model CivModel
---@param me integer
---@param you integer
---@param reasons DiploReason[]|nil
---@return "war"|"truce"|"sworn"|"liege"|"friendly"|"neutral"|"cold" word, number sum
function Standing.mood(model, me, you, reasons)
    local sum = 0
    for _, reason in ipairs(reasons or Standing.reasons(model, me, you)) do sum = sum + reason.w end
    local tie = Standing.tie(model, me, you)
    if tie == "war" or tie == "truce" or tie == "sworn" or tie == "liege" then return tie, sum end
    return sum >= 0.2 and "friendly" or sum <= -0.25 and "cold" or "neutral", sum
end

return Standing

local CivMarket = require("Shared.History.Civ.MarketProcess")
local Order = require("Shared.History.Civ.OrderProcess")
local Strategy = require("Shared.History.Civ.StrategyProcess")

-- Design: doc/script/convoys.md ("Who sends one")

---Whether a faction's leader wants a trade convoy sent between the live system and one next to it: plain data in and
---out, as the rest of the leaders' decisions (`CivStrategyProcess`). They weigh
--- - what a good sells for there over what it costs here (the history's market);
--- - what their faction is short of and could bring home from there (`CivFaction.needs`);
--- - the danger of the way: the more there is, the less comes without a guard, so the more a convoy is worth, and
---   the more it takes for a careful leader to send one.
---@class ConvoyChoice
local ConvoyChoice = {}

-- A price this many times another is as much of a gap as counts.
local LOG_WIDEST = math.log(5)

---@class ConvoyWish
---@field faction integer
---@field from integer The system it sets off from
---@field to integer The one it trades with
---@field good integer What speaks for it most (`CivMarketProcess.Goods`)
---@field home boolean Whether that is a good to bring home
---@field urge number What it is worth to the leader
---@field danger number 0..1

---How far one price is over another, 0 (not at all) to 1.
---@param high number
---@param low number
---@return number
local function gap(high, low)
    if low <= 0 or high <= low then return 0 end
    return math.min(1, math.log(high / low) / LOG_WIDEST)
end

---What a convoy of a faction from one system to another is worth to its leader, or nil when they won't send it.
---@param model CivModel
---@param faction CivFaction
---@param from integer
---@param to integer
---@param cfg table `StrategyConfig.convoys`
---@return ConvoyWish|nil
function ConvoyChoice.weigh(model, faction, from, to, cfg)
    local market = model.market
    if not market or not faction.alive or faction.player or Order.isFreehold(faction) then return nil end
    local holder = model.systems[to].owner
    if not holder or (holder ~= faction.id and model:atWar(faction.id, holder)) then return nil end
    local n = #CivMarket.Goods
    local here, there = (from - 1) * n, (to - 1) * n
    local profit, sells, need, buys = 0, nil, 0, nil
    for g = 1, n do
        local cost, worth = market.price[here + g], market.price[there + g]
        if market.stock[here + g] > 0 and market.used[there + g] > 0 then
            local gain = gap(worth, cost)
            if gain > profit then profit, sells = gain, g end
        end
        if market.stock[there + g] > 0 then
            local relief = (faction.needs and faction.needs[g] or 0) * gap(cost, worth)
            if relief > need then need, buys = relief, g end
        end
    end
    -- With nothing to sell there, a convoy has nothing to buy with.
    if not sells then return nil end
    local danger = math.max(Order.lawlessness(model.systems[from]), Order.lawlessness(model.systems[to]))
    local urge = (profit + cfg.needWeight * need) * (1 + danger)
    local least = cfg.least * (1 + danger * (1 - Strategy.boldness(model, faction)))
    if urge < least then return nil end
    local home = cfg.needWeight * need > profit
    return { faction = faction.id, from = from, to = to, good = home and buys or sells, home = home, urge = urge,
        danger = danger }
end

---The convoys the leaders want sent now, the one worth most first: a leader's best of those out of the live system,
---for each faction with a station there, and of those into it, for the holder of each system next to it.
---@param model CivModel
---@param system integer The live system
---@param routes integer[] The systems its working gates lead to
---@param here integer[] The factions with a station in it
---@param cfg table `StrategyConfig.convoys`
---@return ConvoyWish[]
function ConvoyChoice.wishes(model, system, routes, here, cfg)
    local list = {}
    for _, id in ipairs(here) do
        local best
        for _, there in ipairs(routes) do
            local wish = ConvoyChoice.weigh(model, model.factions[id], system, there, cfg)
            if wish and (not best or wish.urge > best.urge) then best = wish end
        end
        list[#list + 1] = best
    end
    for _, there in ipairs(routes) do
        local holder = model.systems[there].owner
        list[#list + 1] = holder and ConvoyChoice.weigh(model, model.factions[holder], there, system, cfg)
    end
    table.sort(list, function(a, b)
        if a.urge ~= b.urge then return a.urge > b.urge end
        if a.faction ~= b.faction then return a.faction < b.faction end
        if a.from ~= b.from then return a.from < b.from end
        return a.to < b.to
    end)
    return list
end

---Why a leader wants a convoy, in words.
---@param model CivModel
---@param wish ConvoyWish
---@return string
function ConvoyChoice.reason(model, wish)
    local good = CivMarket.Goods[wish.good].name
    return string.format(wish.home and "it is short of %s, which %s has" or "%s sells well at %s", good,
        model.systems[wish.to].name or ("system " .. wish.to))
end

return ConvoyChoice

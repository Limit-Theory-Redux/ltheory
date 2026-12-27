-- Design: doc/script/economy.md, doc/script/system-sim.md

---How a producing station prices what it buys and sells, in plain numbers: the live game's market maker
---(`MarketMakerSystem`) and the fast simulation of a system (`Shared/Sim/SystemSim`) go by the same rules. No
---entities and no globals: a station is its lines (`ProductionLine`'s `recipe` and `size`), and what it holds and
---reckons with is asked for by item id.
---
---The factors are `MarketRules.Defaults`; every function takes the ones to go by as `cfg`.
---@class MarketRules
local MarketRules = {}

---@class MarketRulesConfig
MarketRules.Defaults = {
    -- A bid's price over the reference: at an empty stock, and at the target.
    bidEmptyFactor = 1.5,
    bidFullFactor = 0.8,
    -- An ask's price over the reference: at an empty stock, and at twice the target or more.
    askEmptyFactor = 1.3,
    askGlutFactor = 0.75,
    -- The reference stays within these multiples of the item's start price.
    minReferenceFactor = 0.25,
    maxReferenceFactor = 4,
    -- The share of its balance a station commits to its bids.
    bidBudgetShare = 0.8,
    -- The share of that budget kept for the inputs only `optional` lines use, when it buys any.
    sidelineBudgetShare = 0.15,
    -- Freight contracts: posted below this share of an input's target; the fee a unit is this share
    -- of the bid at an empty stock (less as it fills); the station commits at most this share of its
    -- balance to them.
    freightBelow = 0.25,
    freightFeeShare = 0.25,
    freightBudgetShare = 0.05,
    -- Its Supply projects are done at this share of the input's target stock, and given up after this long.
    supplyDoneShare = 0.5,
    supplyGiveUpS = 1800,
    -- An output's ask is at least this multiple of what its inputs cost the station.
    costFloorFactor = 1.0,
    -- An output's ask is at most this share of the best bid for it at another station (a hauler's
    -- margin is the rest), and at least its glut price.
    downstreamShare = 0.9,
    -- A line's inputs are bid for at most this share of what its cycle is worth (income and outputs).
    bidCeilingFactor = 0.85,
}

---The price an item is reckoned at on a market: its shifting equilibrium, within bounds of its start price.
---@param cfg MarketRulesConfig
---@param start number
---@param shifting number|nil
---@return number
function MarketRules.reference(cfg, start, shifting)
    return math.max(start * cfg.minReferenceFactor, math.min(start * cfg.maxReferenceFactor, shifting or start))
end

---@param cfg MarketRulesConfig
---@param reference number
---@param fill number Stock over target
---@return integer
function MarketRules.bidPrice(cfg, reference, fill)
    local t = math.min(1, math.max(0, fill))
    return math.max(1, math.floor(reference * (cfg.bidEmptyFactor + (cfg.bidFullFactor - cfg.bidEmptyFactor) * t)))
end

---@param cfg MarketRulesConfig
---@param reference number
---@param fill number Stock over target
---@return integer
function MarketRules.askPrice(cfg, reference, fill)
    local t = math.min(1, math.max(0, fill / 2))
    return math.max(1, math.ceil(reference * (cfg.askEmptyFactor + (cfg.askGlutFactor - cfg.askEmptyFactor) * t)))
end

---What a unit of an output costs the station in inputs, at their reference prices (the cheapest of its
---lines that make it; 0 when one makes it from nothing); nil for an item none of its lines makes.
---@param lines ProductionLine[]
---@param referenceOf fun(itemId: integer): number
---@param itemId integer
---@return number|nil
function MarketRules.costOf(lines, referenceOf, itemId)
    local cheapest = nil
    for _, line in ipairs(lines) do
        local recipe, made, units = line.recipe, 0, 0
        for _, stack in ipairs(recipe.outputs) do
            units = units + stack.count
            if stack.item.id == itemId then made = made + stack.count end
        end
        if made > 0 and #recipe.inputs == 0 then
            cheapest = 0
        elseif made > 0 then
            local cost = 0
            for _, stack in ipairs(recipe.inputs) do cost = cost + referenceOf(stack.item.id) * stack.count end
            -- A line making several outputs charges each its share by count.
            local perUnit = cost / units
            if not cheapest or perUnit < cheapest then cheapest = perUnit end
        end
    end
    return cheapest
end

---The highest price each input may be bid at (`bidCeilingFactor`): for every line that buys it,
---its bid scaled down so the line's inputs at their bids cost no more than the line's cycle is worth
---(its income and its outputs at their reference prices); the most any of its lines allows.
---@param cfg MarketRulesConfig
---@param lines ProductionLine[]
---@param referenceOf fun(itemId: integer): number
---@param needed table<integer, boolean> The inputs the station buys now
---@param bids table<integer, number> Input item id -> its bid price before the ceiling
---@return table<integer, number> ceilings Input item id -> the most it is bid at
function MarketRules.bidCeilings(cfg, lines, referenceOf, needed, bids)
    local ceilings = {}
    for _, line in ipairs(lines) do
        local recipe = line.recipe
        local worth, cost = recipe.income or 0, 0
        for _, stack in ipairs(recipe.outputs) do worth = worth + referenceOf(stack.item.id) * stack.count end
        for _, stack in ipairs(recipe.inputs) do
            cost = cost + (bids[stack.item.id] or referenceOf(stack.item.id)) * stack.count
        end
        local scale = cost > 0 and math.min(1, worth * cfg.bidCeilingFactor / cost) or 1
        for _, stack in ipairs(recipe.inputs) do
            local itemId = stack.item.id
            if needed[itemId] and bids[itemId] then
                local most = math.max(1, math.floor(bids[itemId] * scale))
                ceilings[itemId] = math.max(ceilings[itemId] or 0, most)
            end
        end
    end
    return ceilings
end

---What each input is bid at: its bid raised by `premium` (what a risky way to the station adds), then
---clipped to what its lines' cycles can pay (`bidCeilings`, worked out from the raised bids, so the
---premium shows wherever a line can afford it).
---@param cfg MarketRulesConfig
---@param lines ProductionLine[]
---@param referenceOf fun(itemId: integer): number
---@param needed table<integer, boolean>
---@param bids table<integer, number> Input item id -> its bid price before premium and ceiling
---@param premium number 1 for none
---@return table<integer, number> prices
function MarketRules.inputPrices(cfg, lines, referenceOf, needed, bids, premium)
    local raised = {}
    for itemId, bid in pairs(bids) do raised[itemId] = math.floor(bid * premium) end
    local ceilings = MarketRules.bidCeilings(cfg, lines, referenceOf, needed, raised)
    local prices = {}
    for itemId, bid in pairs(raised) do prices[itemId] = math.min(bid, ceilings[itemId] or math.huge) end
    return prices
end

---An output's ask: its price at its stock (`askPrice`), at least what its inputs cost (`costOf`), and
---then at most `downstreamShare` of the best bid elsewhere, but not under its glut price. A risk premium
---raises it within that limit.
---@param cfg MarketRulesConfig
---@param lines ProductionLine[]
---@param referenceOf fun(itemId: integer): number
---@param itemId integer
---@param fill number Stock over target
---@param downstream number|nil The best bid for it at another station
---@param risk number|nil What raiders multiply it by; nil for none
---@return integer price, number risk The share of the price without the risk that it adds
function MarketRules.outputAsk(cfg, lines, referenceOf, itemId, fill, downstream, risk)
    local reference = referenceOf(itemId)
    local price = MarketRules.askPrice(cfg, reference, fill)
    local cost = MarketRules.costOf(lines, referenceOf, itemId)
    if cost then price = math.max(price, math.ceil(cost * cfg.costFloorFactor)) end
    local most = math.huge
    if downstream then
        most = math.max(math.floor(downstream * cfg.downstreamShare), math.ceil(reference * cfg.askGlutFactor))
    end
    local plain = math.max(1, math.min(price, most))
    if not risk or risk == 1 then return plain, 0 end
    local ask = math.max(1, math.min(math.floor(price * risk + 0.5), most))
    return ask, ask / plain - 1
end

---What a station uses of each input: a cycle of each of its lines together and a second, all its lines and
---those that aren't `optional` (`chain`) apart; and what a cycle of all its lines makes. It hangs on the lines alone.
---@class MarketFlows
---@field inputs table<integer, number> Item id -> a cycle, all lines
---@field rates table<integer, number> A second
---@field chain table<integer, number> A cycle, the lines that aren't `optional`
---@field chainRates table<integer, number>
---@field outputs table<integer, number>

---@param lines ProductionLine[]
---@return MarketFlows
function MarketRules.flows(lines)
    local f = { inputs = {}, rates = {}, chain = {}, chainRates = {}, outputs = {} }
    for _, line in ipairs(lines) do
        local recipe = line.recipe
        for _, stack in ipairs(recipe.inputs) do
            local id, count = stack.item.id, stack.count * line.size
            f.inputs[id] = (f.inputs[id] or 0) + count
            f.rates[id] = (f.rates[id] or 0) + stack.count * (line.size / recipe.duration)
            if not recipe.optional then
                f.chain[id] = (f.chain[id] or 0) + count
                f.chainRates[id] = (f.chainRates[id] or 0) + count / recipe.duration
            end
        end
        for _, stack in ipairs(recipe.outputs) do
            f.outputs[stack.item.id] = (f.outputs[stack.item.id] or 0) + stack.count * line.size
        end
    end
    return f
end

---The stock a station keeps of an input: `stockCycles` cycles' worth, or what it uses while a slow supply comes in
---(`resupplyS`), whichever is more. An input the chain's lines use is stocked for those lines only.
---@param flows MarketFlows
---@param itemId integer
---@param stockCycles number
---@param resupplyS number
---@return number
function MarketRules.targetOf(flows, itemId, stockCycles, resupplyS)
    local perCycle, rate = flows.inputs[itemId], flows.rates[itemId]
    if flows.chain[itemId] then perCycle, rate = flows.chain[itemId], flows.chainRates[itemId] end
    return math.max(perCycle * stockCycles, math.ceil(rate * resupplyS))
end

---@class MarketStation
---@field lines ProductionLine[]
---@field flows MarketFlows
---@field stock fun(itemId: integer): number What it holds of an item
---@field reference fun(itemId: integer): number What an item is reckoned at there (`MarketRules.reference`)
---@field stocked fun(recipe: RecipeDefinition): boolean Whether the outputs of a recipe sit unsold
---@field balance number Its credits, none of them in bids
---@field stockCycles number
---@field resupplyS number
---@field premium number|nil What a risky way to it adds to its bids (1 without one)
---@field risk number|nil What raiders on the way to it multiply its bids by, under the same ceilings; nil for none
---@field freightRisk number|nil What they multiply its delivery fees by; nil for none
---@field larder { item: integer, target: number }|nil Rations it keeps for the crews that dock

---@class MarketBid
---@field itemId integer
---@field quantity integer
---@field price integer
---@field risk number|nil The share of the price without the risk that `MarketStation.risk` adds; nil without one

---@class MarketFee
---@field fee integer A unit
---@field wanted number Units
---@field target number The input's target stock

---What a station bids for now, and the delivery fees it would pay for the inputs it runs short of. A line whose
---outputs sit unsold idles, and the station buys no more inputs for it until they move (it would only tie its
---credits up in stock); its other lines (a colony's upkeep, which makes nothing to sell) keep buying theirs. A
---station that can't pay for every bid scales them all down alike.
---@param cfg MarketRulesConfig
---@param s MarketStation
---@return MarketBid[] bids, table<integer, MarketFee> fees, number feeCost What the fees come to, before `feeScale`
function MarketRules.bids(cfg, s)
    local flows, premium = s.flows, s.premium or 1
    local risk = s.risk ~= 1 and s.risk or nil
    local needed = {}
    for _, line in ipairs(s.lines) do
        if #line.recipe.outputs == 0 or not s.stocked(line.recipe) then
            for _, stack in ipairs(line.recipe.inputs) do needed[stack.item.id] = true end
        end
    end
    local wanted, cost = {}, 0
    local sideline, sidelineCost = {}, 0
    local fees, feeCost = {}, 0
    if s.larder then
        local id, target = s.larder.item, s.larder.target
        local stock = s.stock(id)
        if stock < target then
            local plain = MarketRules.bidPrice(cfg, s.reference(id), stock / target)
            local price = risk and math.floor(plain * risk) or plain
            wanted[#wanted + 1] = { itemId = id, quantity = target - stock, price = price,
                risk = risk and price / plain - 1 }
            cost = cost + (target - stock) * price
        end
    end
    local targets, stocks, raw = {}, {}, {}
    for itemId in pairs(flows.inputs) do
        if needed[itemId] then
            targets[itemId] = MarketRules.targetOf(flows, itemId, s.stockCycles, s.resupplyS)
            stocks[itemId] = s.stock(itemId)
            raw[itemId] = MarketRules.bidPrice(cfg, s.reference(itemId), stocks[itemId] / targets[itemId])
        end
    end
    local prices = MarketRules.inputPrices(cfg, s.lines, s.reference, needed, raw, premium * (risk or 1))
    local plain = risk and MarketRules.inputPrices(cfg, s.lines, s.reference, needed, raw, premium)
    for itemId, target in pairs(targets) do
        local stock, price = stocks[itemId], prices[itemId]
        -- Under the ceilings rounding could take a cheap good's price below the one without the risk.
        if plain then price = math.max(price, plain[itemId]) end
        local added = plain and price / plain[itemId] - 1 or nil
        if stock < target and not flows.chain[itemId] then
            sideline[#sideline + 1] = { itemId = itemId, quantity = target - stock, price = price, risk = added }
            sidelineCost = sidelineCost + (target - stock) * price
        elseif stock < target then
            wanted[#wanted + 1] = { itemId = itemId, quantity = target - stock, price = price, risk = added }
            cost = cost + (target - stock) * price
            local fill = stock / target
            if fill < cfg.freightBelow then
                local fee = math.floor(price * cfg.freightFeeShare * (s.freightRisk or 1)
                    * (1 - fill / cfg.freightBelow))
                if fee > 0 then
                    fees[itemId] = { fee = fee, wanted = target - stock, target = target }
                    feeCost = feeCost + fee * (target - stock)
                end
            end
        end
    end
    local budget = s.balance * cfg.bidBudgetShare
    local sidelineBudget = sidelineCost > 0 and budget * cfg.sidelineBudgetShare or 0
    local chainBudget = budget - sidelineBudget
    local bids = {}
    local function add(list, scale)
        for _, bid in ipairs(list) do
            bid.quantity = math.floor(bid.quantity * scale)
            if bid.quantity > 0 then bids[#bids + 1] = bid end
        end
    end
    add(wanted, cost > chainBudget and chainBudget / cost or 1)
    local left = sidelineBudget + math.max(0, chainBudget - cost)
    add(sideline, sidelineCost > left and left / sidelineCost or 1)
    return bids, fees, feeCost
end

---What the delivery fees are scaled by, so they come to `freightBudgetShare` of a balance at most.
---@param cfg MarketRulesConfig
---@param balance number
---@param feeCost number
---@return number
function MarketRules.feeScale(cfg, balance, feeCost)
    local budget = balance * cfg.freightBudgetShare
    return feeCost > budget and (feeCost > 0 and budget / feeCost or 0) or 1
end

return MarketRules

local Items = require("Shared.Registries.Items")
local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Lawlessness = require("Shared.Law.Lawlessness")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

---Keeps a producing station's orders on its own market (`MarketMakerComponent`): every interval it
---takes back its orders and posts a bid for each input of its recipes, up to its stock target, and
---an ask for all it holds of each output. A price is the market's shifting equilibrium for the item
---(which follows the trades made there), raised for an input the station is short of and an output
---it has little of, and lowered for a glut. The stock targets are the station's consumption or
---making of the item over `stockCycles` cycles; an input's target also covers its consumption over
---`resupplyS` seconds, so a slow supply (ore that miners take minutes to bring) is bid for early.
---An input whose stock has fallen below `freightBelow` of its target becomes a Supply project of the
---station's (doc/script/projects.md): a haul contract paying a fee a unit delivered on top of the bid,
---out of what the station sets aside, so a hauler is paid to bring it even where the price spread
---alone would not pay the trip.
---An output's ask never goes below what its inputs cost at the station's own market (`costOf`, times
---`costFloorFactor`): a station short of its inputs pays dear for them and passes that on, instead of
---selling at a loss. A line with no inputs (a solar array) costs nothing.
---Neither that floor nor a scarce stock's markup lifts an ask above `downstreamShare` of the best bid for
---the item at another station (the chain downstream: what its lines can pay, `bidCeilings`), though it
---never falls under the glut price (`askGlutFactor`) for it: a station short of inputs would otherwise ask
---more than the next one's cycles are worth, nothing would move, and both would starve. It sells at what
---the chain pays; its reference price, and with it what its own lines may bid, follows.
---The station's lawlessness (`LawlessnessSystem:levelOf`) puts a risk premium on both sides, more on the
---asks than on the bids, and raises the fee of its haul contracts. A premium stays under the same limits
---as the price it is on (`bidCeilings`, `downstreamShare`), and the market maker keeps the part that
---showed (`MarketMakerComponent:getRisk`) for the trade panel.
---An input's bid never goes above what the cycle it feeds is worth (`bidCeilings`): its income and
---its outputs at the station's reference prices, times `bidCeilingFactor`, shared over its inputs at
---their bids. Short of an input, a station bids it up only as far as running the line still pays: a
---colony, whose cycles earn a set income, would otherwise pay more for its steel than its cycles earn
---and run itself broke, and the chain would lose the buyer at its end.
---An input only `optional` lines use (RecipeDefs) is bid for from `sidelineBudgetShare` of the budget
---and what the other bids leave of the rest, and never becomes a Supply project: those lines run on
---what is brought. An input the chain's lines use too is stocked for those lines only, so a sideline that
---shares them (a shipyard's larger hulls) runs on what they leave, not on a target many times theirs.
---@class MarketMakerSystem
local MarketMakerSystem = Class("MarketMakerSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function MarketMakerSystem:registerVars()
    self.profiler = QuickProfiler("MarketMakerSystem", false, false)
    self.rng = require("Shared.Helpers.SimRandom").get("MarketMakerSystem")
    -- A bid's price over the reference: at an empty stock, and at the target.
    self.bidEmptyFactor = 1.5
    self.bidFullFactor = 0.8
    -- An ask's price over the reference: at an empty stock, and at twice the target or more.
    self.askEmptyFactor = 1.3
    self.askGlutFactor = 0.75
    -- The reference stays within these multiples of the item's start price.
    self.minReferenceFactor = 0.25
    self.maxReferenceFactor = 4
    -- The share of its balance a station commits to its bids.
    self.bidBudgetShare = 0.8
    -- The share of that budget kept for the inputs only `optional` lines use, when it buys any.
    self.sidelineBudgetShare = 0.15
    -- The rations a station keeps in its larder for the crews of the ships that dock (`ProvisionsSystem`
    -- feeds them from it), when it doesn't make rations itself and crews eat
    -- (`Config.game.people.provisions`).
    self.larderRations = 30
    -- Freight contracts: posted below this share of an input's target; the fee a unit is this share
    -- of the bid at an empty stock (less as it fills); the station commits at most this share of its
    -- balance to them.
    self.freightBelow = 0.25
    self.freightFeeShare = 0.25
    self.freightBudgetShare = 0.05
    -- Its Supply projects are done at this share of the input's target stock, and given up after this long.
    self.supplyDoneShare = 0.5
    self.supplyGiveUpS = 1800
    -- An output's ask is at least this multiple of what its inputs cost the station.
    self.costFloorFactor = 1.0
    -- An output's ask is at most this share of the best bid for it at another station (a hauler's
    -- margin is the rest), and at least its glut price.
    self.downstreamShare = 0.9
    -- A line's inputs are bid for at most this share of what its cycle is worth (income and outputs).
    self.bidCeilingFactor = 0.85
end

function MarketMakerSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function MarketMakerSystem:onPreSim(e)
    self:update()
end

function MarketMakerSystem:update()
    local now = MarketplaceSystem:now()
    self.profiler:start()
    for entity, maker in Registry:iterEntities(Economy.MarketMaker) do
        ---@cast maker MarketMakerComponent
        local due = maker:getNextRepostAt()
        if not due then
            -- Spread the stations' reposts over the interval from the start.
            maker:setNextRepostAt(now + self.rng:getUniformRange(0, maker:getInterval()))
        elseif now >= due then
            self:repost(entity, maker)
            maker:setNextRepostAt(now + maker:getInterval() * self.rng:getUniformRange(0.8, 1.2))
        end
    end
    self.profiler:stop()
end

---The price an item is reckoned at on a market.
---@param marketplace MarketplaceComponent
---@param itemId integer
---@return number
function MarketMakerSystem:referencePrice(marketplace, itemId)
    local start = MarketplaceSystem:getStartPrice(itemId)
    local reference = marketplace:getShiftingEquilibrium(itemId) or start
    return math.max(start * self.minReferenceFactor, math.min(start * self.maxReferenceFactor, reference))
end

---What a unit of an output costs the station in inputs, at their prices on its own market (the
---cheapest of its lines that make it; 0 when one makes it from nothing); nil for an item none of its
---lines makes.
---@param marketplace MarketplaceComponent
---@param production ProductionComponent
---@param itemId integer
---@return number|nil
function MarketMakerSystem:costOf(marketplace, production, itemId)
    local cheapest = nil
    for _, line in ipairs(production:getLines()) do
        local recipe, made = line.recipe, 0
        for _, stack in ipairs(recipe.outputs) do
            if stack.item.id == itemId then made = made + stack.count end
        end
        if made > 0 and #recipe.inputs == 0 then
            cheapest = 0
        elseif made > 0 then
            local cost = 0
            for _, stack in ipairs(recipe.inputs) do
                cost = cost + self:referencePrice(marketplace, stack.item.id) * stack.count
            end
            -- A line making several outputs charges each its share by count.
            local units = 0
            for _, stack in ipairs(recipe.outputs) do units = units + stack.count end
            local perUnit = cost / units
            if not cheapest or perUnit < cheapest then cheapest = perUnit end
        end
    end
    return cheapest
end

---The highest price each input may be bid at (`bidCeilingFactor`): for every line that buys it,
---its bid scaled down so the line's inputs at their bids cost no more than the line's cycle is worth
---(its income and its outputs at their reference prices); the most any of its lines allows.
---@param marketplace MarketplaceComponent
---@param production ProductionComponent
---@param needed table<integer, boolean> The inputs the station buys now
---@param bids table<integer, number> Input item id -> its bid price before the ceiling
---@return table<integer, number> ceilings Input item id -> the most it is bid at
function MarketMakerSystem:bidCeilings(marketplace, production, needed, bids)
    local ceilings = {}
    for _, line in ipairs(production:getLines()) do
        local recipe = line.recipe
        local worth, cost = recipe.income or 0, 0
        for _, stack in ipairs(recipe.outputs) do
            worth = worth + self:referencePrice(marketplace, stack.item.id) * stack.count
        end
        for _, stack in ipairs(recipe.inputs) do
            cost = cost + (bids[stack.item.id] or self:referencePrice(marketplace, stack.item.id)) * stack.count
        end
        local scale = cost > 0 and math.min(1, worth * self.bidCeilingFactor / cost) or 1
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

---What each input is bid at: its bid raised by `premium` (a storm near the station makes the run to
---it a risk), then clipped to what its lines' cycles can pay (`bidCeilings`, worked out from the
---raised bids, so the premium shows wherever a line can afford it).
---@param marketplace MarketplaceComponent
---@param production ProductionComponent
---@param needed table<integer, boolean>
---@param bids table<integer, number> Input item id -> its bid price before premium and ceiling
---@param premium number 1 for none
---@return table<integer, number> prices
function MarketMakerSystem:inputPrices(marketplace, production, needed, bids, premium)
    local raised = {}
    for itemId, bid in pairs(bids) do raised[itemId] = math.floor(bid * premium) end
    local ceilings = self:bidCeilings(marketplace, production, needed, raised)
    local prices = {}
    for itemId, bid in pairs(raised) do prices[itemId] = math.min(bid, ceilings[itemId] or math.huge) end
    return prices
end

---@param reference number
---@param fill number Stock over target
---@return integer
function MarketMakerSystem:bidPrice(reference, fill)
    local t = math.min(1, math.max(0, fill))
    return math.max(1, math.floor(reference * (self.bidEmptyFactor + (self.bidFullFactor - self.bidEmptyFactor) * t)))
end

---The best bid for an item at a market other than `entity`'s (the job board's last look), or nil.
---@param entity Entity
---@param itemId integer
---@return number|nil
function MarketMakerSystem:downstreamBid(entity, itemId)
    local best = nil
    for _, bid in ipairs(require("Modules.Economy.Systems.JobBoardSystem"):getBids(itemId)) do
        if bid.station.id ~= entity.id and (not best or bid.price > best) then best = bid.price end
    end
    return best
end

---An output's ask: its price at its stock (`askPrice`), at least what its inputs cost (`costOf`), and
---then at most `downstreamShare` of the best bid elsewhere (`downstreamBid`), but not under its glut price.
---@param entity Entity
---@param marketplace MarketplaceComponent
---@param production ProductionComponent
---@param itemId integer
---@param fill number Stock over target
---@param premium number|nil What risk multiplies it by, before that limit; nil for none
---@return integer price, number risk The share of the price without the premium that it adds
function MarketMakerSystem:outputAsk(entity, marketplace, production, itemId, fill, premium)
    local reference = self:referencePrice(marketplace, itemId)
    local price = self:askPrice(reference, fill)
    local cost = self:costOf(marketplace, production, itemId)
    if cost then price = math.max(price, math.ceil(cost * self.costFloorFactor)) end
    local most = math.huge
    local bid = self:downstreamBid(entity, itemId)
    if bid then most = math.max(math.floor(bid * self.downstreamShare), math.ceil(reference * self.askGlutFactor)) end
    local plain = math.max(1, math.min(price, most))
    local ask = math.max(1, math.min(math.floor(price * (premium or 1) + 0.5), most))
    return ask, ask / plain - 1
end

---@param reference number
---@param fill number Stock over target
---@return integer
function MarketMakerSystem:askPrice(reference, fill)
    local t = math.min(1, math.max(0, fill / 2))
    return math.max(1, math.ceil(reference * (self.askEmptyFactor + (self.askGlutFactor - self.askEmptyFactor) * t)))
end

---Takes back the station's orders and posts its bids and asks again.
---@param entity Entity
---@param maker MarketMakerComponent
function MarketMakerSystem:repost(entity, maker)
    local marketplace = entity:get(Economy.Marketplace)
    local production = entity:get(Economy.Production)
    local inventory = entity:get(Economy.Inventory)
    if not marketplace or not production or not inventory then return end

    -- Taking the orders back first returns their escrow, so the stock and balance below are whole.
    MarketplaceSystem:cancelOrdersOf(entity, entity)
    local inputs, outputs = production:getFlows()
    local inputRates = production:getRates()
    local ttl = maker:getInterval() * 2

    -- A line whose outputs sit unsold idles, and the station buys no more inputs for it until they
    -- move (it would only tie its credits up in stock); its other lines (a colony's upkeep, which
    -- makes nothing to sell) keep buying theirs.
    local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
    local needed, chain = {}, {}
    for _, line in ipairs(production:getLines()) do
        if #line.recipe.outputs == 0 or not ProductionSystem:isStocked(entity, production, inventory, line.recipe) then
            for _, stack in ipairs(line.recipe.inputs) do needed[stack.item.id] = true end
        end
        if not line.recipe.optional then
            for _, stack in ipairs(line.recipe.inputs) do chain[stack.item.id] = true end
        end
    end
    -- What the chain's lines alone use of each input, a cycle each and per second: the stock target of an
    -- input they use.
    local chainFlows, chainRates = {}, {}
    for _, line in ipairs(production:getLines()) do
        if not line.recipe.optional then
            for _, stack in ipairs(line.recipe.inputs) do
                local id, count = stack.item.id, stack.count * line.size
                chainFlows[id] = (chainFlows[id] or 0) + count
                chainRates[id] = (chainRates[id] or 0) + count / line.recipe.duration
            end
        end
    end
    local wanted, cost = {}, 0
    local sideline, sidelineCost = {}, 0
    local fees, feeCost = {}, 0
    -- A storm near the station makes the run to it a risk: it bids more for its inputs to draw the
    -- haulers through (`WeatherSystem:premiumAt`).
    local rbc = entity:get(require("Modules.Physics.Components").RigidBody)
    local body = rbc and rbc:getRigidBody()
    local premium = body and 1 + require("Modules.Weather.Systems.WeatherSystem"):premiumAt(body:getPos()) or 1
    -- Raiders are a risk to every run, in or out: both sides and the freight fee take a premium for them.
    local lawless = require("Modules.Factions.Systems.LawlessnessSystem"):levelOf(entity)
    local askRisk, bidRisk, freightRisk = Lawlessness.premiums(lawless)
    maker:clearRisk()
    -- Its larder: rations for the crews that dock, bought like an input.
    local rationsId = Items.Consumables.Rations.id
    if Config.game.people.provisions and not outputs[rationsId] then
        local stock = InventoryManager:count(inventory, rationsId)
        if stock < self.larderRations then
            local plain = self:bidPrice(self:referencePrice(marketplace, rationsId), stock / self.larderRations)
            local price = math.floor(plain * bidRisk)
            maker:setRisk("bid", rationsId, price / plain - 1)
            wanted[#wanted + 1] = { itemId = rationsId, quantity = self.larderRations - stock, price = price }
            cost = cost + (self.larderRations - stock) * price
        end
    end
    local targets, bids = {}, {}
    for itemId, perCycle in pairs(inputs) do
        if needed[itemId] then
            local rate = inputRates[itemId]
            if chain[itemId] then perCycle, rate = chainFlows[itemId], chainRates[itemId] end
            local target = math.max(perCycle * maker:getStockCycles(), math.ceil(rate * maker:getResupplyS()))
            local stock = InventoryManager:count(inventory, itemId)
            targets[itemId] = target
            bids[itemId] = self:bidPrice(self:referencePrice(marketplace, itemId), stock / target)
        end
    end
    local prices = self:inputPrices(marketplace, production, needed, bids, premium * bidRisk)
    if lawless > 0 then
        for itemId, plain in pairs(self:inputPrices(marketplace, production, needed, bids, premium)) do
            maker:setRisk("bid", itemId, prices[itemId] / plain - 1)
        end
    end
    for itemId in pairs(inputs) do
        if not needed[itemId] then goto next_input end
        local target = targets[itemId]
        local stock = InventoryManager:count(inventory, itemId)
        if stock < target and not chain[itemId] then
            local price = prices[itemId]
            sideline[#sideline + 1] = { itemId = itemId, quantity = target - stock, price = price }
            sidelineCost = sidelineCost + (target - stock) * price
        elseif stock < target then
            local price = prices[itemId]
            wanted[#wanted + 1] = { itemId = itemId, quantity = target - stock, price = price }
            cost = cost + (target - stock) * price
            local fill = stock / target
            if fill < self.freightBelow then
                local fee = math.floor(price * self.freightFeeShare * freightRisk * (1 - fill / self.freightBelow))
                if fee > 0 then
                    fees[itemId] = { fee = fee, wanted = target - stock, target = target }
                    feeCost = feeCost + fee * (target - stock)
                end
            end
        end
        ::next_input::
    end
    -- A station that can't pay for every bid scales them all down alike.
    local budget = AccountManager:balanceOf(entity) * self.bidBudgetShare
    local sidelineBudget = sidelineCost > 0 and budget * self.sidelineBudgetShare or 0
    local chainBudget = budget - sidelineBudget
    local scale = cost > chainBudget and chainBudget / cost or 1
    for _, bid in ipairs(wanted) do
        local quantity = math.floor(bid.quantity * scale)
        if quantity > 0 then
            MarketplaceSystem:postBid(entity, entity, bid.itemId, quantity, bid.price, ttl)
        end
    end
    local left = sidelineBudget + math.max(0, chainBudget - cost)
    local sidelineScale = sidelineCost > left and left / sidelineCost or 1
    for _, bid in ipairs(sideline) do
        local quantity = math.floor(bid.quantity * sidelineScale)
        if quantity > 0 then
            MarketplaceSystem:postBid(entity, entity, bid.itemId, quantity, bid.price, ttl)
        end
    end
    -- An input it runs short of is a Supply project (doc/script/projects.md): the station sets aside
    -- what the delivery fees for it would cost (scaled down alike past `freightBudgetShare` of its
    -- balance) and posts a haul contract for it, done once its stock is back to `supplyDoneShare` of
    -- the target, given up after `supplyGiveUpS`. Its market fees stay at none.
    local feeBudget = AccountManager:balanceOf(entity) * self.freightBudgetShare
    local feeScale = feeCost > feeBudget and (feeCost > 0 and feeBudget / feeCost or 0) or 1
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local open = {}
    for _, project in ipairs(ProjectManager:openOf(entity.id, "Supply")) do
        open[ProjectManager:dataOf(project).target.item] = true
    end
    for itemId, need in pairs(fees) do
        local budget = math.floor(need.fee * feeScale) * need.wanted
        if not open[itemId] and budget > 0 then
            ProjectManager:create({ kind = "Supply", ownerId = entity.id, budget = budget,
                target = { station = entity.id, item = itemId, quantity = math.ceil(need.target * self.supplyDoneShare) },
                failIf = { "After", time = MarketplaceSystem:now() + self.supplyGiveUpS } })
        end
    end

    for itemId, perCycle in pairs(outputs) do
        -- An item the station also consumes is kept for its own lines.
        if not inputs[itemId] then
            local stock = InventoryManager:count(inventory, itemId)
            if stock > 0 then
                local target = perCycle * maker:getStockCycles()
                local price, risk = self:outputAsk(entity, marketplace, production, itemId, stock / target, askRisk)
                maker:setRisk("ask", itemId, risk)
                MarketplaceSystem:postAsk(entity, entity, itemId, stock, price, ttl)
            end
        end
    end
end

return MarketMakerSystem()

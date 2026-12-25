local Items = require("Shared.Registries.Items")
local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Lawlessness = require("Shared.Law.Lawlessness")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local MarketRules = require("Shared.Economy.MarketRules")

---Keeps a producing station's orders on its own market (`MarketMakerComponent`): every interval it
---takes back its orders and posts a bid for each input of its recipes, up to its stock target, and
---an ask for all it holds of each output. The prices are `MarketRules`' (shared with the fast simulation of a
---system, `Shared/Sim/SystemSim`). A price is the market's shifting equilibrium for the item
---(which follows the trades made there), raised for an input the station is short of and an output
---it has little of, and lowered for a glut. The stock targets are the station's consumption or
---making of the item over `stockCycles` cycles; an input's target also covers its consumption over
---`resupplyS` seconds, so a slow supply (ore that miners take minutes to bring) is bid for early.
---An input whose stock has fallen below `freightBelow` of its target becomes a Supply project of the
---station's (doc/script/projects.md): a haul contract paying a fee a unit delivered on top of the bid,
---out of what the station sets aside, so a hauler is paid to bring it even where the price spread
---alone would not pay the trip.
---An output's ask never goes below what its inputs cost at the station's own market (`MarketRules.costOf`, times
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
    -- The factors of its prices and budgets (`MarketRules.Defaults`).
    for name, value in pairs(MarketRules.Defaults) do self[name] = value end
    -- The rations a station keeps in its larder for the crews of the ships that dock (`ProvisionsSystem`
    -- feeds them from it), when it doesn't make rations itself and crews eat
    -- (`Config.game.people.provisions`).
    self.larderRations = 30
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
    return MarketRules.reference(self, MarketplaceSystem:getStartPrice(itemId),
        marketplace:getShiftingEquilibrium(itemId))
end

---What each input is bid at (`MarketRules.inputPrices`).
---@param marketplace MarketplaceComponent
---@param production ProductionComponent
---@param needed table<integer, boolean>
---@param bids table<integer, number> Input item id -> its bid price before premium and ceiling
---@param premium number 1 for none
---@return table<integer, number> prices
function MarketMakerSystem:inputPrices(marketplace, production, needed, bids, premium)
    local function referenceOf(itemId) return self:referencePrice(marketplace, itemId) end
    return MarketRules.inputPrices(self, production:getLines(), referenceOf, needed, bids, premium)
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
    local ttl = maker:getInterval() * 2
    local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
    local lines = production:getLines()
    local flows = MarketRules.flows(lines)
    local function stockOf(itemId) return InventoryManager:count(inventory, itemId) end
    local function referenceOf(itemId) return self:referencePrice(marketplace, itemId) end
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
    local larder = Config.game.people.provisions and not flows.outputs[rationsId]
        and { item = rationsId, target = self.larderRations } or nil
    local bids, fees, feeCost = MarketRules.bids(self, {
        lines = lines, flows = flows, stock = stockOf, reference = referenceOf,
        stocked = function(recipe) return ProductionSystem:isStocked(entity, production, inventory, recipe) end,
        balance = AccountManager:balanceOf(entity), stockCycles = maker:getStockCycles(),
        resupplyS = maker:getResupplyS(), premium = premium, risk = bidRisk, freightRisk = freightRisk,
        larder = larder,
    })
    for _, bid in ipairs(bids) do
        maker:setRisk("bid", bid.itemId, bid.risk or 0)
        MarketplaceSystem:postBid(entity, entity, bid.itemId, bid.quantity, bid.price, ttl)
    end
    -- An input it runs short of is a Supply project (doc/script/projects.md): the station sets aside
    -- what the delivery fees for it would cost (scaled down alike past `freightBudgetShare` of its
    -- balance) and posts a haul contract for it, done once its stock is back to `supplyDoneShare` of
    -- the target, given up after `supplyGiveUpS`. Its market fees stay at none.
    local feeScale = MarketRules.feeScale(self, AccountManager:balanceOf(entity), feeCost)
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

    for itemId, perCycle in pairs(flows.outputs) do
        -- An item the station also consumes is kept for its own lines.
        if not flows.inputs[itemId] then
            local stock = stockOf(itemId)
            if stock > 0 then
                local target = perCycle * maker:getStockCycles()
                local price, risk = MarketRules.outputAsk(self, lines, referenceOf, itemId, stock / target,
                    self:downstreamBid(entity, itemId), askRisk)
                maker:setRisk("ask", itemId, risk)
                MarketplaceSystem:postAsk(entity, entity, itemId, stock, price, ttl)
            end
        end
    end
end

return MarketMakerSystem()

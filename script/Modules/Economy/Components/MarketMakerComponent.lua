local Component = require("Core.ECS.Component")

---Makes an entity (a station with production) keep orders on its own market: bids for the inputs
---of its recipes, asks for their outputs. `MarketMakerSystem` posts them again every `interval`
---seconds, priced by how the stock of each item compares to its target.
---@class MarketMakerComponent: Component
---@overload fun(self: MarketMakerComponent, stockCycles: number|nil, interval: number|nil, resupplyS: number|nil): MarketMakerComponent subclass internal
---@overload fun(stockCycles: number|nil, interval: number|nil, resupplyS: number|nil): MarketMakerComponent subclass external
local MarketMakerComponent = Subclass("MarketMakerComponent", Component, function(self, stockCycles, interval, resupplyS)
    self:setComponentName("EconomyMarketMaker")

    -- The stock of an item the station aims at, in cycles of what its lines consume or make of it.
    self.stockCycles = stockCycles or 8
    -- An input's stock also lasts this long at full production: what ships bring takes minutes to
    -- come (a miner's run, say), and a ship only brings what the station bids for.
    self.resupplyS = resupplyS or 240
    self.interval = interval or 6
    self.nextRepostAt = nil
    -- The risk premium in its posted prices, by side and item, as a share of the price without it. Made
    -- anew with the orders, so not saved.
    ---@type table<"bid"|"ask", table<integer, number>>
    self.risk = { bid = {}, ask = {} }
end)

---@return number cycles
function MarketMakerComponent:getStockCycles()
    return self.stockCycles
end

---@return number seconds Simulated seconds
function MarketMakerComponent:getResupplyS()
    return self.resupplyS
end

---@return number seconds
function MarketMakerComponent:getInterval()
    return self.interval
end

---@return number|nil time Simulated seconds
function MarketMakerComponent:getNextRepostAt()
    return self.nextRepostAt
end

---@param time number Simulated seconds
function MarketMakerComponent:setNextRepostAt(time)
    self.nextRepostAt = time
end

---The risk premium in the price it posts an item at: 0.06 for 6 % more; 0 without one.
---@param side "bid"|"ask"
---@param itemId integer
---@return number
function MarketMakerComponent:getRisk(side, itemId)
    return self.risk[side][itemId] or 0
end

---@param side "bid"|"ask"
---@param itemId integer
---@param share number
function MarketMakerComponent:setRisk(side, itemId, share)
    self.risk[side][itemId] = share
end

---Forgets the premiums of the orders it takes back.
function MarketMakerComponent:clearRisk()
    local bid, ask = self.risk.bid, self.risk.ask
    for itemId in pairs(bid) do bid[itemId] = nil end
    for itemId in pairs(ask) do ask[itemId] = nil end
end

return MarketMakerComponent

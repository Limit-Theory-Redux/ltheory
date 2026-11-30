local Component = require("Core.ECS.Component")

---Makes a station a fence, a black market (`FenceSystem`): it bids for any goods at `buyShare` of
---their start price, up to `stockCap` of each, and sells what it holds at `sellShare` of it. Captains
---of any faction trade there (`JobPlanner` takes its station as open to all), and raiders whose
---faction keeps one sell their loot to it.
---@class FenceComponent: Component
---@overload fun(self: FenceComponent, buyShare: number|nil, sellShare: number|nil): FenceComponent subclass internal
---@overload fun(buyShare: number|nil, sellShare: number|nil): FenceComponent subclass external
local FenceComponent = Subclass("FenceComponent", Component, function(self, buyShare, sellShare)
    self:setComponentName("EconomyFence")
    self.buyShare = buyShare or 0.5
    self.sellShare = sellShare or 0.75
    self.stockCap = 60
    -- Seconds between reposts of its orders.
    self.interval = 10
    self.nextRepostAt = nil
end)

---@return number share Of an item's start price it bids
function FenceComponent:getBuyShare()
    return self.buyShare
end

---@return number share Of an item's start price it asks
function FenceComponent:getSellShare()
    return self.sellShare
end

---@return integer units The most of an item it holds before it stops bidding for it
function FenceComponent:getStockCap()
    return self.stockCap
end

---@return number seconds
function FenceComponent:getInterval()
    return self.interval
end

---@return number|nil seconds Economy time of its next repost
function FenceComponent:getNextRepostAt()
    return self.nextRepostAt
end

---@param at number
function FenceComponent:setNextRepostAt(at)
    self.nextRepostAt = at
end

return FenceComponent

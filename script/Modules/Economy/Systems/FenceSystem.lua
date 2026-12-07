local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

---Keeps the fences' orders (`FenceComponent`, a black market): every interval a fence takes back its
---orders and posts a bid for each item traded on the system's markets, up to its stock cap, at its
---buy share of the item's start price, out of `budgetShare` of its balance; and an ask for all it
---holds of each item at its sell share. Runs at PreSim.
---@class FenceSystem
local FenceSystem = Class("FenceSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function FenceSystem:registerVars()
    self.profiler = QuickProfiler("FenceSystem", false, false)
    self.budgetShare = 0.5
end

function FenceSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function FenceSystem:onPreSim(e)
    local now = MarketplaceSystem:now()
    self.profiler:start()
    for entity, fence in Registry:iterEntities(Economy.Fence) do
        local due = fence:getNextRepostAt()
        if not due or now >= due then
            self:repost(entity, fence)
            fence:setNextRepostAt(now + fence:getInterval())
        end
    end
    self.profiler:stop()
end

---The items traded on the system's markets other than the fences'.
---@return integer[]
local function tradedItems()
    local seen, list = {}, {}
    for station, marketplace in Registry:iterEntities(Economy.Marketplace) do
        if not station:get(Economy.Fence) then
            for _, orders in ipairs({ marketplace:getBids(), marketplace:getAsks() }) do
                for _, order in ipairs(orders) do
                    if Registry:hasEntity(order) then
                        local itemId = order:get(Economy.Item):getItem()
                        if not seen[itemId] then seen[itemId], list[#list + 1] = true, itemId end
                    end
                end
            end
        end
    end
    table.sort(list)
    return list
end

---Takes back the fence's orders and posts its bids and asks again.
---@param entity Entity
---@param fence FenceComponent
function FenceSystem:repost(entity, fence)
    local inventory = entity:get(Economy.Inventory)
    if not inventory or not entity:get(Economy.Marketplace) then return end
    MarketplaceSystem:cancelOrdersOf(entity, entity)
    local ttl = fence:getInterval() * 2
    local budget = AccountManager:balanceOf(entity) * self.budgetShare
    for _, itemId in ipairs(tradedItems()) do
        local start = MarketplaceSystem:getStartPrice(itemId)
        local held = InventoryManager:count(inventory, itemId)
        local price = math.max(1, math.floor(start * fence:getBuyShare()))
        local quantity = math.min(fence:getStockCap() - held, math.floor(budget / price),
            InventoryManager:getRoomFor(inventory, itemId))
        if quantity > 0 then
            MarketplaceSystem:postBid(entity, entity, itemId, quantity, price, ttl)
            budget = budget - quantity * price
        end
    end
    for itemId in pairs(inventory:getInventory()) do
        local held = InventoryManager:count(inventory, itemId)
        if held > 0 then
            local price = math.max(1, math.ceil(MarketplaceSystem:getStartPrice(itemId) * fence:getSellShare()))
            MarketplaceSystem:postAsk(entity, entity, itemId, held, price, ttl)
        end
    end
end

---The fence a faction keeps (its own station with a `FenceComponent`), or nil.
---@param faction Entity|nil
---@return Entity|nil
function FenceSystem:fenceOf(faction)
    if not faction then return nil end
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    for entity in Registry:view(Economy.Fence) do
        local owner = FactionManager:factionOf(entity)
        if owner and owner.id == faction.id then return entity end
    end
    return nil
end

return FenceSystem()

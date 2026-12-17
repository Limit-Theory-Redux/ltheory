local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

---Runs production: each line (a production module) of a `ProductionComponent` starts a cycle when the
---entity's inventory holds the recipe's inputs times the module's size, takes them, and after the
---recipe's duration puts the outputs into the inventory and pays the income, both times its size. A line with outputs idles while the entity already holds
---`stockCapCycles` cycles' worth of every one of its outputs (its asks on its own market included;
---a cycle's worth is all its lines make of the item a cycle): a station with several recipes keeps
---making what runs short and stops making what piles up. Each line counts the time it spends running,
---stocked up, starved of an input or blocked for room (`ProductionLine.time`, its station's uptime).
---A line that waits (stocked, starved or blocked) looks at its inventory and market again only every
---`waitCheckS`, and counts the time between under what it waits for: the looks cost far more than a
---frame's bookkeeping, and a cycle lasts many seconds. Also regrows natural yields (`YieldComponent`).
---Runs on simulated time, at PreSim.
---@class ProductionSystem
local ProductionSystem = Class("ProductionSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function ProductionSystem:registerVars()
    self.profiler = QuickProfiler("ProductionSystem", false, false)
    -- Simulated seconds this system has run; a waiting line's next look is due on it.
    self.time = 0
    -- Simulated seconds between a waiting line's looks at its inventory and market (0: every step).
    self.waitCheckS = 1
end

function ProductionSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function ProductionSystem:onPreSim(e)
    self:update(e:deltaTime())
end

---@param inventory InventoryComponent
---@param line ProductionLine
---@return boolean
local function hasInputs(inventory, line)
    for _, stack in ipairs(line.recipe.inputs) do
        if InventoryManager:count(inventory, stack.item.id) < stack.count * line.size then return false end
    end
    return true
end

---@param inventory InventoryComponent
---@param line ProductionLine
---@return boolean
local function hasRoomForOutputs(inventory, line)
    for _, stack in ipairs(line.recipe.outputs) do
        if InventoryManager:getRoomFor(inventory, stack.item.id) < stack.count * line.size then return false end
    end
    return true
end

---@param dt number Seconds
function ProductionSystem:update(dt)
    if dt <= 0 then return end
    self.profiler:start()
    self.time = self.time + dt
    for entity, production, inventory in Registry:iterEntities(Economy.Production, Economy.Inventory) do
        for _, line in ipairs(production:getLines()) do
            local waiting = line.waiting
            if waiting and self.time < line.checkAt then
                line.time[waiting] = line.time[waiting] + dt
            else
                waiting = self:stepLine(entity, production, inventory, line, dt)
                line.waiting, line.checkAt = waiting, waiting and self.time + self.waitCheckS or nil
            end
        end
    end
    for _, yield, quantity in Registry:iterEntities(Economy.Yield, Economy.Quantity) do
        self:regrow(yield, quantity, dt)
    end
    self.profiler:stop()
end

---Whether the entity holds `stockCapCycles` cycles' worth of every output of `recipe` (all its lines'
---outputs without one), in its inventory and its asks on its own market.
---@param entity Entity
---@param production ProductionComponent
---@param inventory InventoryComponent
---@param recipe RecipeDefinition|nil
---@return boolean
function ProductionSystem:isStocked(entity, production, inventory, recipe)
    local _, outputs = production:getFlows()
    local any = false
    for itemId, perCycle in pairs(outputs) do
        local mine = not recipe
        if recipe then
            for _, stack in ipairs(recipe.outputs) do
                if stack.item.id == itemId then mine = true break end
            end
        end
        if not mine then goto next_item end
        any = true
        local held = InventoryManager:count(inventory, itemId)
        if entity:get(Economy.Marketplace) then held = held + MarketplaceSystem:goodsHeldBy(entity, entity, itemId) end
        if held < perCycle * production:getStockCapCycles() then return false end
        ::next_item::
    end
    return any
end

---One step of a line: idle while its outputs are stocked up, else `updateLine`.
---@param entity Entity
---@param production ProductionComponent
---@param inventory InventoryComponent
---@param line ProductionLine
---@param dt number
---@return string|nil waiting "stocked", "starved" or "blocked" while the line waits; nil while it runs
function ProductionSystem:stepLine(entity, production, inventory, line, dt)
    if not line.running and #line.recipe.outputs > 0 and self:isStocked(entity, production, inventory, line.recipe) then
        line.time.stocked = line.time.stocked + dt
        return "stocked"
    end
    return self:updateLine(entity, inventory, line, dt)
end

---@param entity Entity
---@param inventory InventoryComponent
---@param line ProductionLine
---@param dt number
---@return string|nil waiting "starved" or "blocked" while the line waits; nil while it runs
function ProductionSystem:updateLine(entity, inventory, line, dt)
    local recipe, size = line.recipe, line.size
    if not line.running then
        if not hasInputs(inventory, line) then
            line.time.starved = line.time.starved + dt
            return "starved"
        end
        if not hasRoomForOutputs(inventory, line) then
            line.time.blocked = line.time.blocked + dt
            return "blocked"
        end
        for _, stack in ipairs(recipe.inputs) do
            InventoryManager:remove(inventory, stack.item.id, stack.count * size)
        end
        line.running, line.progress = true, 0
    end

    -- A cycle past its duration whose outputs don't fit waits for room: the cycle ends when there is.
    if line.progress >= recipe.duration and not hasRoomForOutputs(inventory, line) then
        line.time.blocked = line.time.blocked + dt
        return "blocked"
    end
    line.time.running = line.time.running + dt
    line.progress = line.progress + dt
    if line.progress < recipe.duration then return end
    if not hasRoomForOutputs(inventory, line) then return end

    for _, stack in ipairs(recipe.outputs) do
        InventoryManager:add(inventory, stack.item.id, stack.count * size)
    end
    if recipe.income then
        AccountManager:deposit(AccountManager:accountOf(entity), recipe.income * size, "income")
    end
    line.running, line.progress = false, 0
    line.cycles = line.cycles + 1
end

---A station's uptime in words: "up 72% (starved 20%, stocked 8%)", the states other than running
---that took any time, the largest first; nil for a station without lines or time yet.
---@param production ProductionComponent|nil
---@return string|nil
function ProductionSystem:uptimeText(production)
    if not production or #production:getLines() == 0 then return nil end
    local time, uptime = production:getUptime()
    local all = time.running + time.stocked + time.starved + time.blocked
    if all <= 0 then return nil end
    local idle = {}
    for _, state in ipairs({ "starved", "stocked", "blocked" }) do
        if time[state] > 0 then idle[#idle + 1] = { state = state, share = time[state] / all } end
    end
    table.sort(idle, function(a, b) return a.share > b.share end)
    local parts = {}
    for _, entry in ipairs(idle) do parts[#parts + 1] = string.format("%s %.0f%%", entry.state, entry.share * 100) end
    return string.format("up %.0f%%%s", uptime * 100, #parts > 0 and (" (" .. table.concat(parts, ", ") .. ")") or "")
end

---@param yield YieldComponent
---@param quantity QuantityComponent
---@param dt number
function ProductionSystem:regrow(yield, quantity, dt)
    local current, max = quantity:getQuantity(), yield:getMaxQuantity()
    if current >= max or yield:getRegrowRate() <= 0 then
        yield:setGrowth(0)
        return
    end
    local growth = yield:getGrowth() + yield:getRegrowRate() * dt
    local whole = math.floor(growth)
    quantity:setQuantity(math.min(max, current + whole))
    yield:setGrowth(growth - whole)
end

return ProductionSystem()

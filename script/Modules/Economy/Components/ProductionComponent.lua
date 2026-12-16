local Component = require("Core.ECS.Component")

---@class ProductionLine
---@field recipe RecipeDefinition
---@field running boolean Whether a cycle has taken its inputs and is under way
---@field progress number Simulated seconds of the running cycle
---@field cycles integer Cycles finished
---@field time ProductionTime Simulated seconds spent in each state, since it was added
---@field waiting string|nil What it waits for until its next look (`ProductionSystem`): "stocked",
---"starved" or "blocked"; nil while it runs or before its first look. Not saved.
---@field checkAt number|nil When its next look is due, on `ProductionSystem.time`. Not saved.

---What a line's time went to: a cycle under way (`running`); idle with its outputs stocked up
---(`stocked`: nobody is buying); idle short of an input (`starved`); or held up for room in the
---inventory for its outputs (`blocked`).
---@class ProductionTime
---@field running number
---@field stocked number
---@field starved number
---@field blocked number

---The production lines of a station: each runs one recipe, a cycle at a time, from the inputs in the
---entity's inventory into it. `ProductionSystem` runs them.
---@class ProductionComponent: Component
---@field lines ProductionLine[]
---@overload fun(self: ProductionComponent, recipes: RecipeDefinition[]|nil, stockCapCycles: number|nil): ProductionComponent subclass internal
---@overload fun(recipes: RecipeDefinition[]|nil, stockCapCycles: number|nil): ProductionComponent subclass external
local ProductionComponent = Subclass("ProductionComponent", Component, function(self, recipes, stockCapCycles)
    self:setComponentName("EconomyProduction")

    -- A line idles while the entity holds this many cycles' worth of each output its lines make, in
    -- its inventory and its asks on its own market: nobody is buying.
    self.stockCapCycles = stockCapCycles or 16

    self.lines = {}
    for _, recipe in ipairs(recipes or {}) do self:addRecipe(recipe) end
end)

---@param recipe RecipeDefinition
function ProductionComponent:addRecipe(recipe)
    self.lines[#self.lines + 1] = { recipe = recipe, running = false, progress = 0, cycles = 0,
        time = { running = 0, stocked = 0, starved = 0, blocked = 0 } }
end

---@return number cycles
function ProductionComponent:getStockCapCycles()
    return self.stockCapCycles
end

---@return ProductionLine[]
function ProductionComponent:getLines()
    return self.lines
end

---What its lines' time went to, added up (`ProductionTime`), and the share of it they ran; its
---`optional` lines left out (they wait for what is brought, not for the chain).
---@return ProductionTime time, number uptime 0..1; 0 before any time has passed
function ProductionComponent:getUptime()
    local total = { running = 0, stocked = 0, starved = 0, blocked = 0 }
    for _, line in ipairs(self.lines) do
        if not line.recipe.optional then
            for state, seconds in pairs(line.time) do total[state] = total[state] + seconds end
        end
    end
    local all = total.running + total.stocked + total.starved + total.blocked
    return total, all > 0 and total.running / all or 0
end

---Every unit of each item the lines consume and make in one cycle each, together.
---@return table<integer, integer> inputs, table<integer, integer> outputs Item id -> count
function ProductionComponent:getFlows()
    local inputs, outputs = {}, {}
    for _, line in ipairs(self.lines) do
        for _, stack in ipairs(line.recipe.inputs) do
            inputs[stack.item.id] = (inputs[stack.item.id] or 0) + stack.count
        end
        for _, stack in ipairs(line.recipe.outputs) do
            outputs[stack.item.id] = (outputs[stack.item.id] or 0) + stack.count
        end
    end
    return inputs, outputs
end

---What the lines consume and make of each item per simulated second, all running.
---@return table<integer, number> inputs, table<integer, number> outputs Item id -> units per second
function ProductionComponent:getRates()
    local inputs, outputs = {}, {}
    for _, line in ipairs(self.lines) do
        local recipe = line.recipe
        for _, stack in ipairs(recipe.inputs) do
            inputs[stack.item.id] = (inputs[stack.item.id] or 0) + stack.count / recipe.duration
        end
        for _, stack in ipairs(recipe.outputs) do
            outputs[stack.item.id] = (outputs[stack.item.id] or 0) + stack.count / recipe.duration
        end
    end
    return inputs, outputs
end

return ProductionComponent

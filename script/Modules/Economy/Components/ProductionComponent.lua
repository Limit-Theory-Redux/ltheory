local Component = require("Core.ECS.Component")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")

---A production module of a station: one line, running one recipe its type can run. A cycle takes the
---recipe's inputs times its size and makes its outputs and income times its size, in the recipe's
---duration.
---@class ProductionLine
---@field module ProductionModuleDefinition Its type
---@field size integer 1 up to its type's `maxSize`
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

---The production modules of a station, one line each: each runs one recipe, a cycle at a time, from the
---inputs in the entity's inventory into it. `ProductionSystem` runs them.
---@class ProductionComponent: Component
---@field lines ProductionLine[]
---@overload fun(self: ProductionComponent, modules: StationModule[]|nil, stockCapCycles: number|nil): ProductionComponent subclass internal
---@overload fun(modules: StationModule[]|nil, stockCapCycles: number|nil): ProductionComponent subclass external
local ProductionComponent = Subclass("ProductionComponent", Component, function(self, modules, stockCapCycles)
    self:setComponentName("EconomyProduction")

    -- A line idles while the entity holds this many cycles' worth of each output its lines make, in
    -- its inventory and its asks on its own market: nobody is buying.
    self.stockCapCycles = stockCapCycles or 16

    self.lines = {}
    for _, m in ipairs(modules or {}) do self:addModule(m.module, m.recipe, m.size) end
end)

---Adds a module, idle: a line of `module`'s type running `recipe`.
---@param module ProductionModuleDefinition
---@param recipe RecipeDefinition One the type runs
---@param size integer|nil 1 without one; clamped to 1..`maxSize`
---@return ProductionLine
function ProductionComponent:addModule(module, recipe, size)
    assert(ProductionModules.runs(module, recipe), "ProductionComponent: " .. module.name .. " can't run " .. recipe.name)
    local line = { module = module, size = math.max(1, math.min(module.maxSize, math.floor(size or 1))),
        recipe = recipe, running = false, progress = 0, cycles = 0,
        time = { running = 0, stocked = 0, starved = 0, blocked = 0 } }
    self.lines[#self.lines + 1] = line
    return line
end

---Adds a module of the type that runs `recipe` (`ProductionModules.forRecipe`).
---@param recipe RecipeDefinition
---@param size integer|nil
---@return ProductionLine
function ProductionComponent:addRecipe(recipe, size)
    local module = assert(ProductionModules.forRecipe(recipe), "ProductionComponent: no module runs " .. recipe.name)
    return self:addModule(module, recipe, size)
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

---Every unit of each item the lines consume and make in one cycle each, together (sizes counted).
---@return table<integer, integer> inputs, table<integer, integer> outputs Item id -> count
function ProductionComponent:getFlows()
    local inputs, outputs = {}, {}
    for _, line in ipairs(self.lines) do
        local size = line.size
        for _, stack in ipairs(line.recipe.inputs) do
            inputs[stack.item.id] = (inputs[stack.item.id] or 0) + stack.count * size
        end
        for _, stack in ipairs(line.recipe.outputs) do
            outputs[stack.item.id] = (outputs[stack.item.id] or 0) + stack.count * size
        end
    end
    return inputs, outputs
end

---What the lines consume and make of each item per simulated second, all running (sizes counted).
---@return table<integer, number> inputs, table<integer, number> outputs Item id -> units per second
function ProductionComponent:getRates()
    local inputs, outputs = {}, {}
    for _, line in ipairs(self.lines) do
        local recipe, perSecond = line.recipe, line.size / line.recipe.duration
        for _, stack in ipairs(recipe.inputs) do
            inputs[stack.item.id] = (inputs[stack.item.id] or 0) + stack.count * perSecond
        end
        for _, stack in ipairs(recipe.outputs) do
            outputs[stack.item.id] = (outputs[stack.item.id] or 0) + stack.count * perSecond
        end
    end
    return inputs, outputs
end

return ProductionComponent

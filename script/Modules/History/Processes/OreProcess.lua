local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")

-- Design: doc/script/history.md

---History's ore (`HistoryProcess`): every rock's ore, its rate over a spell (regrowth less what miners
---took), and over a step each rock's ore moved by its rate, between none and its most. A step is kept
---to `safeShare` of the time any rock being mined out would take to empty.
---@class OreProcess: HistoryProcess
local OreProcess = Class("OreProcess", function(self)
    self.name = "ore"
    self.safeShare = 0.5
    ---@type table<integer, number> Rock id -> ore a second
    self.rates = {}
end)

---@param state table
function OreProcess:restrict(state)
    local ore = {}
    for rock, quantity, yield in Registry:iterEntities(Economy.Quantity, Economy.Yield) do
        ore[rock.id] = { amount = quantity:getQuantity(), max = yield:getMaxQuantity() }
    end
    state.ore = ore
end

---@param before table
---@param after table
---@param seconds number
function OreProcess:measure(before, after, seconds)
    if seconds <= 0 then return end
    for id, rock in pairs(after.ore) do
        local start = before.ore[id]
        if start then self.rates[id] = (rock.amount - start.amount) / seconds end
    end
end

---@param state table
---@return number|nil
function OreProcess:safeStep(state)
    local step = nil
    for id, rate in pairs(self.rates) do
        local rock = state.ore[id]
        if rock and rate < 0 and rock.amount > 0 then
            local s = rock.amount / -rate * self.safeShare
            step = step and math.min(step, s) or s
        end
    end
    return step
end

---@param state table
---@param seconds number
function OreProcess:project(state, seconds)
    for id, rock in pairs(state.ore) do
        rock.target = math.max(0, math.min(rock.max, rock.amount + (self.rates[id] or 0) * seconds))
    end
end

---@param state table
function OreProcess:lift(state)
    for id, rock in pairs(state.ore) do
        local entity = rock.target and Registry:getEntityById(id)
        local quantity = entity and entity:get(Economy.Quantity)
        if quantity then quantity:setQuantity(math.floor(rock.target)) end
    end
end

return OreProcess

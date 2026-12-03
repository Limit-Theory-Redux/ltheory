local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")

-- Design: doc/script/history.md

---History's ship wear (`HistoryProcess`): a ship lasts `lifeS` on average; over a step each ship
---comes to the end of its life with the chance the step's share of its life gives, and is lost (its
---hull gives out: the spawner wrecks and removes it as a destroyed ship's), and its owner buys
---another as it needs one in the spells that follow.
---@class ShipWearProcess: HistoryProcess
local ShipWearProcess = Class("ShipWearProcess", function(self)
    self.name = "ship wear"
    self.lifeS = 20 * 365 * 86400
end)

---@param state table
function ShipWearProcess:restrict(state)
    state.ships = #require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()
end

---@param state table
---@param from number
---@param to number
---@param historian Historian
function ShipWearProcess:events(state, from, to, historian)
    local chance = 1 - math.exp(-(to - from) / self.lifeS)
    for _, ship in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local health = Registry:hasEntity(ship.entity) and ship.entity:get(CoreComponents.Health)
        if health and not health:isDestroyed() and historian.rng:getUniform() < chance then
            health:setCurrentHealth(0)
            historian:note("%s was worn out and lost", ship.name)
        end
    end
end

return ShipWearProcess

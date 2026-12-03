-- Design: doc/script/history.md

---History's fleets (`HistoryProcess`): over a step the factions buy the ships they would have bought
---in it, by the game's own rule (`SpawnerSystem:buyShips`, as `upkeepFleets` calls it every
---`fleetIntervalS`), from what the step left them: their treasuries and the hulls the shipyards hold.
---It buys at the lift, after the other processes have lifted the step's credits and stocks, until
---no faction buys or the step's intervals (at most `maxRounds`) are used up. The upkeep of the fleets
---is in the treasuries' measured rates already.
---@class FleetProcess: HistoryProcess
local FleetProcess = Class("FleetProcess", function(self)
    self.name = "fleet"
    self.maxRounds = 50
    self.historian = nil
    self.stepS = 0
end)

---@param state table
function FleetProcess:restrict(state) end

---@param state table
---@param from number
---@param to number
---@param historian Historian
function FleetProcess:events(state, from, to, historian)
    self.historian, self.stepS = historian, to - from
end

---@param state table
function FleetProcess:lift(state)
    local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
    local rounds = math.min(self.maxRounds, math.floor(self.stepS / SpawnerSystem.fleetIntervalS))
    local bought = 0
    for _ = 1, rounds do
        local now = SpawnerSystem:buyShips()
        if now == 0 then break end
        bought = bought + now
    end
    if bought > 0 and self.historian then self.historian:note("fleets: %d ships bought", bought) end
end

return FleetProcess

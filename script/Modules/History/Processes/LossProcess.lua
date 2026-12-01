local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")

-- Design: doc/script/history.md

---History's ship losses (`HistoryProcess`): how many ships of each kind are destroyed a second in the
---spells (raids, fights, stray fire: `SpawnerSystem.lost`), averaged with the spells before by
---`smoothing`, and over a step that many of each kind lost (the fraction drawn), at most `maxShare`
---of the kind's ships a step, so a step does not wipe a fleet out that the next spell would have
---seen fighting back. The fleet process, registered after, replaces them as the game would.
---@class LossProcess: HistoryProcess
local LossProcess = Class("LossProcess", function(self)
    self.name = "losses"
    self.smoothing = 0.5
    self.maxShare = 0.5
    ---@type table<string, number> Ship kind -> ships lost a second
    self.rates = {}
end)

---@param state table
function LossProcess:restrict(state)
    local lost = {}
    for kind, count in pairs(require("Modules.Spawning.Systems.SpawnerSystem").lost) do lost[kind] = count end
    state.lost = lost
end

---@param before table
---@param after table
---@param seconds number
function LossProcess:measure(before, after, seconds)
    if seconds <= 0 then return end
    local kinds = {}
    for kind in pairs(after.lost) do kinds[kind] = true end
    for kind in pairs(self.rates) do kinds[kind] = true end
    for kind in pairs(kinds) do
        local rate = ((after.lost[kind] or 0) - (before.lost[kind] or 0)) / seconds
        local prior = self.rates[kind]
        self.rates[kind] = prior and (prior * self.smoothing + rate * (1 - self.smoothing)) or rate
    end
end

---@param state table
---@param from number
---@param to number
---@param historian Historian
function LossProcess:events(state, from, to, historian)
    local byKind = {}
    for _, ship in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local health = Registry:hasEntity(ship.entity) and ship.entity:get(CoreComponents.Health)
        if health and not health:isDestroyed() then
            byKind[ship.kind] = byKind[ship.kind] or {}
            table.insert(byKind[ship.kind], ship)
        end
    end
    for kind, rate in pairs(self.rates) do
        local ships = byKind[kind] or {}
        local expected = rate * (to - from)
        local count = math.floor(expected)
        if historian.rng:getUniform() < expected - count then count = count + 1 end
        count = math.min(count, math.floor(#ships * self.maxShare))
        for _ = 1, count do
            local ship = table.remove(ships, historian.rng:getInt(1, #ships))
            ship.entity:get(CoreComponents.Health):setCurrentHealth(0)
        end
        if count > 0 then historian:note("losses: %d %s%s lost", count, kind, count == 1 and "" or "s") end
    end
end

return LossProcess

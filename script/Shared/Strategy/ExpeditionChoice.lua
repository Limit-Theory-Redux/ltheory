-- What an expedition costs a realm in the running game, what it saves for one, and what can go wrong on the way: the
-- numbers of `Config.game.expeditions`, on plain data. `ExpeditionSystem` decides and carries out by them.
--
-- Design: doc/script/travel-and-weather.md

local ExpeditionChoice = {}

---The credits a work of the history costs in the running game: `price` is that of settling a system of difficulty 1
---with new gates, which costs the history `parts` stations' worth.
---@param work SpreadWork
---@param stationCost number The history's
---@param config table
---@return number
function ExpeditionChoice.price(work, stationCost, config)
    return config.price * work.cost / (config.parts * stationCost)
end

---What a realm puts aside between two looks.
---@param systems integer How many it holds stations in
---@param config table
---@return number
function ExpeditionChoice.income(systems, config)
    return config.incomePerHour * systems * config.lookS / 3600
end

---@class ExpeditionSetback
---@field isScattered boolean It came out off its way
---@field isDamaged boolean Its drive took harm
---@field lost number The share of its cargo that is gone, at most a quarter

---What a jump to a place with no gate does to who makes it. Each roll is drawn, whatever the others gave.
---@param rng { getUniform: fun(self): number }
---@param config table
---@return ExpeditionSetback
function ExpeditionChoice.setbacks(rng, config)
    local scattered, damaged = rng:getUniform() < config.scattered, rng:getUniform() < config.damaged
    local lost = math.max(0, 2 * rng:getUniform() - 1) * config.lostMost
    return { isScattered = scattered, isDamaged = damaged, lost = lost }
end

return ExpeditionChoice

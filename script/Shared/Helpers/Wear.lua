local Constructs = require("Modules.Constructs.Components")

-- Design: doc/script/economy.md (Wear)

---A ship's wear (`Config.game.wear`): its condition (`ConditionComponent`, 1 as built) and what it
---does to the ship. A worn ship's travel drive charges slower and its top speed under the drive is a
---little lower; its damage control patches its hull only up to its condition. Nothing stops it: a
---ship at condition 0 still flies, slower.
local Wear = {}

---@param ship Entity
---@return number condition 0..1 (1 for a ship that never wore)
function Wear.conditionOf(ship)
    local condition = ship:get(Constructs.Condition)
    return condition and condition:get() or 1
end

---The share of its drive's top speed a ship keeps.
---@param ship Entity
---@return number
function Wear.speedFactor(ship)
    return 1 - Config.game.wear.speedLoss * (1 - Wear.conditionOf(ship))
end

---How fast a ship's drive charges, as a share of a sound one's.
---@param ship Entity
---@return number
function Wear.chargeRate(ship)
    return 1 - Config.game.wear.chargeSlow * (1 - Wear.conditionOf(ship))
end

---Wears a ship by `amount` of its condition (gives it a condition when it has none yet).
---@param ship Entity
---@param amount number
function Wear.wear(ship, amount)
    if amount <= 0 then return end
    local condition = ship:get(Constructs.Condition)
    if not condition then
        condition = Constructs.Condition()
        ship:add(condition)
    end
    condition:set(condition:get() - amount)
end

return Wear

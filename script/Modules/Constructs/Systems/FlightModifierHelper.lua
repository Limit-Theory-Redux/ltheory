local ConstructComponents = require("Modules.Constructs.Components")

--- Shared combat flight-modifier helper for both player (`ShipFlightSystem`)
--- and NPC (`NpcSystem`) flight loops.
---
--- Allocation-free: safe to invoke every tick for every active ship.
---@class (exact) FlightModifierHelper
---@field abilitySpeedMultiplier fun(shipEntity: Entity|nil, now?: number): number
local FlightModifierHelper = {}

local BRACE_SPEED_MULT = 0.85

--- Combined combat-ability speed/thrust multiplier from `ShipFlightControl`:
---   - `gravTetherScale` (expired and cleared once `now > gravTetherUntil`)
---   - `damageBarrierMult` brace slowdown (`0.85`)
---   - `abilityThrustScale` (e.g., afterburner boost)
---
--- Returns `1` when `shipEntity` is nil or has no `ShipFlightControl`.
---@param shipEntity Entity|nil
---@param now? number
---@return number
function FlightModifierHelper.abilitySpeedMultiplier(shipEntity, now)
    if not shipEntity then return 1 end
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return 1 end
    local tether = 1
    if flightCtrl.gravTetherScale then
        local currentTime = now
        if currentTime == nil and Engine and Engine.getTime then
            currentTime = Engine:getTime()
        end
        if flightCtrl.gravTetherUntil and currentTime and currentTime > flightCtrl.gravTetherUntil then
            flightCtrl.gravTetherScale = nil
            flightCtrl.gravTetherUntil = nil
        else
            tether = flightCtrl.gravTetherScale
        end
    end
    local brace = flightCtrl.damageBarrierMult and BRACE_SPEED_MULT or 1
    return (flightCtrl.abilityThrustScale or 1) * tether * brace
end

return FlightModifierHelper

---What a ship's boost feeds on: first the charge its weapons fire from (`WeaponCapacitorComponent`), then its
---reactor (`ShipPower`). Boost takes a share of the full pool a second, more for engines that add more thrust.
---Once the pool is empty the reactor takes over in the same step, so boost goes on. The pool doesn't recharge
---while the ship boosts, whatever feeds that; so a ship that boosts away has less left to shoot with, and in the
---end nothing until it lets go. On a reactor too short to feed it boost goes out, until that is over or part of
---the pool is back. A ship whose capacitor holds nothing, or that has none, boosts on its reactor from the start.
---The numbers are `PowerDefs.boost`. Design: doc/script/power.md

local Constructs = require("Modules.Constructs.Components")
local ShipPower = require("Modules.Fitting.ShipPower")
local Boost = require("Shared.Definitions.PowerDefs").boost

local BoostCharge = {}

---@param ship Entity
---@return WeaponCapacitorComponent|nil capacitor Nil without one that holds a charge
---@return number charge
---@return number maxCharge
local function poolOf(ship)
    local capacitor = ship:get(Constructs.WeaponCapacitor)
    if not capacitor then return nil, 0, 0 end
    local charge, maxCharge = capacitor:getPool()
    if maxCharge <= 0 then return nil, 0, 0 end
    return capacitor, charge, maxCharge
end

---Feeds a ship's boost for one step: takes what that costs out of its capacitor and keeps it from recharging, or
---leaves it to its reactor.
---@param ship Entity
---@param boost number The boost asked for, 0 to 1
---@param throttle number How hard the engines push that it acts on, above 0 to 1
---@param gain number The thrust full boost adds, as a share of the engines' (`FlightProfile.boostGain`)
---@param dt number Seconds in the step
---@return number share The share it gets of the boost it asks for
---@return boolean stored Whether its capacitor feeds it, and not its reactor
function BoostCharge.feed(ship, boost, throttle, gain, dt)
    local power = ShipPower.of(ship)
    local supply = power and power:boostSupply() or 1
    local capacitor, charge, maxCharge = poolOf(ship)
    if not capacitor or gain <= 0 then return supply, false end
    -- Out for want of power, it waits for part of the pool, so that it doesn't stutter on what trickles in.
    if supply < 1 and power:asksBoost() and charge < Boost.restartAt * maxCharge then return supply, false end
    capacitor:hold(dt)
    if capacitor:take(boost * throttle * gain * maxCharge * dt / Boost.poolS) then return 1, true end
    return supply, false
end

---The share a ship that boosts gets of the boost it asks for, as of its last step.
---@param ship Entity
---@return number 0 to 1
function BoostCharge.shareOf(ship)
    local power = ShipPower.of(ship)
    return power and power:boostShare() or 1
end

return BoostCharge

---What a ship's boost feeds on: the charge its weapons fire from (`WeaponCapacitorComponent`). Boost takes a
---share of the full pool a second, more for engines that add more thrust, and the pool doesn't recharge
---meanwhile; so a ship that boosts away has less left to shoot with, and one that shoots less to run on. Once
---the pool is empty boost fades out, and only starts again when part of it is back. A ship whose capacitor
---holds nothing, or that has none, boosts on its reactor instead (`ShipPower`).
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

---Feeds a ship's boost for one step, and takes what that costs out of its capacitor.
---@param ship Entity
---@param boost number The boost asked for, 0 to 1
---@param throttle number How hard the engines push that it acts on, above 0 to 1
---@param gain number The thrust full boost adds, as a share of the engines' (`FlightProfile.boostGain`)
---@param dt number Seconds in the step
---@return number boost The boost the ship gets
---@return boolean stored Whether its capacitor feeds it, and not its reactor
function BoostCharge.feed(ship, boost, throttle, gain, dt)
    local capacitor, charge, maxCharge = poolOf(ship)
    if not capacitor or gain <= 0 then return boost, false end
    local ready = not capacitor.boostDry or charge >= Boost.restartAt * maxCharge
    if ready and capacitor:take(boost * throttle * gain * maxCharge * dt / Boost.poolS) then
        capacitor.boostDry, capacitor.boostShare = false, 1
    else
        capacitor.boostDry = true
        capacitor.boostShare = math.max(0, capacitor.boostShare - dt / Boost.fadeS)
    end
    if capacitor.boostShare > 0 then capacitor:hold(dt) end
    return boost * capacitor.boostShare, true
end

---The share a ship that boosts gets of the boost it asks for, as of its last step.
---@param ship Entity
---@return number 0 to 1
function BoostCharge.shareOf(ship)
    local capacitor = poolOf(ship)
    if capacitor then return capacitor.boostShare end
    local power = ShipPower.of(ship)
    return power and power:boostSupply() or 1
end

return BoostCharge

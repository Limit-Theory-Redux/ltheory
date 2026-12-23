local ConstructComponents = require("Modules.Constructs.Components")

--- Shared combat flight-modifier helper for both player (`ShipFlightSystem`)
--- and NPC (`NpcSystem`) flight loops.
---
--- Allocation-free: safe to invoke every tick for every active ship.
---@class (exact) FlightModifierHelper
---@field gaze fun(ship: Entity|nil): number
---@field jam fun(ship: Entity|nil): number
---@field abilitySpeedMultiplier fun(shipEntity: Entity|nil, now?: number): number
---@field curse fun(ship: Entity|nil): number
local FlightModifierHelper = {}

local BRACE_SPEED_MULT = 0.85

--- Combined combat-ability speed/thrust multiplier from `ShipFlightControl`:
---   - `gravTetherScale` (expired and cleared once `now > gravTetherUntil`)
---   - `damageBarrierMult` brace slowdown (`0.85`)
---   - `abilityThrustScale` (e.g., afterburner boost)
---   - `anchored` (0: a Worldscar Lance cuts the engines while it fires)
---   - `rooted` (0: a Barrow Anchor is down)
---
--- Returns `1` when `shipEntity` is nil or has no `ShipFlightControl`.
---@param shipEntity Entity|nil
---@param now? number
---@return number
function FlightModifierHelper.abilitySpeedMultiplier(shipEntity, now)
    if not shipEntity then return 1 end
    local flightCtrl = shipEntity:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl then return 1 end
    if flightCtrl.anchored or flightCtrl.rooted then return 0 end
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
    return (flightCtrl.abilityThrustScale or 1) * tether * brace * FlightModifierHelper.gaze(shipEntity)
end

--- What a Gorgon's beams leave of a ship's speed and turning (1 with none on it).
---@param ship Entity|nil
---@return number
function FlightModifierHelper.gaze(ship)
    local flightCtrl = ship and ship.get and ship:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl or not flightCtrl.gazeMult then return 1 end
    if Engine:getTime() > (flightCtrl.gazeUntil or 0) then
        flightCtrl.gazeMult = nil
        flightCtrl.gazeUntil = nil
        return 1
    end
    return flightCtrl.gazeMult
end

--- What a Banshee's wail leaves of a ship's accuracy (1 out of earshot).
---@param ship Entity|nil
---@return number
function FlightModifierHelper.jam(ship)
    local flightCtrl = ship and ship.get and ship:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl or not flightCtrl.jamMult then return 1 end
    if Engine:getTime() > (flightCtrl.jamUntil or 0) then
        flightCtrl.jamMult = nil
        flightCtrl.jamUntil = nil
        return 1
    end
    return flightCtrl.jamMult
end

--- What a Baleful Eye leaves of a ship's gun damage (1 with none on it).
---@param ship Entity|nil
---@return number
function FlightModifierHelper.curse(ship)
    local flightCtrl = ship and ship.get and ship:get(ConstructComponents.ShipFlightControl)
    if not flightCtrl or not flightCtrl.curseMult then return 1 end
    if Engine:getTime() > (flightCtrl.curseUntil or 0) then
        flightCtrl.curseMult = nil
        flightCtrl.curseUntil = nil
        return 1
    end
    return flightCtrl.curseMult
end

return FlightModifierHelper

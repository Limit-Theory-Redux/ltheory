---What a doctrine (`CombatDoctrineDefs`) comes to for one ship, in metres and seconds: from its top speed, how fast
---it turns and how long a turn takes to build up and ease out (its `FlightProfile`), and how far its guns reach.
---Plain numbers without the game, so they can be tested alone.
---
---Design: doc/script/battle-ai.md
---@class FightFit
local FightFit = {}

-- The seconds of flight at its top speed within which a ship flies its maneuvers; from farther it comes under its
-- travel drive.
local APPROACH_S = 100
-- And so many times the range from which it closes, for one that fights from afar.
local APPROACH_HOLD = 1.3
-- How many seconds of flight away a ship that breaks off aims.
local RETREAT_S = 60
-- The least distance of a wingman from its lead, in its own hull's radii.
local SLOT_RADII = 4
-- A gunship farther out than this many times the range from which it closes goes all out.
local HOLD_FAR = 1.2

---How a ship flies, as `FightFit.fit` needs it.
---@class FlightFigures
---@field topMS number Its top speed, metres a second
---@field turnRate number deg/s
---@field turnBuildS number Seconds a turn takes to build up
---@field turnEaseS number And to ease out
---@field radiusM number Its hull's radius
---@field reachM number How far its guns reach (counts only for a doctrine with a `holdReach`)

---A doctrine's measures for one ship, in metres and seconds: `runM` is the doctrine's `runR`, and so on (nil where the
---doctrine has none). All distances to a target are from hull to hull.
---@class FightFigures
---@field speedMS number Its combat speed
---@field passSpeedMS number|nil
---@field topMS number
---@field turnRadiusM number Of its tightest turn at its combat speed
---@field halfTurnS number Seconds it takes to come about
---@field minManeuverS number
---@field approachM number How near its target it starts its maneuvers
---@field retreatM number How far away it aims when it breaks off
---@field runM number|nil
---@field breakM number|nil
---@field passM number|nil
---@field extendM number|nil
---@field tailM number|nil
---@field farM number|nil
---@field boostM number|nil
---@field evadeM number|nil
---@field evadeS number|nil
---@field evadeCooldownS number|nil
---@field releaseM number|nil
---@field standoffM number|nil
---@field bracketM number|nil
---@field slotM number|nil
---@field holdM number|nil
---@field holdMinM number|nil
---@field holdMaxM number|nil

---@param share number|nil
---@param unit number
---@return number|nil
local function times(share, unit)
    return share and share * unit or nil
end

---How near its target a ship starts its maneuvers, in metres.
---@param doctrine CombatDoctrine
---@param topMS number Its top speed
---@param reachM number How far its guns reach
---@return number
function FightFit.approach(doctrine, topMS, reachM)
    local closes = doctrine.holdReach and doctrine.holdReach * doctrine.holdMax * reachM or 0
    return math.max(APPROACH_S * topMS, closes * APPROACH_HOLD)
end

---@param out FightFigures|table Filled and returned
---@param doctrine CombatDoctrine
---@param flight FlightFigures
---@return FightFigures out
function FightFit.fit(out, doctrine, flight)
    -- (An engine or thrusters shot to pieces leave a ship next to nothing, but never a division by zero.)
    local top, rate = math.max(flight.topMS, 1), math.max(flight.turnRate, 0.1)
    local speed = doctrine.speedShare * top
    local radius = speed / math.rad(rate)
    local halfTurn = 180 / rate + (flight.turnBuildS + flight.turnEaseS) / 2
    out.topMS, out.speedMS, out.passSpeedMS = top, speed, times(doctrine.passSpeedShare, top)
    out.turnRadiusM, out.halfTurnS = radius, halfTurn
    out.minManeuverS = doctrine.minManeuverT * halfTurn
    out.runM, out.breakM, out.passM = times(doctrine.runR, radius), times(doctrine.breakR, radius),
        times(doctrine.passR, radius)
    out.extendM, out.tailM = times(doctrine.extendR, radius), times(doctrine.tailR, radius)
    out.farM, out.boostM = times(doctrine.farR, radius), times(doctrine.boostR, radius)
    out.evadeM, out.evadeS = times(doctrine.evadeR, radius), times(doctrine.evadeT, halfTurn)
    out.evadeCooldownS = times(doctrine.evadeCooldownT, halfTurn)
    out.releaseM, out.standoffM = times(doctrine.releaseR, radius), times(doctrine.standoffR, radius)
    out.bracketM = times(doctrine.bracketR, radius)
    out.slotM = doctrine.slotR and math.max(doctrine.slotR * radius, SLOT_RADII * flight.radiusM) or nil
    local hold = times(doctrine.holdReach, flight.reachM)
    out.holdM, out.holdMinM, out.holdMaxM = hold, nil, nil
    if hold then
        out.holdMinM, out.holdMaxM = hold * doctrine.holdMin, hold * doctrine.holdMax
        out.farM, out.boostM = out.holdMaxM * HOLD_FAR, out.holdMaxM * HOLD_FAR
    end
    out.approachM = FightFit.approach(doctrine, top, flight.reachM)
    out.retreatM = RETREAT_S * top
    return out
end

return FightFit

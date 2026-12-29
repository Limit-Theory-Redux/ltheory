---When a captain breaks off a fight and when they come back to it, by what is left of the ship: plain numbers
---without the game, so they can be tested alone.
---
---Design: doc/script/battle-ai.md
---@class BreakOff
local BreakOff = {}

-- The share of its hull a crew patches a ship up to at most. Only a dock makes it whole.
BreakOff.PATCHED = 0.8
-- A ship returns once its hull is so many times the share of it that was left when it broke off.
local RETURN_FACTOR = 1.8
-- The least share a captain breaks off at, and the most of the hull that is left then: below `PATCHED`, so that a
-- patched ship can always return, and doesn't turn away again at once.
local LEAST, MOST_HULL = 0.05, 0.6

---The share of its hull and armor together (`ShipFit.leftOf`) a captain breaks off at: the doctrine's, raised by
---caution and low morale, lowered by aggression.
---@param doctrine CombatDoctrine
---@param hullPart number The part of the two that is the hull's
---@param aggression number 0 to 1, as the next two
---@param caution number
---@param morale number
---@return number 0..1
function BreakOff.share(doctrine, hullPart, aggression, caution, morale)
    local share = doctrine.retreatHull * (0.6 + caution * 0.8 - aggression * 0.4 + (0.6 - morale))
    return math.max(LEAST, math.min(MOST_HULL * hullPart, share))
end

---The share of its hull a ship that broke off at `share` comes back at. By its hull alone, as its crew mends no armor.
---@param share number What `BreakOff.share` gives
---@param hullPart number
---@return number 0..1
function BreakOff.returnHull(share, hullPart)
    return math.min(BreakOff.PATCHED, share / hullPart * RETURN_FACTOR)
end

return BreakOff

--- Where an undiscovered salvage site, resource zone or anomaly roughly is,
--- for the system map: a wide circle round a point near it, so the player
--- knows which part of the system to search before the sensors hear it.
--- The circle always holds the thing, and is the same each time the map is
--- opened (its offset comes from the thing's seed).
local Units = require("Shared.Units")

---@class (exact) MapArea
---@field x number the circle's centre
---@field y number
---@field z number
---@field radius number game units
---@field label string
---@field color number[] { r, g, b }

local MapAreas = {}

--- How wide the circle is. The thing is within 65% of this of its centre.
MapAreas.RADIUS = Units.au(0.6)

--- The area round `pos`.
---@param pos { x: number, y: number, z: number }
---@param seed number|GameSeed the thing's seed: where in the circle it sits
---@param label string
---@param color number[]
---@return MapArea
function MapAreas.around(pos, seed, label, color)
    -- tonumber: a seed may be uint64 cdata
    local n = tonumber(seed) or 0
    local angle = (n * 0.6180339887) % 1 * 2 * math.pi
    local share = math.sqrt((n * 0.7548776662) % 1)
    local off = MapAreas.RADIUS * 0.65 * share
    ---@type MapArea
    local area = {
        x = pos.x + math.cos(angle) * off,
        y = pos.y,
        z = pos.z + math.sin(angle) * off,
        radius = MapAreas.RADIUS,
        label = label,
        color = color,
    }
    return area
end

return MapAreas

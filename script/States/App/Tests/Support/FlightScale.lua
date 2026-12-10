-- The scale of a flight test's layout: tests laid out for one top speed scale their normal-flight
-- lengths and speeds to the test ship's (the Solo's), so their flights take as long whatever its speed.
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")

local FlightScale = {}

-- The top speed (game units per second) the flight tests were laid out for.
FlightScale.LAYOUT_SPEED = 0.88

---The test ship's top speed over the layout's: what a layout length or speed is multiplied by.
---@return number
function FlightScale.factor()
    return FlightProfileRegistry:get(Enums.FlightProfile.Solo).maxSpeed / FlightScale.LAYOUT_SPEED
end

return FlightScale

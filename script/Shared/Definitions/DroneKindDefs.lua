---The kinds of drone: small crewless craft a carrier (a ship or a station with a `DroneBay`) launches
---at hostiles near it and takes back aboard when the fight is over (`DroneSystem`). A drone is built in
---its carrier's faction's style (`HullStyleDefs` kinds' `Drone`), armed by its armament
---(`ArmamentRecipeDefs`) with its style's small guns, and flies the navigation orders its system gives
---it. It has no crew, no economy and no wreck: a lost one breaks up, and its bay builds another.

---@class DroneKindDefinition
---@field name string
---@field armament string Its `ArmamentRecipeDefs` entry
---@field hullHealth number Its hull's strength
---@field scale number Its hull's size, in game units (a drone of 1 is 10 km long)
---@field sizeClass string Its `Enums.Target.SizeClass` as a target
---@field flightProfile string A key of `Enums.FlightProfile`
---@field orbitM number How far from its target it circles while it engages, in metres
---@field escortM number How far from its carrier's hull it holds its slot, in metres

---@type table<string, DroneKindDefinition>
local DroneKinds = {
    -- A gun drone: two small guns, quick and fragile; it circles its target close.
    Strike = { name = "Strike", armament = "Drone", hullHealth = 160, scale = 0.0018, sizeClass = "small",
        flightProfile = "Drone", orbitM = 2500, escortM = 400 },
}

return DroneKinds

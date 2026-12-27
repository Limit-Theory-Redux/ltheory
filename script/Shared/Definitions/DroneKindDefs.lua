---The kinds of drone: small crewless craft a carrier (a ship or a station with a `DroneBay`) launches
---at hostiles near it and takes back aboard when the fight is over (`DroneSystem`). A drone is built in
---its carrier's faction's style (`HullStyleDefs` kinds' `Drone`), armed by its armament
---(`ArmamentRecipeDefs`) with its style's small guns, and flies the navigation orders its system gives
---it. It has no crew, no economy and no wreck: a lost one breaks up, and its bay builds another.
---A kind with no armament never launches at anyone: it builds (doc/script/construction.md), as every drone does,
---and is only drawn (`StationDroneSystem`), so it has none of what a flying one needs.

---@class DroneKindDefinition
---@field name string
---@field armament string|nil Its `ArmamentRecipeDefs` entry; nil for a kind that doesn't fight
---@field guns integer|nil How many guns it carries
---@field hullHealth number|nil Its hull's strength
---@field scale number|nil Its hull's size, in game units (a drone of 1 is 10 km long)
---@field sizeClass string|nil Its `Enums.Target.SizeClass` as a target
---@field flightProfile string|nil A key of `Enums.FlightProfile`
---@field orbitM number|nil How far from its target it circles while it engages, in metres
---@field escortM number|nil How far from its carrier's hull it holds its slot, in metres

---@type table<string, DroneKindDefinition>
local DroneKinds = {
    -- A gun drone: two small guns, quick and fragile; it circles its target close.
    Strike = { name = "Strike", armament = "Drone", guns = 2, hullHealth = 160, scale = 0.0018, sizeClass = "small",
        flightProfile = "Drone", orbitM = 2500, escortM = 400 },
    -- A builder: unarmed, it carries goods and puts them in place.
    Builder = { name = "Builder" },
}

return DroneKinds

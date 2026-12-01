-- The kind of space a ship is in: the well of a body, or open space. Each has a travel-drive cap in
-- `Config.game.travelDrive.maxSpeedByZone`.
---@enum GravityWellZone
Enums.GravityWellZone = {
    Star      = 1,
    Planet    = 2,
    Moon      = 3,
    OpenSpace = 4,
}

-- Display names
Enums.GravityWellZoneNames = {
    [Enums.GravityWellZone.Star]      = "Star",
    [Enums.GravityWellZone.Planet]    = "Planet",
    [Enums.GravityWellZone.Moon]      = "Moon",
    [Enums.GravityWellZone.OpenSpace] = "Open space",
}

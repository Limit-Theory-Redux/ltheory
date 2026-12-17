---@alias SensorSignatureKind integer An `Enums.SensorSignatureKind` value

-- The kinds of thing a sensor signature table (SensorSignatures) has an entry for: the star system's
-- natural bodies, the spawner's stations and ships, and the belt rocks spawned near the player's ship.
Enums.SensorSignatureKind = {
    Star = 1,
    Planet = 2,
    Moon = 3,
    Station = 4,
    Ship = 5,
    BeltRock = 6,
}

---@class SensorKind
---@field name string
---@field reflects number how much of a scan, a pulse or starlight it reflects
---@field natural boolean|nil a natural body: part of the scenery, not someone's

--- The kinds of object a sensor tells apart.
---@type table<string, SensorKind>
return {
    star = { name = "Star", reflects = 0, natural = true },
    planet = { name = "Planet", reflects = 0.3, natural = true },
    station = { name = "Station", reflects = 0.6 },
    ship = { name = "Ship", reflects = 0.5 },
    asteroid = { name = "Asteroid", reflects = 0.1, natural = true },
    wreck = { name = "Wreck", reflects = 0.5 },
}

-- How each planet type (`Enums.Gen.PlanetTypes`) and moon type (`Enums.Gen.MoonTypes`) is shown: its
-- name and its colour on the maps, in the target panel and in the scanner, in this order in legends. Presentation only: which types
-- a system has and how they look in space come from the rulesets (`Config/Gen/Rulesets`).
local T = Enums.Gen.PlanetTypes

---@class PlanetTypeShown
---@field type string
---@field name string
---@field color number[] r, g, b

---@type PlanetTypeShown[]
local ORDER = {
    { type = T.Terran, name = "Terran world", color = { 0.45, 0.85, 0.55 } },
    { type = T.Ocean, name = "Ocean world", color = { 0.35, 0.6, 1.0 } },
    { type = T.Rocky, name = "Rocky world", color = { 0.78, 0.66, 0.55 } },
    { type = T.Desert, name = "Desert world", color = { 1.0, 0.78, 0.45 } },
    { type = T.Barren, name = "Barren world", color = { 0.62, 0.6, 0.58 } },
    { type = T.Lava, name = "Lava world", color = { 1.0, 0.38, 0.18 } },
    { type = T.Toxic, name = "Toxic world", color = { 0.85, 0.85, 0.35 } },
    { type = T.Icy, name = "Ice world", color = { 0.78, 0.92, 1.0 } },
    { type = T.IceGiant, name = "Ice giant", color = { 0.4, 0.85, 0.9 } },
    { type = T.GasGiant, name = "Gas giant", color = { 1.0, 0.6, 0.36 } },
}

local M = Enums.Gen.MoonTypes
---@type PlanetTypeShown[]
local MOONS = {
    { type = M.Rocky, name = "Rocky moon", color = { 0.7, 0.7, 0.72 } },
    { type = M.Icy, name = "Ice moon", color = { 0.82, 0.92, 1.0 } },
    { type = M.Volcanic, name = "Volcanic moon", color = { 1.0, 0.78, 0.3 } },
    { type = M.Hazy, name = "Hazy moon", color = { 0.95, 0.65, 0.35 } },
    { type = M.Captured, name = "Captured moon", color = { 0.5, 0.46, 0.42 } },
}

local PlanetTypes = { order = ORDER, moons = MOONS }
for _, entry in ipairs(ORDER) do PlanetTypes[entry.type] = entry end
local moonsByType = {}
for _, entry in ipairs(MOONS) do moonsByType[entry.type] = entry end

---How a planet type is shown (an unknown type by its own name, in grey).
---@param planetType string|nil
---@return PlanetTypeShown
function PlanetTypes.of(planetType)
    return PlanetTypes[planetType] or {
        type = planetType, color = { 0.7, 0.7, 0.7 },
        name = planetType and tostring(planetType):gsub("(%l)(%u)", "%1 %2") or "Planet",
    }
end

---How a moon type is shown (an unknown one as a rocky moon).
---@param moonType string|nil
---@return PlanetTypeShown
function PlanetTypes.moonOf(moonType)
    return moonsByType[moonType] or moonsByType[M.Rocky]
end

return PlanetTypes

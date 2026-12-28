local NameRandom = require("Shared.Names.NameRandom")
local Rules = require("Config.Gen.Rulesets.Names.StandardNames")

--- The names a star system's bodies get when they are made (`UniverseManager`), after the system's:
--- its star the system's own name ("Bropo"; "Bropo A", "Bropo B" with more than one), its planets the
--- system's with their number by orbit, nearest the star first ("Bropo I", "Bropo II"), and a planet's
--- moons the planet's with a letter ("Bropo I a"). A world people would live on may have a name of its own
--- instead ("Arden", its moons "Arden a"). A system without a name leaves its bodies unnamed.
local BodyNames = {}

local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV",
    "XVI", "XVII", "XVIII", "XIX", "XX" }

---A number as a Roman numeral (1-20; the number itself past that).
---@param n integer
---@return string
function BodyNames.roman(n)
    return ROMAN[n] or tostring(n)
end

---The `index`th of `count` stars of system `system`.
---@param system string|nil
---@param index integer
---@param count integer
---@return string|nil
function BodyNames.star(system, index, count)
    if not system then return nil end
    if (count or 1) <= 1 then return system end
    return string.format("%s %s", system, string.char(64 + index))
end

---The `index`th planet of system `system` by orbit, nearest the star first.
---@param system string|nil
---@param index integer
---@return string|nil
function BodyNames.planet(system, index)
    return system and string.format("%s %s", system, BodyNames.roman(index)) or nil
end

---What a planet is called for good: one of its system's names for worlds, for a type of world that is given one
---(`StandardNames.worlds`), else its number. Whether it is follows from its number alone.
---@param numbered string|nil "Bropo III"
---@param planetType string `Enums.Gen.PlanetTypes`
---@param names string[]|nil The names left; the one given is taken out
---@return string|nil
function BodyNames.own(numbered, planetType, names)
    local chance = names and #names > 0 and Rules.worlds[planetType]
    if not numbered or not chance then return numbered end
    return NameRandom.of("world/" .. numbered):getUniform() < chance and table.remove(names, 1) or numbered
end

---The `index`th moon of planet `planet`.
---@param planet string|nil
---@param index integer
---@return string|nil
function BodyNames.moon(planet, index)
    return planet and string.format("%s %s", planet, string.char(96 + index)) or nil
end

return BodyNames

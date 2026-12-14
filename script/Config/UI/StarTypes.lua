-- How each star type (`Enums.Gen.StarTypes`) is named and coloured on the maps, the target panel and
-- the jump card, in this order in legends. Presentation only: which stars a system has, and their colours (their
-- black bodies', by their temperatures, `Shared/Rendering/Blackbody`), come from the rulesets.
local T = Enums.Gen.StarTypes
local Blackbody = require("Shared.Rendering.Blackbody")

---@class StarTypeShown
---@field type string
---@field name string
---@field class string|nil its spectral class letter, with a subclass by temperature (a main-sequence star's)
---@field hot number|nil the class's hottest temperature (K): subclass 0
---@field cool number|nil its coolest: subclass 9
---@field special boolean|nil rare and special (marked on the galaxy's map)
---@field color number[]|nil its colour on the maps, where its black body's would not tell it apart

---@type StarTypeShown[]
local ORDER = {
    { type = T.O, name = "blue star", class = "O", hot = 45000, cool = 30000 },
    { type = T.B, name = "blue-white star", class = "B", hot = 30000, cool = 10000 },
    { type = T.A, name = "white star", class = "A", hot = 10000, cool = 7500 },
    { type = T.F, name = "yellow-white star", class = "F", hot = 7500, cool = 6000 },
    { type = T.G, name = "yellow dwarf", class = "G", hot = 5950, cool = 5300 },
    { type = T.K, name = "orange dwarf", class = "K", hot = 5300, cool = 3900 },
    { type = T.M, name = "red dwarf", class = "M", hot = 3900, cool = 2400 },
    { type = T.BlueGiant, name = "Blue giant" },
    { type = T.RedGiant, name = "Red giant" },
    { type = T.Supergiant, name = "Red supergiant" },
    { type = T.WhiteDwarf, name = "White dwarf" },
    { type = T.BrownDwarf, name = "Brown dwarf" },
    { type = T.Protostar, name = "Protostar", special = true },
    { type = T.WolfRayet, name = "Wolf-Rayet star", special = true },
    { type = T.Pulsar, name = "Pulsar", special = true },
    { type = T.Magnetar, name = "Magnetar", special = true, color = { 0.85, 0.55, 1.0 } },
    { type = T.BlackHole, name = "Black hole", special = true, color = { 0.62, 0.4, 1.0 } },
}

local StarTypes = { order = ORDER }
for _, entry in ipairs(ORDER) do StarTypes[entry.type] = entry end

---How a star type is shown (an unknown type by its own name).
---@param starType string|nil
---@return StarTypeShown
function StarTypes.of(starType)
    return StarTypes[starType] or {
        type = starType, name = starType and tostring(starType):gsub("(%l)(%u)", "%1 %2") or "Star",
    }
end

---A star's name with its class: "G2 yellow dwarf", "Red giant".
---@param starType string|nil
---@param kelvin number|nil its temperature
---@return string
function StarTypes.label(starType, kelvin)
    local shown = StarTypes.of(starType)
    if not (shown.class and kelvin) then return shown.name end
    local sub = Math.Clamp(math.floor((shown.hot - kelvin) / (shown.hot - shown.cool) * 10), 0, 9)
    return string.format("%s%d %s", shown.class, sub, shown.name)
end

---A star's colour on the maps: its black body's at `kelvin` (sRGB { r, g, b }).
---@param kelvin number|nil
---@return number[]|nil
function StarTypes.color(kelvin)
    if not kelvin or kelvin <= 0 then return nil end
    return Blackbody.ui(kelvin)
end

---A star's colour on the maps by its type and temperature: its type's own (a black hole's, a
---magnetar's), else its black body's.
---@param starType string|nil
---@param kelvin number|nil
---@return number[]|nil
function StarTypes.colorOf(starType, kelvin)
    local shown = StarTypes[starType]
    return shown and shown.color or StarTypes.color(kelvin)
end

return StarTypes

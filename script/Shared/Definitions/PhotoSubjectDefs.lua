---What a photo commission asks for (doc/script/missions.md): a body of a kind, a station, or something
---happening now. A subject gives how large and how good the picture must be and how rare it is, which
---sets the pay. `PhotoScene` finds the things in the world, `PhotoJudge` judges the shot.
---
---Each planet type the maps show (`Config.UI.PlanetTypes`) is a subject, rarer the less often the
---rulesets give it.

local PlanetTypes = require("Config.UI.PlanetTypes")
local StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem")

---@class PhotoSubjectDef
---@field id string
---@field form "body"|"station"|"storm"|"battle"
---@field label string How a commission names it
---@field where table|nil The query clauses of its candidates (`body`)
---@field rarity number The fee's factor
---@field minFill number The least share of the picture it takes up
---@field goodFill number The share from which more adds nothing to the score
---@field selfLit boolean|nil It gives its own light: no shadow side
---@field disc boolean|nil Its size is its disc's (a black hole), not its body's
---@field glow boolean|nil Its size takes its halo in (a special star)
---@field outside boolean|nil It is no picture of it from inside it
---@field minShips integer|nil Ships a picture of it must show
---@field minShipSize number|nil A ship counts from this width, as a share of the picture's height

local T = Enums.Gen.PlanetTypes
local S = Enums.Gen.StarTypes

-- A planet type this common has rarity 1; rarer ones more, to the limit.
local COMMON_WEIGHT, MAX_RARITY = 0.2, 3

---@type PhotoSubjectDef[] In a fixed order
local list = {}

local weights = {}
for _, entry in ipairs(StandardSolarSystem.planets.aspects.type.values) do weights[entry.value] = entry.weight end

for _, shown in ipairs(PlanetTypes.order) do
    local weight = math.max(weights[shown.type] or COMMON_WEIGHT, 1e-3)
    list[#list + 1] = {
        id = "planet:" .. tostring(shown.type), form = "body",
        label = (shown.name:find("^[AEIOU]") and "an " or "a ") .. shown.name:lower(),
        where = { { "planetType", is = shown.type } },
        rarity = Math.Clamp(math.sqrt(COMMON_WEIGHT / weight), 1, MAX_RARITY),
        minFill = 0.02, goodFill = 0.25,
    }
end

list[#list + 1] = {
    id = "ringedGiant", form = "body", label = "a ringed giant",
    where = { { "planetType", oneOf = { T.GasGiant, T.IceGiant } }, { "ringed", is = true } },
    rarity = 1.5, minFill = 0.02, goodFill = 0.25,
}
list[#list + 1] = {
    id = "blackHole", form = "body", label = "a black hole",
    where = { { "starType", is = S.BlackHole } },
    rarity = 3, minFill = 0.02, goodFill = 0.2, selfLit = true, disc = true,
}
list[#list + 1] = {
    id = "rareStar", form = "body", label = "a rare star",
    where = { { "starType", oneOf = { S.Protostar, S.WolfRayet, S.Pulsar, S.Magnetar } } },
    rarity = 2.5, minFill = 0.01, goodFill = 0.15, selfLit = true, glow = true,
}
list[#list + 1] = {
    id = "station", form = "station", label = "a station",
    rarity = 1, minFill = 0.005, goodFill = 0.06,
}
list[#list + 1] = {
    id = "storm", form = "storm", label = "an ion storm",
    rarity = 2, minFill = 0.02, goodFill = 0.3, selfLit = true, outside = true,
}
list[#list + 1] = {
    id = "battle", form = "battle", label = "a battle",
    rarity = 3, minFill = 0.005, goodFill = 0.03, selfLit = true, minShips = 20, minShipSize = 0.004,
}

local byId = {}
for _, def in ipairs(list) do byId[def.id] = def end

---@class PhotoSubjectDefs
local PhotoSubjectDefs = { list = list }

---@param id string
---@return PhotoSubjectDef|nil
function PhotoSubjectDefs.get(id)
    return byId[id]
end

---How a commission words its subject: "a battle of 20+ ships", "Kepler III, a terran world".
---@param def PhotoSubjectDef
---@param name string|nil The thing's own name, when it is one thing the player knows
---@return string
function PhotoSubjectDefs.describe(def, name)
    if def.form == "battle" then return string.format("a battle of %d+ ships", def.minShips) end
    if def.form == "station" then return name or def.label end
    if name then return name .. ", " .. def.label end
    return def.label
end

return PhotoSubjectDefs

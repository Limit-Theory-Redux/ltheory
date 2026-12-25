local CelestialComponents = require("Modules.CelestialObjects.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")

-- Which ore the stretches of a belt or ring hold most of, and how rich each is: its rocks' own ore
-- (`AsteroidOre.assignBelt`), added up by where they lie round it, once a field.
local BandOre = {}

-- The stretches a field is cut into.
local ARCS = 60

---@class BandArc
---@field itemId integer The ore it holds most of
---@field rich number 0..1: the ore it holds over the field's richest stretch

---@type table<AsteroidBeltDataComponent, BandArc[]> By a field's data, let go with it
local arcsOf = setmetatable({}, { __mode = "k" })

---@param data AsteroidBeltDataComponent
---@return BandArc[] arcs One a stretch, from +x on; empty for a field without ore
local function measure(data)
    local sinI, cosI = math.sin(data:getInclination()), math.cos(data:getInclination())
    local byOre, totals, most = {}, {}, 0
    for i = 1, ARCS do byOre[i], totals[i] = {}, 0 end
    for _, a in ipairs(data:getAsteroidData()) do
        if a.ore then
            local angle = math.atan2(-a.py * sinI + a.pz * cosI, a.px)
            local i = 1 + math.floor(angle / (2 * math.pi) * ARCS) % ARCS
            local units = AsteroidFieldSystem.fullOf(a)
            byOre[i][a.ore] = (byOre[i][a.ore] or 0) + units
            totals[i] = totals[i] + units
            most = math.max(most, totals[i])
        end
    end
    local arcs = {}
    if most == 0 then return arcs end
    for i = 1, ARCS do
        local best, units = 0, 0
        for itemId, held in pairs(byOre[i]) do
            if held > units or (held == units and itemId < best) then best, units = itemId, held end
        end
        arcs[i] = { itemId = best, rich = totals[i] / most }
    end
    return arcs
end

---@param field Entity A belt or ring
---@return BandArc[]
function BandOre.arcsOf(field)
    local data = field:get(CelestialComponents.AsteroidBeltData)
    if not data then return {} end
    if not arcsOf[data] then arcsOf[data] = measure(data) end
    return arcsOf[data]
end

---Where the stretches of a field's band meet, along its middle.
---@param field Entity
---@param i integer A stretch: the point it starts at
---@return Position
function BandOre.pointAt(field, i)
    local data = field:get(CelestialComponents.AsteroidBeltData)
    local x, y, z = AsteroidFieldSystem.originOf(field)
    local r, angle = data:getOrbitRadius(), (i - 1) / ARCS * 2 * math.pi
    local along = r * math.sin(angle)
    return Position(x + r * math.cos(angle), y - along * math.sin(data:getInclination()),
        z + along * math.cos(data:getInclination()))
end

return BandOre

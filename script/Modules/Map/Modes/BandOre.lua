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
---@field units integer What its rocks of that ore hold when full
---@field largest integer Its largest rock, whatever it holds
---@field best integer Its largest rock of that ore

---@type table<AsteroidBeltDataComponent, BandArc[]> By a field's data, let go with it
local arcsOf = setmetatable({}, { __mode = "k" })

---The stretch a rock lies in, by its place round the field, whose tilt's sine and cosine these are.
---@return integer
local function arcAt(a, sinI, cosI)
    local angle = math.atan2(-a.py * sinI + a.pz * cosI, a.px)
    return 1 + math.floor(angle / (2 * math.pi) * ARCS) % ARCS
end

---@param data AsteroidBeltDataComponent
---@return BandArc[] arcs One a stretch, from +x on; empty for a field without ore
local function measure(data)
    local sinI, cosI = math.sin(data:getInclination()), math.cos(data:getInclination())
    local byOre, totals, most = {}, {}, 0
    local rocks, largest, largestOf = data:getAsteroidData(), {}, {}
    for i = 1, ARCS do byOre[i], totals[i], largestOf[i] = {}, 0, {} end
    for index, a in ipairs(rocks) do
        if a.ore and not a.cleared then
            local i = arcAt(a, sinI, cosI)
            local units = AsteroidFieldSystem.fullOf(a)
            if not largest[i] or a.scale > rocks[largest[i]].scale then largest[i] = index end
            local before = largestOf[i][a.ore]
            if not before or a.scale > rocks[before].scale then largestOf[i][a.ore] = index end
            byOre[i][a.ore] = (byOre[i][a.ore] or 0) + units
            totals[i] = totals[i] + units
            most = math.max(most, totals[i])
        end
    end
    local arcs = {}
    if most == 0 then return arcs end
    for i = 1, ARCS do
        local best, units = 0, 0
        for itemId, sum in pairs(byOre[i]) do
            if sum > units or (sum == units and itemId < best) then best, units = itemId, sum end
        end
        arcs[i] = { itemId = best, rich = totals[i] / most, units = units, largest = largest[i],
            best = largestOf[i][best] }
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

---The stretch a rock of a field lies in, or nil.
---@param field Entity
---@param index integer
---@return integer|nil
function BandOre.arcOfRock(field, index)
    local data = field:get(CelestialComponents.AsteroidBeltData)
    local a = data and data:getAsteroidData()[index]
    return a and arcAt(a, math.sin(data:getInclination()), math.cos(data:getInclination())) or nil
end

BandOre.ARCS = ARCS

return BandOre

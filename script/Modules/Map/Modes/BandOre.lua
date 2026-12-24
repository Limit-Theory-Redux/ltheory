local CelestialComponents = require("Modules.CelestialObjects.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")

-- Which ore the stretches of a belt or ring hold most of, and how rich each is: its rocks' own ore
-- (`AsteroidOre.assignBelt`), added up by where they lie round it, once a field.
local BandOre = {}

-- The stretches a field is cut into.
local ARCS = 60
-- The rocks a stretch names.
local ROCKS = 6

---@class BandArc
---@field itemId integer The ore it holds most of
---@field rich number 0..1: the ore it holds over the field's richest stretch
---@field units integer What its rocks of that ore hold when full
---@field rocks integer[] Its rocks of that ore, those that hold the most first (at most `ROCKS`)
---@field largest integer Its largest rock, whatever it holds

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
    local rocks, largest, held = data:getAsteroidData(), {}, {}
    local members = {}
    for i = 1, ARCS do byOre[i], totals[i], members[i] = {}, 0, {} end
    for index, a in ipairs(rocks) do
        if a.ore and not a.cleared then
            local i = arcAt(a, sinI, cosI)
            local units = AsteroidFieldSystem.fullOf(a)
            held[index] = units
            members[i][#members[i] + 1] = index
            if not largest[i] or a.scale > rocks[largest[i]].scale then largest[i] = index end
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
        local of = {}
        for _, index in ipairs(members[i]) do
            if rocks[index].ore == best then of[#of + 1] = index end
        end
        table.sort(of, function(a, b)
            if held[a] ~= held[b] then return held[a] > held[b] end
            return a < b
        end)
        for n = #of, ROCKS + 1, -1 do of[n] = nil end
        arcs[i] = { itemId = best, rich = totals[i] / most, units = units, rocks = of, largest = largest[i] }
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

---A point of a field's band, from the field's origin (game units).
---@param data AsteroidBeltDataComponent
---@param at number Round it, in stretches from the first one's start (0 .. `BandOre.ARCS`)
---@param across number Off its middle, in halves of its width (-1 .. 1)
---@param above number Off its plane, in its rocks' spread (`getSigma`)
---@return number x, number y, number z
function BandOre.pointAt(data, at, across, above)
    local angle = at / ARCS * 2 * math.pi
    local r = data:getOrbitRadius() + across * 0.5 * data:getWidth()
    local along, off = r * math.sin(angle), above * data:getSigma()
    local sinI, cosI = math.sin(data:getInclination()), math.cos(data:getInclination())
    return r * math.cos(angle), off * cosI - along * sinI, off * sinI + along * cosI
end

BandOre.ARCS = ARCS

return BandOre

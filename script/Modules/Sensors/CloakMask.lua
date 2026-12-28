-- What the cloaks in a hull hide of its spectrum: each that works makes one stretch of the axis silent, and
-- what lies outside it still shows. A design says where the middle of its stretch is (`center`) and how much of
-- the axis it takes (`band`); a damaged cloak, or one short of power, hides that much less of it to both sides.

local ShipModule = require("Modules.Fitting.ShipModule")
local Spectrum = require("Modules.Sensors.Spectrum")
local Defs = require("Shared.Definitions.CloakDefs")

local CloakMask = {}

-- What a hull without a running cloak hides: nothing.
local NONE = {}

---@class CloakStretch The bins that a cloak makes silent
---@field first integer
---@field last integer

--- The two ends of what a cloak hides, powers of ten.
---@param center number
---@param band number the share of the axis
---@return number from
---@return number to
function CloakMask.reach(center, band)
    local half = band * Spectrum.DECADES / 2
    return center - half, center + half
end

--- The bins whose middle lies in what a cloak hides.
---@param center number
---@param band number
---@return CloakStretch|nil nil for a stretch too narrow to hold one
local function stretchOf(center, band)
    local from, to = CloakMask.reach(center, band)
    local first, last = Spectrum.binOf(from), Spectrum.binOf(to)
    if Spectrum.decadeOf(first) < from then first = first + 1 end
    if Spectrum.decadeOf(last) >= to then last = last - 1 end
    return first <= last and { first = first, last = last } or nil
end

--- What the cloaks that work in a hull's slots hide now.
---@param slots SlotsComponent one whose modules have power
---@return CloakStretch[] stretches to read only
function CloakMask.of(slots)
    local power, stretches = slots:getPower(), NONE
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local level = module and module.type == "cloak" and power:levelOf(slot.id) or 0
        if level > 0 then
            local band = module.stats.band * ShipModule.condition(module) * level
            if stretches == NONE then stretches = {} end
            stretches[#stretches + 1] = stretchOf(module.stats.center, band)
        end
    end
    return stretches
end

---@param a CloakStretch[]
---@param b CloakStretch[]
---@return boolean
function CloakMask.same(a, b)
    if #a ~= #b then return false end
    for i, stretch in ipairs(a) do
        if stretch.first ~= b[i].first or stretch.last ~= b[i].last then return false end
    end
    return true
end

--- Silences a row where cloaks hide it.
---@param row number[] written over
---@param stretches CloakStretch[]
function CloakMask.hide(row, stretches)
    for _, stretch in ipairs(stretches) do
        for i = stretch.first, stretch.last do row[i] = 0 end
    end
end

--- Whether cloaks hide a place on the axis.
---@param stretches CloakStretch[]
---@param decade number a power of ten
---@return boolean
function CloakMask.covers(stretches, decade)
    local bin = Spectrum.binOf(decade)
    for _, stretch in ipairs(stretches) do
        if bin >= stretch.first and bin <= stretch.last then return true end
    end
    return false
end

--- The part of a ship's spectrum that a cloak hides, by where its middle is.
---@param center number a power of ten
---@return CloakPartDefinition
function CloakMask.partOf(center)
    for _, part in ipairs(Defs.parts) do
        if center >= part.from then return part end
    end
    return Defs.parts[#Defs.parts]
end

return CloakMask

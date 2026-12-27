-- What the ships and stations of the game have for a signature to be added up from: the modules in their
-- slots, and a station's production.

local Economy = require("Modules.Economy.Components")
local FittingComponents = require("Modules.Fitting.Components")
local FittedSignature = require("Modules.Sensors.FittedSignature")

local HullSignatures = {}

---A new signature for a hull, to keep up to date with `FittedSignature:update`.
---@param entity Entity
---@return FittedSignature|nil Nil for a hull built without modules
function HullSignatures.of(entity)
    local slots = entity:get(FittingComponents.Slots)
    if not (slots and slots:getPower()) then return nil end
    return FittedSignature(slots, entity:get(Economy.Production))
end

---The power a hull's modules and production draw now.
---@param entity Entity
---@return number mw 0 for a hull built without modules
function HullSignatures.drawOf(entity)
    local slots = entity:get(FittingComponents.Slots)
    local power = slots and slots:getPower()
    if not power then return 0 end
    local production = entity:get(Economy.Production)
    return power:getLoad() + FittedSignature.productionDraw(production)
end

return HullSignatures

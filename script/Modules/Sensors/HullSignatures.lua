-- What the ships and stations of the game have for a signature to be added up from: the modules in their
-- slots, and a station's production. And the power those work on and how hot the hull runs with them, for
-- what needs only that.

local Economy = require("Modules.Economy.Components")
local FittingComponents = require("Modules.Fitting.Components")
local ShipHeat = require("Modules.Fitting.ShipHeat")
local FittedSignature = require("Modules.Sensors.FittedSignature")
local HullGlow = require("Modules.Sensors.HullGlow")

local HullSignatures = {}

---A new signature for a hull, to keep up to date with `FittedSignature:update`.
---@param entity Entity
---@return FittedSignature|nil Nil for a hull built without modules
function HullSignatures.of(entity)
    local slots = entity:get(FittingComponents.Slots)
    if not (slots and slots:getPower()) then return nil end
    return FittedSignature(slots, entity:get(Economy.Production))
end

---The power a hull's modules and production work on now, from its reactor or from its capacitor.
---@param entity Entity
---@return number mw 0 for a hull built without modules
function HullSignatures.drawOf(entity)
    local slots = entity:get(FittingComponents.Slots)
    local power = slots and slots:getPower()
    if not power then return 0 end
    local production = entity:get(Economy.Production)
    return power:getUse() + FittedSignature.productionDraw(production)
end

---How hot a hull runs now, by what its modules and production give off.
---@param entity Entity
---@param radius number metres
---@return number level 0 to 1; 0 for a hull built without modules
function HullSignatures.levelOf(entity, radius)
    local slots = entity:get(FittingComponents.Slots)
    if not slots then return 0 end
    local _, heat = FittedSignature.productionDraw(entity:get(Economy.Production))
    return HullGlow.levelOf(ShipHeat.of(slots) + heat, radius)
end

return HullSignatures

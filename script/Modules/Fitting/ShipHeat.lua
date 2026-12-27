---The heat a hull's modules give off now. A module gives off its `heat` at full work, and less in step with
---the power it draws; so what makes it draw less (idling, damage, a shortage, being off) makes it cooler,
---and boost makes an engine hotter than full work does. A reactor's goes by the share of its output that it
---supplies. Nothing keeps heat: it is worked out from what the modules do at the moment it is asked for, and
---nothing on board goes by it. Sensors see it as the hull's glow (`HullGlow`).
---Design: doc/script/power.md

local ShipModule = require("Modules.Fitting.ShipModule")

local ShipHeat = {}

---What a module gives off that draws `draw`.
---@param module { heat: number, power: { idle: number, full: number } } e.g. a `ShipModule`
---@param draw number MW
---@return number heat
function ShipHeat.ofDraw(module, draw)
    return module.power.full > 0 and module.heat * draw / module.power.full or 0
end

---What the modules in a hull's slots give off now; 0 for a hull whose modules have no power.
---@param slots SlotsComponent
---@return number heat
function ShipHeat.of(slots)
    local power = slots:getPower()
    if not power then return 0 end
    local output, heat = power:getOutput(), 0
    local used = output > 0 and math.min(1, power:getLoad() / output) or 0
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "reactor" then
            heat = heat + module.heat * ShipModule.condition(module) * used
        elseif module then
            heat = heat + ShipHeat.ofDraw(module, power:drawOf(slot.id))
        end
    end
    return heat
end

return ShipHeat

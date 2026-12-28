---The heat a hull's modules give off now. A module gives off its `heat` at full work, and less in step with
---the power it works on; so what makes that less (idling, damage, a shortage, being off) makes it cooler,
---and boost makes an engine hotter than full work does. A reactor stands for the ship's whole power supply: its
---heat goes by what the modules work on, as a share of its output, so a boost that the capacitor feeds counts as
---one that the reactor does. Heat sinks take their `cooling` off all that, each by its health, down to nothing.
---Nothing keeps heat: it is worked out from what the modules do at the moment it is asked for, and nothing on
---board goes by it. Sensors see it as the hull's glow (`HullGlow`).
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

---What the modules in a hull's slots give off now that its heat sinks don't carry off; 0 for a hull whose
---modules have no power.
---@param slots SlotsComponent
---@return number heat
function ShipHeat.of(slots)
    local power = slots:getPower()
    if not power then return 0 end
    local output, heat, cooling = power:getOutput(), 0, 0
    local used = output > 0 and math.min(1, power:getUse() / output) or 0
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "reactor" then
            heat = heat + module.heat * ShipModule.condition(module) * used
        elseif module and module.type == "heat-sink" then
            cooling = cooling + module.stats.cooling * ShipModule.condition(module)
        elseif module then
            heat = heat + ShipHeat.ofDraw(module, power:useOf(slot.id))
        end
    end
    return math.max(0, heat - cooling)
end

return ShipHeat

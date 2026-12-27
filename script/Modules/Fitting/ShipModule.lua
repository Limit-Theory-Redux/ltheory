---A ship module: one item with a type, a size and its own numbers, built from a design of the catalogue
---(`FittingData`). It copies every number of its design when it is made; from then on they are its
---own, so two modules of one design can differ (damage, wear, a later revision of the design). A module
---is plain data: tables of numbers and text, saved as it is.
---Design: doc/script/fitting.md

---@class ShipModule
---@field blueprint string The id of the design it was built from
---@field type string Its module type (`FittingData` types)
---@field size string sm, m, l or xl
---@field maker string
---@field archetype string
---@field revision number
---@field year integer The year it was made
---@field health { current: number, max: number }
---@field power { idle: number, full: number } MW drawn idle and fully working
---@field heat number Heat it adds a second, fully working
---@field mass number kg
---@field volume number m3
---@field stats table<string, any> Its type's stats
---@field traits string[]

local ShipModule = {}

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

---A module built from `design`, at full health unless `options.health` says otherwise.
---@param design ModuleDesign
---@param options { year: integer|nil, health: number|nil }|nil
---@return ShipModule
function ShipModule.create(design, options)
    assert(type(design) == "table" and design.id, "a module is built from a design")
    options = options or {}
    local maxHealth = design.health
    return {
        blueprint = design.id,
        type = design.type,
        size = design.size,
        maker = design.maker,
        archetype = design.archetype,
        revision = design.revision,
        year = options.year or design.year,
        health = { current = math.min(options.health or maxHealth, maxHealth), max = maxHealth },
        power = { idle = design.power.idle, full = design.power.full },
        heat = design.heat,
        mass = design.mass,
        volume = design.volume,
        stats = copy(design.stats),
        traits = copy(design.traits),
    }
end

---Its name as a player reads it: maker, archetype and revision ("Halden Yards Ember reactor v1.0").
---@param module ShipModule
---@return string
function ShipModule.name(module)
    return string.format("%s %s v%.1f", module.maker, module.archetype, module.revision)
end

---Its health as a share of its most, 0 to 1: what its capability scales with.
---@param module ShipModule
---@return number
function ShipModule.condition(module)
    if module.health.max <= 0 then return 0 end
    return (math.max(0, math.min(1, module.health.current / module.health.max)))
end

return ShipModule

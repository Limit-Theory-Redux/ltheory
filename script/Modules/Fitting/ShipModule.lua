---A ship module: one item with a type, a size and its own numbers, built from a design of the catalogue
---(`FittingData`). It copies every number of its design when it is made; from then on they are its
---own, so two modules of one design can differ (damage, wear, a later revision of the design). A module
---is plain data: tables of numbers and text. A save holds its design's id, its serial number, its health and
---the numbers it no longer shares with its design (`record`).
---Design: doc/script/fitting.md

---@class ShipModule
---@field blueprint string The id of the design it was built from
---@field serial integer Its serial number, no other module's of the game
---@field type string Its module type (`FittingData` types)
---@field size string sm, m, l or xl
---@field maker string
---@field archetype string
---@field revision number
---@field year integer The year it was made
---@field health { current: number, max: number }
---@field power { idle: number, full: number } MW drawn idle and fully working
---@field heat number What it gives off, fully working (`ShipHeat`)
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

-- The last serial number the running game gave a module.
local lastSerial = 0

---The last serial number the running game gave a module.
---@return integer
function ShipModule.getLastSerial() return lastSerial end

---Has the running game go on from this serial number.
---@param serial integer
function ShipModule.setLastSerial(serial) lastSerial = serial end

---@return integer
local function nextSerial()
    lastSerial = lastSerial + 1
    return lastSerial
end

---A module built from `design`, at full health unless `options.health` says otherwise, with the game's next
---serial number unless `options.serial` gives it one.
---@param design ModuleDesign
---@param options { year: integer|nil, health: number|nil, serial: integer|nil }|nil
---@return ShipModule
function ShipModule.create(design, options)
    assert(type(design) == "table" and design.id, "a module is built from a design")
    options = options or {}
    local maxHealth = design.health
    return {
        blueprint = design.id,
        serial = options.serial or nextSerial(),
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

-- What a module copies whole from its design, besides its health and its stats. Its type and size are its
-- design's for good.
local COPIED = { "maker", "archetype", "revision", "year", "power", "heat", "mass", "volume", "traits" }

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do
        if not same(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

---@class ModuleRecord A module as a save holds it
---@field design string Its design's id
---@field serial integer|nil Nil in a save from before modules had one
---@field health number
---@field own table|nil The fields of a design that are the module's own: of its `stats`, only those
---@field off boolean|nil Whether it is switched off in its slot

---What the module no longer shares with its design as it is now; nil for nothing.
---@param module ShipModule
---@param design ModuleDesign
---@return table|nil
local function ownOf(module, design)
    local own, stats = {}, {}
    for _, field in ipairs(COPIED) do
        if not same(module[field], design[field]) then own[field] = copy(module[field]) end
    end
    if module.health.max ~= design.health then own.health = module.health.max end
    for stat, value in pairs(module.stats) do
        if value ~= design.stats[stat] then stats[stat] = value end
    end
    if next(stats) ~= nil then own.stats = stats end
    return next(own) ~= nil and own or nil
end

---@param module ShipModule
---@param design ModuleDesign|nil Its design, when there is one of its id
---@return ModuleRecord
function ShipModule.record(module, design)
    return { design = module.blueprint, serial = module.serial, health = module.health.current,
        own = design and ownOf(module, design) }
end

---The design to build a saved module from (`create`): its own design, with what the module had of its own
---in place of it. A stat the design no longer has is left out.
---@param record ModuleRecord
---@param design ModuleDesign
---@return ModuleDesign
function ShipModule.designOf(record, design)
    if not record.own then return design end
    local built = {}
    for field, value in pairs(design) do built[field] = value end
    for field, value in pairs(record.own) do built[field] = value end
    built.stats = copy(design.stats)
    for stat, value in pairs(record.own.stats or {}) do
        if built.stats[stat] ~= nil then built.stats[stat] = value end
    end
    return built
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
    return math.max(0, math.min(1, module.health.current / module.health.max))
end

return ShipModule

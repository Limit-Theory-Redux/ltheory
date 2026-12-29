---The fitting data: the module catalogue (the module types, `ModuleTypeDefs`, and the designs modules
---are built from) and the slot rules (`SlotDefs`: slot types, mount types, size classes, internal slots,
---slot sizes). Every number a module starts with comes from here. The types and the rules are the same in
---every game; the designs are the running game's own, which start as `ModuleDesignDefs`
---(`ModuleDesigns`). `build` checks any such tables, so tests can try other data.
---Design: doc/script/fitting.md

local ModuleTypeDefs = require("Shared.Definitions.ModuleTypeDefs")
local ModuleDesignDefs = require("Shared.Definitions.ModuleDesignDefs")
local SlotDefs = require("Shared.Definitions.SlotDefs")

local FittingData = {}

---The sizes of slots and modules, the weapon mount scale (`Enums.Weapon.MountSizeClass`).
FittingData.SIZES = { "sm", "m", "l", "xl" }

local SIZE_SET = { sm = true, m = true, l = true, xl = true }
-- The kinds of hull, each with internal slots of its own reserved (`SlotLayout`).
local HULL_KINDS = { "ship", "station" }
local STAT_KINDS = { number = true, flag = true, text = true }

---@class ModuleType
---@field id string
---@field name string
---@field stats table<string, ModuleStatSpec>
---@field statOrder string[] Its stat names, sorted

---@class SlotType
---@field id string
---@field name string
---@field takes table<string, boolean> Module types and weapon families
---@field unlessOwn table<string, boolean> The module types it refuses on a hull with a slot of their own
---@field breadth integer How many it takes
---@field standard boolean Whether a ship is always built with a module in it

---@class FittingTables
---@field types table<string, ModuleType>
---@field typeOrder string[]
---@field designs table<string, ModuleDesign>
---@field designOrder string[] In the catalogue's order
---@field slotTypes table<string, SlotType>
---@field slotTypeOrder string[]
---@field mountTypes table<string, string> Mount role (or `default`) -> slot type
---@field baseLengthM number
---@field reserved table<string, string[]> The reserved internal slots' types, in order, by hull kind
---@field byBlueprint table<string, string[]> A blueprint's internal slots' types after the reserved, in order
---@field further table<string, string[]> The types of the slots past the reserved without a blueprint, by hull kind
---@field perSizeClass integer
---@field least integer
---@field slotSizes string[] By size class from 0

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function isList(value)
    if type(value) ~= "table" then return false end
    local n = 0
    for _ in pairs(value) do n = n + 1 end
    return n == #value
end

---Is `value` a list (a table with only the keys 1 to n)?
---@param value any
---@return boolean
FittingData.isList = isList

local function isText(value) return type(value) == "string" and #value > 0 end

local function isAbove0(value) return type(value) == "number" and value > 0 and value < math.huge end

local function isCount(value) return type(value) == "number" and value >= 0 and value == math.floor(value) end

-- The weapon families a mount may take.
local function weaponFamilies()
    local families = {}
    for _, family in pairs(Enums.Weapon.Family) do families[family] = true end
    return families
end

local function checkStat(spec, value, where, problems)
    if spec.kind == "number" then
        if type(value) ~= "number" or value < 0 then problems[#problems + 1] = where .. ": a number, at least 0" end
    elseif spec.kind == "flag" then
        if type(value) ~= "boolean" then problems[#problems + 1] = where .. ": true or false" end
    elseif spec.kind == "text" then
        if not isText(value) then problems[#problems + 1] = where .. ": text" end
    end
end

local function buildTypes(raw, problems)
    local types = {}
    if type(raw) ~= "table" then
        problems[#problems + 1] = "types: a table of module types by id"
        return types
    end
    for id, entry in pairs(raw) do
        local where = "types." .. tostring(id)
        if type(entry) ~= "table" or not isText(entry.name) or type(entry.stats) ~= "table" then
            problems[#problems + 1] = where .. ": a name and its stats"
        else
            local stats = {}
            for stat, spec in pairs(entry.stats) do
                if type(spec) ~= "table" or not STAT_KINDS[spec.kind] or not isText(spec.about) then
                    problems[#problems + 1] = string.format(
                        "%s.stats.%s: a kind (number, flag, text) and what it means", where, stat)
                else
                    stats[stat] = { kind = spec.kind, about = spec.about }
                end
            end
            types[id] = { id = id, name = entry.name, stats = stats, statOrder = sortedKeys(stats) }
        end
    end
    return types
end

local function checkPower(power)
    return type(power) == "table" and type(power.idle) == "number" and type(power.full) == "number"
        and power.idle >= 0 and power.full >= power.idle
end

local function checkDesign(design, types, where, problems)
    local function need(ok, what) if not ok then problems[#problems + 1] = where .. ": " .. what end end
    local moduleType = types[design.type]
    need(moduleType ~= nil, "type: unknown type '" .. tostring(design.type) .. "'")
    need(SIZE_SET[design.size], "size: sm, m, l or xl")
    need(isText(design.maker), "maker: a name")
    need(isText(design.archetype), "archetype: a name")
    need(type(design.revision) == "number" and design.revision >= 1, "revision: 1 or above")
    need(isCount(design.year), "year: a whole year")
    need(isAbove0(design.health), "health: above 0")
    need(checkPower(design.power), "power: idle at least 0, full at least idle")
    need(type(design.heat) == "number" and design.heat >= 0, "heat: at least 0")
    need(isAbove0(design.mass), "mass: above 0")
    need(isAbove0(design.volume), "volume: above 0")
    need(design.priceFactor == nil or isAbove0(design.priceFactor), "priceFactor: above 0, or none")
    need(isList(design.traits), "traits: a list of names")
    if isList(design.traits) then
        for _, trait in ipairs(design.traits) do need(isText(trait), "traits: a list of names") end
    end
    if type(design.stats) ~= "table" then
        need(false, "stats: its type's stats")
    elseif moduleType then
        for _, stat in ipairs(moduleType.statOrder) do
            if design.stats[stat] == nil then
                need(false, "stats." .. stat .. ": missing")
            else
                checkStat(moduleType.stats[stat], design.stats[stat], where .. ".stats." .. stat, problems)
            end
        end
        for stat in pairs(design.stats) do
            need(moduleType.stats[stat] ~= nil, "stats." .. tostring(stat) .. ": no stat of type " .. moduleType.id)
        end
    end
end

---What is wrong with one design, one line each; nil when it checks.
---@param design any
---@param types table<string, ModuleType>
---@return string[]|nil problems
function FittingData.checkDesign(design, types)
    if type(design) ~= "table" or not isText(design.id) then return { "a design: a table with an id" } end
    local problems = {}
    checkDesign(design, types, "design " .. design.id, problems)
    return #problems > 0 and problems or nil
end

local function buildDesigns(raw, types, problems)
    local designs, order = {}, {}
    if not isList(raw) then
        problems[#problems + 1] = "designs: a list of designs"
        return designs, order
    end
    for i, design in ipairs(raw) do
        local where = string.format("designs[%d]", i)
        if type(design) ~= "table" or not isText(design.id) then
            problems[#problems + 1] = where .. ": an id"
        elseif designs[design.id] then
            problems[#problems + 1] = where .. ": id '" .. design.id .. "' twice"
        else
            checkDesign(design, types, "design " .. design.id, problems)
            designs[design.id] = design
            order[#order + 1] = design.id
        end
    end
    return designs, order
end

---What a slot type takes: the module types and weapon families of its list that exist.
---@return table<string, boolean> takes
---@return integer breadth How many it takes
---@return integer modules How many of them are module types
local function takesOf(list, types, families, where, problems)
    local takes, breadth, modules = {}, 0, 0
    for _, what in ipairs(list) do
        if types[what] or families[what] then
            if not takes[what] then breadth = breadth + 1 end
            takes[what] = true
            if types[what] then modules = modules + 1 end
        else
            problems[#problems + 1] = string.format("%s.takes: '%s' is no module type or weapon family", where,
                tostring(what))
        end
    end
    return takes, breadth, modules
end

---The module types a slot type refuses on a hull with a slot of their own, each one that it takes.
---@return table<string, boolean>
local function unlessOwnOf(list, takes, types, where, problems)
    local refused = {}
    for _, what in ipairs(list or {}) do
        refused[what] = true
        if not (types[what] and takes[what]) then
            problems[#problems + 1] = string.format("%s.unlessOwn: '%s' is no module type it takes", where,
                tostring(what))
        end
    end
    return refused
end

local function buildSlotTypes(raw, types, problems)
    local slotTypes = {}
    if type(raw) ~= "table" then
        problems[#problems + 1] = "slotTypes: a table of slot types by id"
        return slotTypes
    end
    local families = weaponFamilies()
    for id, entry in pairs(raw) do
        local where = "slotTypes." .. tostring(id)
        if type(entry) ~= "table" or not isText(entry.name) or not isList(entry.takes) then
            problems[#problems + 1] = where .. ": a name and what it takes"
        else
            local takes, breadth, modules = takesOf(entry.takes, types, families, where, problems)
            if entry.standard and not (breadth == 1 and modules == 1) then
                problems[#problems + 1] = where .. ": a standard slot type takes one module type"
            end
            slotTypes[id] = { id = id, name = entry.name, takes = takes, breadth = breadth,
                unlessOwn = unlessOwnOf(entry.unlessOwn, takes, types, where, problems),
                standard = entry.standard == true }
        end
    end
    -- A module type no slot takes could never be fitted.
    for typeId in pairs(types) do
        local taken = false
        for _, slotType in pairs(slotTypes) do taken = taken or slotType.takes[typeId] == true end
        if not taken then problems[#problems + 1] = "slotTypes: no slot type takes '" .. typeId .. "'" end
    end
    return slotTypes
end

local function buildMountTypes(raw, slotTypes, problems)
    local mountTypes = {}
    if type(raw) ~= "table" or raw.default == nil then
        problems[#problems + 1] = "mountTypes: a default slot type"
        return mountTypes
    end
    local roles = {}
    for _, role in pairs(Enums.Weapon.MountRole) do roles[role] = true end
    for role, slotType in pairs(raw) do
        if role ~= "default" and not roles[role] then
            problems[#problems + 1] = "mountTypes." .. tostring(role) .. ": not a mount role"
        elseif not slotTypes[slotType] then
            problems[#problems + 1] = string.format("mountTypes.%s: unknown slot type '%s'", tostring(role),
                tostring(slotType))
        else
            mountTypes[role] = slotType
        end
    end
    return mountTypes
end

-- A list of known slot types, or an empty one with a problem.
local function slotTypeList(data, list, where, problems)
    if not isList(list) then
        problems[#problems + 1] = where .. ": a list of slot types"
        return {}
    end
    local known = {}
    for _, slotType in ipairs(list) do
        if data.slotTypes[slotType] then
            known[#known + 1] = slotType
        else
            problems[#problems + 1] = where .. ": unknown slot type '" .. tostring(slotType) .. "'"
        end
    end
    return known
end

-- A list of slot types for each hull kind.
local function byHullKind(data, raw, where, problems)
    local lists, known = {}, {}
    for _, hullKind in ipairs(HULL_KINDS) do
        known[hullKind] = true
        lists[hullKind] = slotTypeList(data, raw[hullKind], where .. "." .. hullKind, problems)
    end
    for hullKind in pairs(raw) do
        if not known[hullKind] then
            problems[#problems + 1] = where .. ": unknown hull kind '" .. tostring(hullKind) .. "'"
        end
    end
    return lists
end

local function buildInternal(data, internal, problems)
    if type(internal) ~= "table" or type(internal.reserved) ~= "table" or type(internal.byBlueprint) ~= "table"
        or type(internal.further) ~= "table" then
        problems[#problems + 1] = "internal: reserved, byBlueprint, further, perSizeClass and least"
        return
    end
    data.reserved = byHullKind(data, internal.reserved, "internal.reserved", problems)
    data.further = byHullKind(data, internal.further, "internal.further", problems)
    local most = 0
    for _, hullKind in ipairs(HULL_KINDS) do
        most = math.max(most, #data.reserved[hullKind])
        if #data.further[hullKind] == 0 then
            problems[#problems + 1] = "internal.further." .. hullKind .. ": one slot type or more"
        end
    end
    data.byBlueprint = {}
    for blueprint, list in pairs(internal.byBlueprint) do
        data.byBlueprint[blueprint] = slotTypeList(data, list, "internal.byBlueprint." .. tostring(blueprint), problems)
    end
    if not isCount(internal.perSizeClass) then problems[#problems + 1] = "internal.perSizeClass: a whole number" end
    if not isCount(internal.least) or internal.least < most then
        problems[#problems + 1] = "internal.least: a whole number, at least the reserved slots"
    end
    data.perSizeClass, data.least = internal.perSizeClass, internal.least
end

local function buildRules(data, slots, problems)
    local sizeClass = slots.sizeClass
    if type(sizeClass) ~= "table" or type(sizeClass.baseLengthM) ~= "number" or sizeClass.baseLengthM <= 0 then
        problems[#problems + 1] = "sizeClass.baseLengthM: a length above 0"
    else
        data.baseLengthM = sizeClass.baseLengthM
    end

    buildInternal(data, slots.internal, problems)

    local sizes = slots.slotSizes and slots.slotSizes.bySizeClass
    if not isList(sizes) or #sizes == 0 then
        problems[#problems + 1] = "slotSizes.bySizeClass: a list of sizes"
    else
        for _, size in ipairs(sizes) do
            if not SIZE_SET[size] then
                problems[#problems + 1] = "slotSizes.bySizeClass: unknown size '" .. tostring(size) .. "'"
            end
        end
        data.slotSizes = sizes
    end
end

---The fitting data from the module types, the designs and the slot rules (in the shape of
---`ModuleTypeDefs`, `ModuleDesignDefs` and `SlotDefs`), or nil and the problems found, one line each.
---Its designs are the given tables themselves, not copies.
---@param types table<string, ModuleTypeDefinition>
---@param designs ModuleDesign[]
---@param slots SlotRulesDefinition
---@return FittingTables|nil data
---@return string[]|nil problems
function FittingData.build(types, designs, slots)
    local problems = {}
    if type(types) ~= "table" or type(designs) ~= "table" or type(slots) ~= "table" then
        return nil, { "the module types, the designs and the slot rules are tables" }
    end
    local data = {}
    data.types = buildTypes(types, problems)
    data.typeOrder = sortedKeys(data.types)
    data.designs, data.designOrder = buildDesigns(designs, data.types, problems)
    data.slotTypes = buildSlotTypes(slots.slotTypes, data.types, problems)
    data.slotTypeOrder = sortedKeys(data.slotTypes)
    data.mountTypes = buildMountTypes(slots.mountTypes, data.slotTypes, problems)
    buildRules(data, slots, problems)
    if #problems > 0 then return nil, problems end
    return data, nil
end

---@type FittingTables|nil
local starting = nil

---The fitting data every game starts with, checked the first time it is asked for: its designs are
---`ModuleDesignDefs`' own tables, not to be changed. Data that doesn't check stops the game with every
---problem found.
---@return FittingTables
function FittingData.starting()
    if starting then return starting end
    local data, problems = FittingData.build(ModuleTypeDefs, ModuleDesignDefs, SlotDefs)
    if not data then
        error("fitting data doesn't check:\n  " .. table.concat(problems or {}, "\n  "), 2)
    end
    starting = data
    return data
end

---@type FittingTables|nil
local running = nil

---The running game's fitting data: the module types and slot rules every game has, and the game's own
---designs, changed only through `ModuleDesigns`. Always the same table, so what holds it sees the designs
---of the game that runs.
---@return FittingTables
function FittingData.get()
    if running then return running end
    local data = {}
    for key, value in pairs(FittingData.starting()) do data[key] = value end
    running = data
    FittingData.startDesigns()
    return data
end

---Gives the running game a copy of the starting designs, in place of the ones it has.
function FittingData.startDesigns()
    local data, from = FittingData.get(), FittingData.starting()
    data.designs, data.designOrder = {}, {}
    for i, id in ipairs(from.designOrder) do
        data.designs[id], data.designOrder[i] = DeepClone(from.designs[id]), id
    end
end

return FittingData

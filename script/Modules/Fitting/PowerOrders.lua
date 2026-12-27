---The orders ships feed their modules in (`PowerDefs`), checked: which group each module type is fed in, and
---each hull design's order of the groups. A design without an order of its own has the default one.
---Design: doc/script/power.md

local LoadoutDefs = require("Shared.Definitions.LoadoutDefs")
local ModuleTypeDefs = require("Shared.Definitions.ModuleTypeDefs")
local PowerDefs = require("Shared.Definitions.PowerDefs")

local PowerOrders = {}

-- The module types that draw no power, so no group feeds them.
local UNPOWERED = { reactor = true, ["armor-plating"] = true, ["heat-sink"] = true, ["cargo-pod"] = true }

---@class PowerOrderTables
---@field groups table<string, PowerGroupDefinition>
---@field groupOf table<string, string> Module type -> its group
---@field boostGroup string The group the engines' boost is fed in
---@field defaultOrder string[]
---@field orderByBlueprint table<string, string[]>

---Gives each module type its group in `tables`, and finds the one that boost is fed in.
local function checkGroups(defs, tables, problems)
    for id, group in pairs(defs.groups) do
        for _, moduleType in ipairs(group.takes) do
            if not ModuleTypeDefs[moduleType] then
                problems[#problems + 1] = string.format("groups.%s: unknown module type '%s'", id, tostring(moduleType))
            elseif tables.groupOf[moduleType] then
                problems[#problems + 1] = string.format("groups.%s: %s is in %s too", id, moduleType,
                    tables.groupOf[moduleType])
            end
            tables.groupOf[moduleType] = id
        end
        if group.boost and tables.boostGroup then problems[#problems + 1] = "groups: boost is in two of them" end
        if group.boost then tables.boostGroup = id end
    end
    if not tables.boostGroup then problems[#problems + 1] = "groups: boost is in none" end
    for moduleType in pairs(ModuleTypeDefs) do
        if not tables.groupOf[moduleType] and not UNPOWERED[moduleType] then
            problems[#problems + 1] = "groups: none takes " .. moduleType
        end
    end
end

---Checks that an order names every group once.
local function checkOrder(defs, order, where, problems)
    local seen = {}
    for _, id in ipairs(order) do
        if not defs.groups[id] then
            problems[#problems + 1] = string.format("%s: unknown group '%s'", where, tostring(id))
        elseif seen[id] then
            problems[#problems + 1] = string.format("%s: %s twice", where, id)
        end
        seen[id] = true
    end
    for id in pairs(defs.groups) do
        if not seen[id] then problems[#problems + 1] = string.format("%s: no %s", where, id) end
    end
end

---The orders from their definition (in the shape of `PowerDefs`), or nil and the problems found, one line
---each.
---@param defs PowerDefinition
---@return PowerOrderTables|nil
---@return string[]|nil problems
function PowerOrders.build(defs)
    local problems = {}
    local tables = { groups = defs.groups, groupOf = {}, defaultOrder = defs.defaultOrder,
        orderByBlueprint = defs.orderByBlueprint }
    checkGroups(defs, tables, problems)
    checkOrder(defs, defs.defaultOrder, "defaultOrder", problems)
    for blueprint, order in pairs(defs.orderByBlueprint) do
        local where = "orderByBlueprint." .. tostring(blueprint)
        if not LoadoutDefs[blueprint] then problems[#problems + 1] = where .. ": no such blueprint" end
        checkOrder(defs, order, where, problems)
    end
    table.sort(problems)
    if #problems > 0 then return nil, problems end
    return tables, nil
end

local loaded = nil

---The orders, checked the first time they are asked for. Data that doesn't check stops the game with every
---problem found.
---@return PowerOrderTables
function PowerOrders.get()
    if loaded then return loaded end
    local tables, problems = PowerOrders.build(PowerDefs)
    if not tables then
        error("power orders don't check:\n  " .. table.concat(problems or {}, "\n  "), 2)
    end
    loaded = tables
    return loaded
end

---The order the hull design `blueprint` feeds its groups in, the first fed first.
---@param blueprint string|nil
---@return string[]
function PowerOrders.of(blueprint)
    local tables = PowerOrders.get()
    return blueprint and tables.orderByBlueprint[blueprint] or tables.defaultOrder
end

return PowerOrders

---Default loadouts (`res/data/fitting/loadouts.toml`): the modules a ship is built with, by ship kind or
---`Player`. A slot whose type takes one module type (a reactor, maneuvering or engine slot) gets the
---design of that type at its size, or the largest smaller one, unless its loadout names one for that
---slot type; a loadout's `internal` modules then go into the first free internal slots they fit.
---Weapon mounts are left as they are. Read and checked once, against the fitting data.
---Design: doc/script/fitting.md

local FitRules = require("Modules.Fitting.FitRules")
local FittingData = require("Modules.Fitting.FittingData")
local ShipModule = require("Modules.Fitting.ShipModule")

local Loadouts = {}

Loadouts.PATH = "res/data/fitting/loadouts.toml"

---@class Loadout
---@field bySlotType table<string, string> Slot type -> the design it gets instead of its default
---@field internal string[] Design ids for the internal slots, in order

---The one module type a slot type takes; nil when it takes several, or weapons.
---@param data FittingTables
---@param slotType string
---@return string|nil
local function soleType(data, slotType)
    local entry = data.slotTypes[slotType]
    local only = nil
    for what in pairs(entry and entry.takes or {}) do
        if only or not data.types[what] then return nil end
        only = what
    end
    return only
end

---Does a ship's internal slot of any type take `moduleType`?
---@param data FittingTables
---@param moduleType string
---@return boolean
local function internalTakes(data, moduleType)
    if FitRules.takes(data, "internal", moduleType) then return true end
    for _, slotType in ipairs(data.reserved.ship) do
        if FitRules.takes(data, slotType, moduleType) then return true end
    end
    return false
end

---The design a slot of `slotType` and `size` gets by default: of the one module type it takes, at its
---size or the largest smaller, the first in the catalogue. Nil for a slot type without one module type.
---@param data FittingTables
---@param slotType string
---@param size string
---@return ModuleDesign|nil
function Loadouts.defaultDesign(data, slotType, size)
    local moduleType = soleType(data, slotType)
    if not moduleType then return nil end
    local limit = FitRules.sizeRank(size)
    local best, bestRank = nil, 0
    for _, id in ipairs(data.designOrder) do
        local design = data.designs[id]
        local rank = FitRules.sizeRank(design.size)
        if design.type == moduleType and rank <= limit and rank > bestRank then best, bestRank = design, rank end
    end
    return best
end

---Checks one loadout's internal list into `loadout`.
local function buildInternal(data, list, where, loadout, problems)
    if not FittingData.isList(list) then
        problems[#problems + 1] = where .. ".internal: a list of design ids"
        return
    end
    for i, id in ipairs(list) do
        local design = data.designs[id]
        if not design then
            problems[#problems + 1] = string.format("%s.internal[%d]: unknown design '%s'", where, i, tostring(id))
        elseif not internalTakes(data, design.type) then
            problems[#problems + 1] = string.format("%s.internal[%d]: internal slots take no %s", where, i, design.type)
        else
            loadout.internal[#loadout.internal + 1] = id
        end
    end
end

---Checks one loadout: a design for a slot type that takes it, by slot type, and the internal list.
local function buildLoadout(data, entry, where, problems)
    local loadout = { bySlotType = {}, internal = {} }
    if type(entry) ~= "table" then
        problems[#problems + 1] = where .. ": a table"
        return loadout
    end
    for key, value in pairs(entry) do
        local design = data.designs[value]
        if key == "internal" then
            buildInternal(data, value, where, loadout, problems)
        elseif not data.slotTypes[key] then
            problems[#problems + 1] = string.format("%s.%s: not a slot type, or internal", where, tostring(key))
        elseif not design then
            problems[#problems + 1] = string.format("%s.%s: unknown design '%s'", where, key, tostring(value))
        elseif not FitRules.takes(data, key, design.type) then
            problems[#problems + 1] = string.format("%s.%s: %s slots take no %s", where, key, key, design.type)
        else
            loadout.bySlotType[key] = value
        end
    end
    return loadout
end

---The loadouts from their table (as `Toml.Decode` reads it), checked against the fitting data, or nil
---and the problems found, one line each.
---@param raw table
---@param data FittingTables
---@return table<string, Loadout>|nil
---@return string[]|nil problems
function Loadouts.build(raw, data)
    if type(raw) ~= "table" or type(raw.loadouts) ~= "table" then
        return nil, { "loadouts: a table of loadouts by name" }
    end
    local problems, loadouts = {}, {}
    for name, entry in pairs(raw.loadouts) do
        loadouts[name] = buildLoadout(data, entry, "loadouts." .. tostring(name), problems)
    end
    if #problems > 0 then return nil, problems end
    return loadouts, nil
end

local loaded = nil

---The game's loadouts, read and checked the first time they are asked for. Data that doesn't check
---stops the game with every problem found.
---@return table<string, Loadout>
function Loadouts.get()
    if loaded then return loaded end
    local raw = assert(FittingData.read(Loadouts.PATH))
    local loadouts, problems = Loadouts.build(raw, FittingData.get())
    if not loadouts then
        error("loadouts don't check:\n  " .. table.concat(problems or {}, "\n  "), 2)
    end
    loaded = loadouts
    return loaded
end

---Fits `loadout` into a hull's empty slots: each slot of one module type its named or default design,
---then the internal modules, each into the first free internal slot it fits. Returns the design ids
---it found no slot for.
---@param slots SlotsComponent
---@param loadout Loadout|nil Nil fits the default designs only
---@param data FittingTables
---@return string[] left
function Loadouts.fill(slots, loadout, data)
    for _, slot in ipairs(slots:getSlots()) do
        if slot.kind ~= "mount" and not slots:getModule(slot.id) then
            local named = loadout and loadout.bySlotType[slot.type]
            local design = named and data.designs[named] or Loadouts.defaultDesign(data, slot.type, slot.size)
            if design and FitRules.fits(data, slot, design) then slots:setModule(slot.id, ShipModule.create(design)) end
        end
    end
    local left = {}
    for _, id in ipairs(loadout and loadout.internal or {}) do
        local design, placed = data.designs[id], false
        for _, slot in ipairs(slots:getSlots()) do
            local free = not placed and slot.kind == "internal" and not slots:getModule(slot.id)
            if free and FitRules.fits(data, slot, design) then
                slots:setModule(slot.id, ShipModule.create(design))
                placed = true
            end
        end
        if not placed then left[#left + 1] = id end
    end
    return left
end

---Fits the game's loadout `name` (a ship kind's name, or `Player`) into a hull's empty slots; nil, or
---a name without a loadout, fits the default designs only.
---@param slots SlotsComponent
---@param name string|nil
---@return string[] left The design ids it found no slot for
function Loadouts.fit(slots, name)
    return Loadouts.fill(slots, name and Loadouts.get()[name], FittingData.get())
end

return Loadouts

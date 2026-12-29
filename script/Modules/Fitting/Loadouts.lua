---Default loadouts (`LoadoutDefs`): the modules a hull is built with, by its blueprint: a ship kind's
---name, `Player`, or `Station` for every station. A standard slot (a reactor, maneuvering or engine slot)
---gets the design of its type at its size, or the largest smaller one, unless its loadout names one for that
---slot type; a loadout's `internal` modules then go into the free internal slots they fit, each into one of
---its own type before a free slot. Weapon mounts are left as they are. Checked once, against the designs every
---game starts with; a hull gets the running game's.
---Design: doc/script/fitting.md

local FitRules = require("Modules.Fitting.FitRules")
local FittingData = require("Modules.Fitting.FittingData")
local ShipModule = require("Modules.Fitting.ShipModule")
local SlotsComponent = require("Modules.Fitting.Components.SlotsComponent")
local StatFold = require("Modules.Fitting.StatFold")
local LoadoutDefs = require("Shared.Definitions.LoadoutDefs")

local Loadouts = {}

---@class Loadout
---@field bySlotType table<string, string> Slot type -> the design it gets instead of its default
---@field internal string[] Design ids for the internal slots, in order

---The design a slot of `slotType` and `size` gets by default: of the one module type it takes, at its
---size or the largest smaller, the first in the catalogue. Nil for a slot type that isn't standard.
---@param data FittingTables
---@param slotType string
---@param size string
---@return ModuleDesign|nil
function Loadouts.defaultDesign(data, slotType, size)
    local entry = data.slotTypes[slotType]
    if not (entry and entry.standard) then return nil end
    local moduleType = next(entry.takes)
    local limit = FitRules.sizeRank(size)
    local best, bestRank = nil, 0
    for _, id in ipairs(data.designOrder) do
        local design = data.designs[id]
        local rank = FitRules.sizeRank(design.size)
        if design.type == moduleType and rank <= limit and rank > bestRank then best, bestRank = design, rank end
    end
    return best
end

---Checks that the internal modules of the blueprint `name` (`list`, their designs' ids; an unknown one is
---passed over) each find a slot of it, whatever their sizes: those are the hull's, which only a ship has.
---Without such a blueprint the hull's size sets how many slots there are, so only that some slot takes each.
local function checkSlots(data, list, name, where, problems)
    local blueprint = data.byBlueprint[name]
    local further = data.further[name == "Station" and "station" or "ship"]
    local slots, taken, types = {}, {}, blueprint or further
    for i, slotType in ipairs(types) do
        slots[i] = { id = i, kind = "internal", type = slotType, size = "xl",
            refuses = FitRules.refusedOn(data, slotType, types) }
    end
    for i, id in ipairs(list) do
        local design = data.designs[id]
        local slot = design
            and FitRules.slotFor(data, slots, design, function(s) return not (blueprint and taken[s.id]) end)
        if slot then
            taken[slot.id] = true
        elseif design then
            problems[#problems + 1] = string.format("%s.internal[%d]: no slot for %s", where, i, design.id)
        end
    end
end

---Checks one loadout's internal list into `loadout`.
local function buildInternal(data, list, name, where, loadout, problems)
    if not FittingData.isList(list) then
        problems[#problems + 1] = where .. ".internal: a list of design ids"
        return
    end
    for i, id in ipairs(list) do
        if data.designs[id] then
            loadout.internal[#loadout.internal + 1] = id
        else
            problems[#problems + 1] = string.format("%s.internal[%d]: unknown design '%s'", where, i, tostring(id))
        end
    end
    checkSlots(data, list, name, where, problems)
end

---Checks one loadout: a design for a slot type that takes it, by slot type, and the internal list.
local function buildLoadout(data, name, entry, problems)
    local loadout, where = { bySlotType = {}, internal = {} }, "loadouts." .. tostring(name)
    if type(entry) ~= "table" then
        problems[#problems + 1] = where .. ": a table"
        return loadout
    end
    for key, value in pairs(entry) do
        local design = data.designs[value]
        if key == "internal" then
            buildInternal(data, value, name, where, loadout, problems)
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

---The loadouts from their table (in the shape of `LoadoutDefs`), checked against the fitting data, or
---nil and the problems found, one line each.
---@param defs table<string, LoadoutDefinition>
---@param data FittingTables
---@return table<string, Loadout>|nil
---@return string[]|nil problems
function Loadouts.build(defs, data)
    if type(defs) ~= "table" then
        return nil, { "loadouts: a table of loadouts by name" }
    end
    local problems, loadouts = {}, {}
    for name, entry in pairs(defs) do
        loadouts[name] = buildLoadout(data, name, entry, problems)
    end
    if #problems > 0 then return nil, problems end
    return loadouts, nil
end

local loaded = nil

---The loadouts, the same in every game, checked the first time they are asked for against the starting
---designs (`FittingData.starting`). Data that doesn't check stops the game with every problem found.
---@return table<string, Loadout>
function Loadouts.get()
    if loaded then return loaded end
    local loadouts, problems = Loadouts.build(LoadoutDefs, FittingData.starting())
    if not loadouts then
        error("loadouts don't check:\n  " .. table.concat(problems or {}, "\n  "), 2)
    end
    loaded = loadouts
    return loaded
end

---Fits `loadout` into a hull's empty slots: each slot type it names a design for, or standard one, its
---design, then the internal modules, each into the internal slot that is most its own
---(`FitRules.slotFor`). Returns the design ids it found no slot for.
---@param slots SlotsComponent
---@param loadout Loadout|nil Nil fits the default designs only
---@param data FittingTables
---@param seed integer|nil Gives its modules their serial numbers, the same at each build; else they are
---the game's next ones
---@return string[] left
function Loadouts.fill(slots, loadout, data, seed)
    local function put(slot, design)
        local serial = seed and Hash.FNVStr32(tostring(seed) .. "/" .. slot.id)
        slots:setModule(slot.id, ShipModule.create(design, { serial = serial }))
    end
    for _, slot in ipairs(slots:getSlots()) do
        if slot.kind ~= "mount" and not slots:getModule(slot.id) then
            local named = loadout and loadout.bySlotType[slot.type]
            local design = named and data.designs[named] or Loadouts.defaultDesign(data, slot.type, slot.size)
            if design and FitRules.fits(data, slot, design) then put(slot, design) end
        end
    end
    local left = {}
    local function isFree(slot) return slot.kind == "internal" and not slots:getModule(slot.id) end
    for _, id in ipairs(loadout and loadout.internal or {}) do
        local design = data.designs[id]
        local slot = design and FitRules.slotFor(data, slots:getSlots(), design, isFree)
        if slot then put(slot, design) else left[#left + 1] = id end
    end
    return left
end

---Fits the game's loadout `name` (a ship kind's name, `Player` or `Station`) into a hull's empty slots; nil,
---or a name without a loadout, fits the default designs only.
---@param slots SlotsComponent
---@param name string|nil
---@param seed integer|nil As `fill` takes it
---@return string[] left The design ids it found no slot for
function Loadouts.fit(slots, name, seed)
    return Loadouts.fill(slots, name and Loadouts.get()[name], FittingData.get(), seed)
end

---What the loadout `name` of the starting designs comes to in a hull with these slots (`StatFold`): what its
---ship class's own numbers (its flight profile, its hold) stand for, whatever the running game's designs give.
---@param slots SlotsComponent Read for its slots only
---@param name string
---@return FittedStats
function Loadouts.classStats(slots, name)
    local like = SlotsComponent({ sizeClass = slots:getSizeClass(), lengthM = slots:getLengthM(),
        slots = slots:getSlots() })
    Loadouts.fill(like, Loadouts.get()[name], FittingData.starting())
    return StatFold.of(like)
end

return Loadouts

---A ship's fit in a save: the module in each of its slots, empty ones too, by the slot's id, and whether it is
---switched off. A load builds
---the ship with its default loadout, then gives it the modules it had. A slot whose module has no design any
---more, or no longer fits, keeps the one its loadout puts there, as does a slot the save doesn't know. A
---hull built without a loadout (a station, a drone) has no fit to save.
---Design: doc/script/fitting.md

local Constructs = require("Modules.Constructs.Components")
local Drones = require("Modules.Drones.Components")
local FitRules = require("Modules.Fitting.FitRules")
local FittingData = require("Modules.Fitting.FittingData")
local ShipFit = require("Modules.Fitting.ShipFit")
local ShipModule = require("Modules.Fitting.ShipModule")

local SavedFit = {}

-- What the modules came to (`FittedStats`) that the ship's other components hold, and save themselves: its
-- shield, its armor, its hold's size and its mining lasers.
local GIVEN = { "maxShield", "shieldRegen", "maxArmor", "hold", "lasers", "laserModel" }

---@class FitRecord
---@field modules table<string, ModuleRecord|false> By slot id; false for an empty slot
---@field gave table What its modules came to then, of `GIVEN`

---The fit of the hull with these slots; nil for one built without a loadout.
---@param slots SlotsComponent
---@return FitRecord|nil
function SavedFit.record(slots)
    local stats = slots:getBuilt() and (slots:getStats() or slots:getBuilt())
    if not stats then return nil end
    local designs, modules, gave, power = FittingData.get().designs, {}, {}, slots:getPower()
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module then
            modules[slot.id] = ShipModule.record(module, designs[module.blueprint])
            modules[slot.id].off = power and power:isOff(slot.id) or nil
        elseif slot.kind ~= "mount" then
            modules[slot.id] = false
        end
    end
    for _, name in ipairs(GIVEN) do gave[name] = stats[name] end
    return { modules = modules, gave = gave }
end

---The saved module of a slot; nil, and reported, when there is none to have.
---@param saved ModuleRecord
---@param slot HullSlot
---@param data FittingTables
---@param ctx SaveContext
---@return ShipModule|nil
local function moduleOf(saved, slot, data, ctx)
    local design = data.designs[saved.design]
    if not design then
        ctx:missingContent("module design", tostring(saved.design))
        return nil
    end
    local built = ShipModule.designOf(saved, design)
    local problems = saved.own and FittingData.checkDesign(built, data.types)
    if problems then
        ctx:warn("a saved module's own numbers don't check here, it has its design's: %s", problems[1])
        built = design
    end
    local module = ShipModule.create(built, { health = saved.health, serial = saved.serial })
    -- A second shield or plate, from before a free slot refused one, stays: its owner has paid for it.
    if FitRules.accepts(data, slot, module) then return module end
    ctx:missingContent("slot that takes the saved module", design.id .. " in " .. slot.type)
    return nil
end

---The plate in place of a saved one that gave no armor yet. There was one plate for every hull of its size then, and
---each kind has one for its weight now: its loadout's, in the slot already, worn as much as the saved one.
---@param saved ShipModule
---@param built ShipModule|nil What the ship's loadout puts there
---@return ShipModule
local function plateFor(saved, built)
    if not built or built.type ~= saved.type then return saved end
    built.health.current = built.health.max * ShipModule.condition(saved)
    return built
end

---Puts what a ship was saved with into its slots, in place of what its loadout puts there.
---@param slots SlotsComponent The ship's
---@param record FitRecord
---@param ctx SaveContext
local function fill(slots, record, ctx)
    local data, power, plated = FittingData.get(), slots:getPower(), record.gave.maxArmor ~= nil
    for _, slot in ipairs(slots:getSlots()) do
        local saved = record.modules[slot.id]
        local module = saved and moduleOf(saved, slot, data, ctx)
        if module and slot.type == "armor" and not plated then module = plateFor(module, slots:getModule(slot.id)) end
        if module or saved == false then slots:setModule(slot.id, module or nil) end
        if module and saved.off and power then power:setOff(slot.id, true) end
    end
end

---The fits a load has given back: what each ship's modules had given it when it was saved, by its id.
local function restoredIn(ctx)
    ctx.cache.fits = ctx.cache.fits or {}
    return ctx.cache.fits
end

---Gives a ship, built with its loadout, the modules it was saved with, and what they come to. Before its
---other components are loaded: they lay what play had changed over that (its shield's charge).
---@param ship Entity
---@param slots SlotsComponent The ship's
---@param record FitRecord
---@param ctx SaveContext
function SavedFit.restore(ship, slots, record, ctx)
    if not slots:getBuilt() then return end
    fill(slots, record, ctx)
    for id, saved in pairs(record.modules) do
        if saved and not slots:getSlot(id) then ctx:missingContent("ship's slot", tostring(id)) end
    end
    ShipFit.refresh(ship)
    local bay = ship:get(Drones.DroneBay)
    if bay then bay:refill() end
    restoredIn(ctx)[ship.id] = record.gave
end

---Whether the load gave this ship its saved modules (`restore`).
---@param ship Entity
---@param ctx SaveContext
---@return boolean
function SavedFit.isRestored(ship, ctx)
    return restoredIn(ctx)[ship.id] ~= nil
end

---Once all of the ship's components are loaded: when its modules don't come to what they did when it was
---saved (one is gone, or its design's numbers were migrated), what its other components hold is moved by
---the difference. The armor keeps the share that was left of it.
---@param ship Entity
---@param slots SlotsComponent The ship's
---@param ctx SaveContext
function SavedFit.settle(ship, slots, ctx)
    local gave, stats, defense = restoredIn(ctx)[ship.id], slots:getStats(), ship:get(Constructs.Defense)
    if not gave then return end
    if not gave.maxArmor then
        -- A save from before plates gave armor: the ship has what its own give, whole.
        gave.maxArmor = stats.maxArmor
        if defense then defense:setCurrentArmor(defense:getMaxArmor()) end
    end
    for _, name in ipairs(GIVEN) do
        if gave[name] ~= stats[name] then
            local armor = ShipFit.armorLeft(ship)
            slots:setStats(gave)
            ShipFit.refresh(ship)
            if defense then defense:setCurrentArmor(defense:getMaxArmor() * armor) end
            return
        end
    end
end

return SavedFit

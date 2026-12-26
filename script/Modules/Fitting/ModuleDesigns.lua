---The running game's module designs, as world state: a game starts with a copy of `ModuleDesignDefs`, adds
---designs and changes them as it runs, and its save holds them all. Ships, and what builds modules, name a
---design by its id, which is never reused, and read it from `FittingData.get().designs`. A game's designs
---only grow: one that nobody makes any more still flies in old ships.
---Design: doc/script/fitting.md

local FittingData = require("Modules.Fitting.FittingData")
local ShipModule = require("Modules.Fitting.ShipModule")
local SaveGame = require("Core.Save.SaveGame")

local ModuleDesigns = {}

---Its save section, and what sets it back when another game begins: the designs, and the count of the modules
---made from them.
ModuleDesigns.SECTION = "fitting.designs"

---Adds a design to the running game's, as the last of its catalogue, so that it is no slot's default while
---another fits; or gives the design of its id new numbers. Modules built before keep the numbers they have.
---@param design ModuleDesign Copied
---@return string[]|nil problems Why it was not taken, one line each; nil when it was
function ModuleDesigns.put(design)
    local data = FittingData.get()
    local problems = FittingData.checkDesign(design, data.types)
    if problems then return problems end
    local known = data.designs[design.id]
    if known and (known.type ~= design.type or known.size ~= design.size) then
        return { string.format("design %s: of another type or size than the one of that id", design.id) }
    end
    if not known then data.designOrder[#data.designOrder + 1] = design.id end
    data.designs[design.id] = DeepClone(design)
    return nil
end

---The running game's designs, in its catalogue's order: the game's own tables.
---@return ModuleDesign[]
function ModuleDesigns.list()
    local data, list = FittingData.get(), {}
    for i, id in ipairs(data.designOrder) do list[i] = data.designs[id] end
    return list
end

---Gives the running game the designs of a save, in place of the ones it has. A saved design that doesn't
---check here (its type gained a stat, or is gone) is reported, and the starting one of its id takes its
---place; a starting design the save doesn't know comes after the saved ones.
---@param saved ModuleDesign[]
---@param ctx SaveContext
function ModuleDesigns.restore(saved, ctx)
    local data, starting = FittingData.get(), FittingData.starting()
    local designs, order, refused = {}, {}, {}
    local function take(design)
        if designs[design.id] then return end
        designs[design.id] = DeepClone(design)
        order[#order + 1] = design.id
    end
    for _, design in ipairs(saved) do
        local problems = FittingData.checkDesign(design, data.types)
        if problems then
            refused[#refused + 1] = problems[1]
            design = rawtype(design) == "table" and design.id and starting.designs[design.id]
        end
        if design then take(design) end
    end
    for _, id in ipairs(starting.designOrder) do take(starting.designs[id]) end
    data.designs, data.designOrder = designs, order
    if #refused > 0 then
        ctx:warn("%d module designs of the save don't check here: %s", #refused, table.concat(refused, "; "))
    end
end

SaveGame.onBegin(ModuleDesigns.SECTION, function()
    FittingData.startDesigns()
    ShipModule.setLastSerial(0)
end)

return ModuleDesigns

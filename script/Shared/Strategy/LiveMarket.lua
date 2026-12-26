local Items = require("Shared.Registries.Items")
local StartPrices = require("Shared.Economy.StartPrices")
local MarketRules = require("Shared.Economy.MarketRules")
local Goods = require("Shared.History.Civ.MarketProcess").Goods

-- Design: doc/script/strategy.md ("Shortages and prices")

---A star system's real economy in the history's terms: its many items as the history's few goods
---(`CivMarketProcess.Goods`), and how well stocked its stations are with each. Stations are given as their lines and
---what they hold, so the running game and the fast simulation of a system (`SystemSim`) are measured alike.
---@class LiveMarket
local LiveMarket = {}

-- The good an item counts as: by its registry group, and by name where the group does not say.
local BY_GROUP = { RawMaterials = "ore", RefinedMaterials = "metals", Intermediates = "goods", Equipment = "goods",
    Data = "goods", Consumables = "food", Gases = "fuel", Constructs = "arms" }
local BY_NAME = { ThoriumOre = "fuel", EnergyCell = "fuel", RadioactiveIsotopes = "fuel", Scrap = "ore" }
-- The groups an item can be in.
local GROUPS = { "RawMaterials", "RefinedMaterials", "Intermediates", "Equipment", "Data", "Consumables", "Gases",
    "Constructs", "Miscellaneous", "Waste" }

---@type table<integer, integer>|nil Item id -> its good's place in `Goods`
local goodOf = nil

---@param itemId integer
---@return integer|nil good Its place in `CivMarketProcess.Goods`
function LiveMarket.goodOf(itemId)
    if not goodOf then
        local index = {}
        goodOf = {}
        for g, good in ipairs(Goods) do index[good.name] = g end
        for _, group in ipairs(GROUPS) do
            for name, item in pairs(Items[group] or {}) do
                if item.id then
                    local good = BY_NAME[name] or name:find("^ShipWeapon") and "arms" or BY_GROUP[group]
                    goodOf[item.id] = good and index[good]
                end
            end
        end
    end
    return goodOf[itemId]
end

---How well stocked a system's stations are, by good: what they hold over what they keep (`MarketRules.targetOf`, and
---as many cycles of what they make), by worth. 0 for a good only on the way; no entry for one they don't deal in.
---@param stations { lines: ProductionLine[], stock: fun(itemId: integer): number }[]
---@param stockCycles number
---@param resupplyS number
---@return table<integer, number> fills Good -> 0 and up
function LiveMarket.fills(stations, stockCycles, resupplyS)
    local have, want = {}, {}
    local function add(itemId, stock, target)
        local good = LiveMarket.goodOf(itemId)
        if not good or target <= 0 then return end
        local worth = StartPrices:of(itemId)
        have[good] = (have[good] or 0) + math.min(stock, 2 * target) * worth
        want[good] = (want[good] or 0) + target * worth
    end
    for _, station in ipairs(stations) do
        local flows = MarketRules.flows(station.lines)
        for itemId in pairs(flows.chain) do
            add(itemId, station.stock(itemId), MarketRules.targetOf(flows, itemId, stockCycles, resupplyS))
        end
        for itemId, perCycle in pairs(flows.outputs) do
            if not flows.inputs[itemId] then add(itemId, station.stock(itemId), perCycle * stockCycles) end
        end
    end
    local fills = {}
    for good, total in pairs(want) do fills[good] = have[good] / total end
    return fills
end

---Whether a line makes a good.
---@param lines { recipe: RecipeDefinition }[]
---@param good integer
---@return boolean
function LiveMarket.makes(lines, good)
    for _, line in ipairs(lines) do
        for _, stack in ipairs(line.recipe.outputs) do
            if LiveMarket.goodOf(stack.item.id) == good then return true end
        end
    end
    return false
end

return LiveMarket
